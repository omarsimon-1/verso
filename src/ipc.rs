//! Read-only agent access. The unlocked app answers requests on a private Unix
//! socket; the `journal` command and the MCP server are thin clients of it.

use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::sync::mpsc::Sender;
use std::sync::{Arc, Mutex};

use anyhow::{anyhow, bail, Result};
use chrono::{Local, NaiveDate};
use serde_json::{json, Value};

use crate::vault::{day_markdown, group_by_day, Entry, Vault};

#[derive(Default)]
pub struct Shared {
    pub vault: Option<Vault>,
    pub entries: Vec<Entry>,
}
pub type SharedRef = Arc<Mutex<Shared>>;

pub fn socket_path() -> PathBuf {
    if let Some(p) = std::env::var_os("VERSO_SOCKET") {
        let pb = PathBuf::from(&p);
        if pb.is_absolute() {
            if let Some(parent) = pb.parent() {
                let _ = crate::vault::private_dir(parent);
            }
            return pb;
        }
    }
    #[cfg(target_os = "macos")]
    let base = std::env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var_os("HOME").unwrap_or_default())
                .join("Library/Caches/Verso")
        });
    #[cfg(not(target_os = "macos"))]
    let base = std::env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| std::env::temp_dir().join(format!("verso-{}", std::env::var("USER").unwrap_or_default())));
    let _ = crate::vault::private_dir(&base);
    base.join(std::env::var("VERSO_SOCKET").unwrap_or_else(|_| "verso.sock".into()))
}

/// Entry text with the markdown markers removed, for matching and snippets.
pub fn plain(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for (n, line) in text.split('\n').enumerate() {
        if n > 0 {
            out.push('\n');
        }
        let hidden = line == "***" || line == crate::markdown::PRIVATE_MD || crate::markdown::is_prompt_line(line);
        let line = if hidden { "" } else { line };
        let line = ["## ", "# ", "> "].iter().find_map(|p| line.strip_prefix(p)).unwrap_or(line);
        let mut chars = line.chars();
        while let Some(c) = chars.next() {
            match c {
                '\\' => out.extend(chars.next()),
                '*' | '`' | '~' => {}
                _ => out.push(c),
            }
        }
    }
    out
}

pub fn snippet(text: &str, query_lower: &str) -> Option<String> {
    let lower = text.to_lowercase();
    let pos = lower.find(query_lower)?;
    if lower.len() != text.len() {
        return Some(text.chars().take(90).collect::<String>().replace('\n', " "));
    }
    let mut start = pos.saturating_sub(40);
    while !text.is_char_boundary(start) {
        start -= 1;
    }
    let mut end = (pos + query_lower.len() + 60).min(text.len());
    while !text.is_char_boundary(end) {
        end += 1;
    }
    let mut s = text[start..end].replace('\n', " ");
    if start > 0 {
        s.insert(0, '…');
    }
    if end < text.len() {
        s.push('…');
    }
    Some(s)
}

/// An entry's text with its private sections and agent-written prompt lines removed.
/// Sections are separated by divider lines; `None` means every section was private,
/// so the entry is withheld.
pub fn public_text(text: &str) -> Option<String> {
    let own: String;
    let text = if text.split('\n').any(crate::markdown::is_prompt_line) {
        own = text.split('\n').filter(|l| !crate::markdown::is_prompt_line(l)).collect::<Vec<_>>().join("\n");
        own.as_str()
    } else {
        text
    };
    if !text.lines().any(|l| l == crate::markdown::PRIVATE_MD) {
        return Some(text.to_string());
    }
    let mut kept: Vec<String> = Vec::new();
    let mut section: Vec<&str> = Vec::new();
    let mut private = false;
    for line in text.split('\n').chain(std::iter::once("***")) {
        if line == "***" {
            if !private {
                kept.push(section.join("\n"));
            }
            section.clear();
            private = false;
        } else if line == crate::markdown::PRIVATE_MD {
            private = true;
        } else {
            section.push(line);
        }
    }
    (!kept.is_empty()).then(|| kept.join("\n***\n"))
}

/// Newest first. Matches entry text and the date itself (so "2026-11" finds a month).
pub fn search<'a>(entries: &'a [Entry], query: &str, limit: usize) -> Vec<(&'a Entry, String)> {
    let q = query.trim().to_lowercase();
    if q.is_empty() {
        return Vec::new();
    }
    entries
        .iter()
        .rev()
        .filter_map(|e| {
            let text = plain(&e.text);
            snippet(&text, &q).or_else(|| {
                let date = format!("{} {}", e.date(), e.date().format("%A %B %-d %Y")).to_lowercase();
                date.contains(&q).then(|| text.chars().take(90).collect::<String>().replace('\n', " "))
            })
            .map(|s| (e, s))
        })
        .take(limit)
        .collect()
}

fn parse_date(v: &Value, key: &str) -> Result<Option<NaiveDate>> {
    match v.get(key).and_then(Value::as_str) {
        None | Some("") => Ok(None),
        Some(s) => Ok(Some(
            NaiveDate::parse_from_str(s, "%Y-%m-%d").map_err(|_| anyhow!("{key} must be YYYY-MM-DD"))?,
        )),
    }
}

fn handle(shared: &SharedRef, req: &Value, note: &Sender<String>) -> Result<Value> {
    let cmd = req.get("cmd").and_then(Value::as_str).unwrap_or("");
    let (vault, mut entries) = {
        let s = shared.lock().unwrap();
        (s.vault.clone(), s.entries.clone())
    };
    entries.retain(|e| !e.private);
    let mut entries: Vec<Entry> = entries
        .into_iter()
        .filter_map(|mut e| {
            e.text = public_text(&e.text)?;
            Some(e)
        })
        .collect();
    entries.sort_by_key(|e| e.created);
    if cmd == "status" {
        return Ok(json!({"unlocked": vault.is_some(), "entries": entries.len()}));
    }
    let Some(vault) = vault else { bail!("The journal is locked. Unlock it in the app first.") };
    match cmd {
        "search" => {
            let query = req.get("query").and_then(Value::as_str).unwrap_or("");
            let limit = req.get("limit").and_then(Value::as_u64).unwrap_or(20) as usize;
            let hits: Vec<Value> = search(&entries, query, limit)
                .into_iter()
                .map(|(e, s)| json!({"date": e.date().to_string(), "time": e.time_label(), "snippet": s}))
                .collect();
            let _ = note.send(format!("An agent searched for “{query}”"));
            Ok(json!({"results": hits}))
        }
        "read" => {
            let today = Local::now().date_naive();
            let since = parse_date(req, "since")?;
            let until = parse_date(req, "until")?;
            let (since, until) = match (since, until) {
                (None, None) => (today, today),
                (s, u) => (s.unwrap_or(NaiveDate::MIN), u.unwrap_or(today)),
            };
            let days = group_by_day(&entries);
            let parts: Vec<String> =
                days.range(since..=until).map(|(d, es)| day_markdown(*d, es)).collect();
            let _ = note.send(format!("An agent read {} day(s)", parts.len()));
            Ok(json!({"days": parts.len(), "markdown": parts.join("\n\n")}))
        }
        "days" => {
            let days: Vec<Value> = group_by_day(&entries)
                .iter()
                .map(|(d, es)| json!({"date": d.to_string(), "entries": es.len()}))
                .collect();
            Ok(json!({"days": days}))
        }
        "export" => {
            let dir = req.get("dir").and_then(Value::as_str).ok_or_else(|| anyhow!("missing dir"))?;
            let n = vault.export(&entries, std::path::Path::new(dir))?;
            let _ = note.send(format!("Exported {n} day(s) to {dir}"));
            Ok(json!({"days": n, "dir": dir}))
        }
        _ => bail!("unknown command"),
    }
}

pub fn serve(shared: SharedRef, note: Sender<String>) -> Result<()> {
    let stop = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let _ = serve_cancellable(shared, note, stop)?;
    Ok(())
}

pub fn serve_cancellable(
    shared: SharedRef,
    note: Sender<String>,
    stop: Arc<std::sync::atomic::AtomicBool>,
) -> Result<PathBuf> {
    use std::sync::atomic::Ordering;
    let path = socket_path();
    let _ = std::fs::remove_file(&path);
    let listener = UnixListener::bind(&path)?;
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
    let sock_path = path.clone();
    std::thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            if stop.load(Ordering::Relaxed) {
                break;
            }
            let mut line = String::new();
            if BufReader::new(&stream).read_line(&mut line).is_err() {
                continue;
            }
            if line.trim().is_empty() {
                continue;
            }
            let reply = match serde_json::from_str::<Value>(&line)
                .map_err(|e| anyhow!("bad request: {e}"))
                .and_then(|req| handle(&shared, &req, &note))
            {
                Ok(mut v) => {
                    v["ok"] = json!(true);
                    v
                }
                Err(e) => json!({"ok": false, "error": e.to_string()}),
            };
            let _ = writeln!(&stream, "{reply}");
        }
        let _ = std::fs::remove_file(&sock_path);
    });
    Ok(path)
}

pub fn request(req: &Value) -> Result<Value> {
    let mut stream = UnixStream::connect(socket_path())
        .map_err(|_| anyhow!("Verso is not running. Open the app and unlock it first."))?;
    writeln!(stream, "{req}")?;
    let mut line = String::new();
    BufReader::new(&stream).read_line(&mut line)?;
    let v: Value = serde_json::from_str(&line)?;
    if v["ok"] != json!(true) {
        bail!("{}", v["error"].as_str().unwrap_or("request failed"));
    }
    Ok(v)
}

const USAGE: &str = "verso                    open the app
verso status             is the journal running and unlocked?
verso search <words>     find entries (newest first)
verso read [--since YYYY-MM-DD] [--until YYYY-MM-DD] [--all]
                         print entries as markdown (default: today)
verso days               list days that have entries
verso export <folder>    write plain markdown and media to a folder
verso summarize [--week|--month|--all|--since YYYY-MM-DD]
                         a summary written by your Omarchy default agent
verso ask <question>     ask your agent anything about the last 30 days
                         (same period flags; --agent NAME picks another
                         agent, --ollama uses a local model instead)
verso mcp                run as an MCP server for agents (stdio)
verso sync [HOST|--off]  two-way sync with another machine over SSH/tailnet;
                         the host is remembered and synced on unlock and lock
verso backup [FOLDER|--off]
                         copy the encrypted vault to a folder; remembered
                         and repeated every time the journal locks

Search, read, days, export and summarize need the app running and unlocked.
Entries marked private are never included. Sync and backup move only
encrypted files and work whether or not the app is open.";

fn flag(args: &[String], name: &str) -> Option<String> {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
}

pub fn cli(args: &[String]) -> Result<()> {
    match args[0].as_str() {
        "status" => {
            let v = request(&json!({"cmd": "status"}))?;
            if v["unlocked"] == json!(true) {
                println!("unlocked, {} entries", v["entries"]);
            } else {
                println!("locked");
            }
        }
        "search" => {
            let v = request(&json!({"cmd": "search", "query": args[1..].join(" "), "limit": 50}))?;
            for r in v["results"].as_array().into_iter().flatten() {
                println!("{} {}  {}", r["date"].as_str().unwrap_or(""), r["time"].as_str().unwrap_or(""), r["snippet"].as_str().unwrap_or(""));
            }
        }
        "read" => {
            let since = if args.iter().any(|a| a == "--all") { Some("0001-01-01".to_string()) } else { flag(args, "--since") };
            let v = request(&json!({"cmd": "read", "since": since, "until": flag(args, "--until")}))?;
            println!("{}", v["markdown"].as_str().unwrap_or(""));
        }
        "days" => {
            let v = request(&json!({"cmd": "days"}))?;
            for d in v["days"].as_array().into_iter().flatten() {
                println!("{}  {}", d["date"].as_str().unwrap_or(""), d["entries"]);
            }
        }
        "export" => {
            let dir = args.get(1).ok_or_else(|| anyhow!("usage: verso export <folder>"))?;
            let abs = std::path::absolute(dir)?;
            let v = request(&json!({"cmd": "export", "dir": abs}))?;
            println!("Exported {} day(s) to {}", v["days"], abs.display());
        }
        "mcp" => mcp()?,
        "summarize" | "ask" => summarize(args)?,
        "sync" => {
            let dir = crate::vault::default_dir();
            match args.get(1).map(String::as_str) {
                Some("--off") => {
                    crate::config::set("sync-host", None);
                    println!("Sync turned off");
                }
                arg => {
                    let host = arg
                        .map(str::to_string)
                        .or_else(|| crate::config::get("sync-host"))
                        .ok_or_else(|| anyhow!("usage: verso sync <host>"))?;
                    println!("{}", crate::vault::sync_with(&dir, &host)?);
                    crate::config::set("sync-host", Some(&host));
                }
            }
        }
        "backup" => {
            let dir = crate::vault::default_dir();
            match args.get(1).map(String::as_str) {
                Some("--off") => {
                    crate::config::set("backup-dir", None);
                    println!("Backup turned off");
                }
                arg => {
                    let dest = match arg {
                        Some(a) => std::path::absolute(a)?.display().to_string(),
                        None => crate::config::get("backup-dir")
                            .ok_or_else(|| anyhow!("usage: verso backup <folder>"))?,
                    };
                    let n = crate::vault::backup(&dir, std::path::Path::new(&dest))?;
                    println!("Backed up {n} file(s) to {dest}");
                    crate::config::set("backup-dir", Some(&dest));
                }
            }
        }
        // Run by the app when it locks: remembered backup, then remembered sync.
        "_after-lock" => {
            let dir = crate::vault::default_dir();
            if let Some(dest) = crate::config::get("backup-dir") {
                let _ = crate::vault::backup(&dir, std::path::Path::new(&dest));
            }
            if let Some(host) = crate::config::get("sync-host") {
                let _ = crate::vault::sync_with(&dir, &host);
            }
        }
        _ => println!("{USAGE}"),
    }
    Ok(())
}

fn mcp_tools() -> Value {
    json!([
        {
            "name": "journal_search",
            "description": "Search the user's private journal. Returns matching entries (date, time, snippet), newest first. Read-only; works only while the journal app is unlocked.",
            "inputSchema": {"type": "object", "properties": {
                "query": {"type": "string", "description": "Words to look for, or part of a date such as 2026-11"},
                "limit": {"type": "integer", "description": "Maximum results (default 20)"}
            }, "required": ["query"]}
        },
        {
            "name": "journal_read",
            "description": "Read the user's journal entries as markdown for a date range (inclusive). With no dates, returns today. Read-only; works only while the journal app is unlocked.",
            "inputSchema": {"type": "object", "properties": {
                "since": {"type": "string", "description": "First day, YYYY-MM-DD"},
                "until": {"type": "string", "description": "Last day, YYYY-MM-DD (default today)"}
            }}
        },
        {
            "name": "journal_days",
            "description": "List the dates that have journal entries, with the number of entries on each.",
            "inputSchema": {"type": "object", "properties": {}}
        }
    ])
}

fn mcp_call(params: &Value) -> Result<String> {
    let args = params.get("arguments").cloned().unwrap_or(json!({}));
    let mut req = args.clone();
    let name = params.get("name").and_then(Value::as_str).unwrap_or("");
    req["cmd"] = json!(match name {
        "journal_search" => "search",
        "journal_read" => "read",
        "journal_days" => "days",
        _ => bail!("unknown tool"),
    });
    let v = request(&req)?;
    Ok(match name {
        "journal_read" => {
            let md = v["markdown"].as_str().unwrap_or("");
            if md.is_empty() { "No entries in that range.".to_string() } else { md.to_string() }
        }
        "journal_search" => serde_json::to_string_pretty(&v["results"])?,
        _ => serde_json::to_string_pretty(&v["days"])?,
    })
}

fn mcp() -> Result<()> {
    let stdin = std::io::stdin();
    let mut out = std::io::stdout();
    for line in stdin.lock().lines() {
        let line = line?;
        let Ok(msg) = serde_json::from_str::<Value>(&line) else { continue };
        let Some(id) = msg.get("id").cloned() else { continue };
        let params = msg.get("params").cloned().unwrap_or(json!({}));
        let result = match msg["method"].as_str().unwrap_or("") {
            "initialize" => Ok(json!({
                "protocolVersion": params.get("protocolVersion").cloned().unwrap_or(json!("2024-11-05")),
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "verso", "version": env!("CARGO_PKG_VERSION")}
            })),
            "ping" => Ok(json!({})),
            "tools/list" => Ok(json!({"tools": mcp_tools()})),
            "tools/call" => Ok(match mcp_call(&params) {
                Ok(text) => json!({"content": [{"type": "text", "text": text}]}),
                Err(e) => json!({"content": [{"type": "text", "text": e.to_string()}], "isError": true}),
            }),
            _ => Err(json!({"code": -32601, "message": "method not found"})),
        };
        let reply = match result {
            Ok(r) => json!({"jsonrpc": "2.0", "id": id, "result": r}),
            Err(e) => json!({"jsonrpc": "2.0", "id": id, "error": e}),
        };
        writeln!(out, "{reply}")?;
        out.flush()?;
    }
    Ok(())
}

fn ollama(method: &str, path: &str, body: &str) -> Result<Value> {
    use std::io::Read;
    let addr = std::env::var("VERSO_OLLAMA").unwrap_or_else(|_| "127.0.0.1:11434".into());
    let mut stream = std::net::TcpStream::connect(&addr)
        .map_err(|_| anyhow!("No local model server found at {addr}. Install Ollama and pull a model first."))?;
    write!(
        stream,
        "{method} {path} HTTP/1.0\r\nHost: localhost\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{body}",
        body.len()
    )?;
    let mut reply = String::new();
    stream.read_to_string(&mut reply)?;
    let json = reply.split_once("\r\n\r\n").map(|(_, b)| b).unwrap_or("");
    let v: Value = serde_json::from_str(json).map_err(|_| anyhow!("unexpected reply from the model server"))?;
    if let Some(e) = v.get("error").and_then(Value::as_str) {
        bail!("model server: {e}");
    }
    Ok(v)
}

/// The coding agent chosen with `omarchy default agent` (or configured / `claude` on macOS).
fn default_agent() -> Option<String> {
    if let Some(home) = std::env::var_os("HOME") {
        let file = std::path::Path::new(&home).join(".config/omarchy/defaults/agent");
        if let Ok(text) = std::fs::read_to_string(file) {
            if let Some(name) = text.lines().next().map(str::trim).filter(|s| !s.is_empty()) {
                return Some(name.to_string());
            }
        }
    }
    #[cfg(target_os = "macos")]
    {
        return crate::config::get("agent").or_else(|| Some("claude".to_string()));
    }
    #[cfg(not(target_os = "macos"))]
    None
}

/// How an agent CLI is handed the prompt. Never as an argument: command lines
/// can be read by other local users through /proc, and the prompt is journal text.
enum PromptVia {
    /// Piped to standard input.
    Stdin,
    /// Written to a file only this user can read; `{}` in an argument becomes its path.
    File,
}

/// Asks an agent CLI one question without opening its interactive session.
fn run_agent(agent: &str, prompt: &str) -> Result<String> {
    use std::process::{Command, Stdio};
    const ON_STDIN: &str = "Follow the instructions given on standard input.";
    const IN_FILE: &str = "Follow the instructions in the attached file.";
    let (args, via): (&[&str], PromptVia) = match agent {
        "claude" => (&["-p"], PromptVia::Stdin),
        "codex" => (&["exec", "-"], PromptVia::Stdin),
        "copilot" => (&["--silent"], PromptVia::Stdin),
        "gemini" | "pi" => (&["-p", ON_STDIN], PromptVia::Stdin),
        "opencode" | "crush" => (&["run", ON_STDIN], PromptVia::Stdin),
        "grok" => (&["--prompt-file", "{}"], PromptVia::File),
        "omp" => (&["-p", "@{}", IN_FILE], PromptVia::File),
        "cursor-agent" => bail!(
            "cursor-agent can only take a question on its command line, where other users on this machine \
             could read your entries. Try --agent claude or --ollama."
        ),
        other => bail!("Verso does not know how to ask {other} a one-off question. Try --agent claude or --ollama."),
    };
    let file = match via {
        PromptVia::File => Some(PromptFile::write(prompt)?),
        PromptVia::Stdin => None,
    };
    let mut cmd = Command::new(agent);
    for a in args {
        match &file {
            Some(f) => cmd.arg(a.replace("{}", &f.0.to_string_lossy())),
            None => cmd.arg(a),
        };
    }
    cmd.current_dir(std::env::temp_dir()).stdout(Stdio::piped()).stderr(Stdio::piped());
    cmd.stdin(if file.is_some() { Stdio::null() } else { Stdio::piped() });
    let mut child = cmd.spawn().map_err(|_| anyhow!("{agent} is not installed on this machine."))?;
    if let Some(mut stdin) = child.stdin.take() {
        stdin.write_all(prompt.as_bytes())?;
    }
    let out = child.wait_with_output()?;
    drop(file);
    if !out.status.success() {
        bail!("{agent} failed: {}", String::from_utf8_lossy(&out.stderr).trim());
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

/// A prompt on disk for agents that cannot read standard input, readable only
/// by this user and removed as soon as the agent is done with it.
struct PromptFile(PathBuf);

impl PromptFile {
    fn write(prompt: &str) -> Result<Self> {
        use std::os::unix::fs::OpenOptionsExt;
        let path = socket_path().with_file_name(format!("verso-prompt-{}.md", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let mut f = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(&path)?;
        let file = PromptFile(path);
        f.write_all(prompt.as_bytes())?;
        Ok(file)
    }
}

impl Drop for PromptFile {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

fn run_ollama(model: Option<String>, prompt: &str) -> Result<String> {
    let model = match model.or_else(|| std::env::var("VERSO_MODEL").ok()) {
        Some(m) => m,
        None => ollama("GET", "/api/tags", "")?["models"][0]["name"]
            .as_str()
            .map(str::to_string)
            .ok_or_else(|| anyhow!("Ollama has no models yet. Pull one, for example: ollama pull llama3.2"))?,
    };
    let body = json!({"model": model, "prompt": prompt, "stream": false}).to_string();
    Ok(ollama("POST", "/api/generate", &body)?["response"].as_str().unwrap_or("").trim().to_string())
}

/// `journal summarize` and `journal ask`: hand a stretch of entries to an agent.
fn summarize(args: &[String]) -> Result<()> {
    let today = Local::now().date_naive();
    let mut question: Vec<&str> = Vec::new();
    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--since" | "--agent" | "--model" => i += 1,
            a if a.starts_with("--") => {}
            a => question.push(a),
        }
        i += 1;
    }
    let has = |f: &str| args.iter().any(|a| a == f);
    let since = match flag(args, "--since") {
        Some(d) => NaiveDate::parse_from_str(&d, "%Y-%m-%d").map_err(|_| anyhow!("--since must be YYYY-MM-DD"))?,
        None if has("--all") => NaiveDate::MIN,
        None if has("--month") || (args[0] == "ask" && !has("--week")) => today - chrono::Duration::days(29),
        None => today - chrono::Duration::days(6),
    };
    let since_text = if since == NaiveDate::MIN { "0001-01-01".to_string() } else { since.to_string() };
    let v = request(&json!({"cmd": "read", "since": since_text, "until": today.to_string()}))?;
    let md = v["markdown"].as_str().unwrap_or("");
    if md.trim().is_empty() {
        println!("Nothing written in that period.");
        return Ok(());
    }
    let task = if args[0] == "ask" {
        if question.is_empty() {
            bail!("usage: verso ask <question>");
        }
        format!("Answer this question using only my journal entries below, addressing me as \"you\": {}", question.join(" "))
    } else {
        "Write a short summary of my journal entries below, addressed to me (\"you\"): one paragraph, then a few \
         bullet points covering themes, decisions and open questions. Use only what the entries say."
            .to_string()
    };
    let prompt = format!("{task}\n\nDo not use any tools; reply with the text only.\n\n{md}");
    let agent = if has("--ollama") { None } else { flag(args, "--agent").or_else(default_agent) };
    let days = v["days"].as_u64().unwrap_or(0);
    let reply = match agent {
        Some(agent) => {
            eprintln!("Sending {days} day(s) of entries to {agent}. Private entries are left out.");
            run_agent(&agent, &prompt)?
        }
        None => {
            eprintln!("No Omarchy default agent is set, so using a local Ollama model.");
            run_ollama(flag(args, "--model"), &prompt)?
        }
    };
    println!("{reply}");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn private_sections_are_withheld() {
        assert_eq!(public_text("all open").as_deref(), Some("all open"));
        assert_eq!(public_text("<!--private-->\nsecret"), None);
        assert_eq!(
            public_text("life\n***\n<!--private-->\nsecret plan\n***\nwork").as_deref(),
            Some("life\n***\nwork")
        );
        assert_eq!(public_text("<!--private-->\nsecret\n***\nwork").as_deref(), Some("work"));
        assert!(!plain("<!--private-->\nx").contains("private"));
    }

    #[test]
    fn prompt_lines_are_not_the_writers_words() {
        let text = "<!--prompt--> A year ago you felt stuck; how now?\nbetter, mostly";
        assert_eq!(public_text(text).as_deref(), Some("better, mostly"));
        assert_eq!(plain(text), "\nbetter, mostly");
        assert_eq!(
            public_text("<!--prompt--> q\n***\n<!--private-->\nsecret").as_deref(),
            Some("")
        );
    }
}
