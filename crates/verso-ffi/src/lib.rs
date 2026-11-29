//! C-ABI FFI bridge exposing Verso's Rust vault, markdown, search, sync, and IPC core to Swift.

use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_void};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::ptr;
use std::slice;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::channel;
use std::sync::{Arc, Mutex};

use chrono::NaiveDate;
use serde::Serialize;
use verso::ipc::{self, Shared, SharedRef};
use verso::markdown::{self, MdLine};
use verso::vault::{self, Entry, Vault};
use zeroize::{Zeroize, Zeroizing};

pub struct VersoVault {
    inner: Vault,
}

pub struct VersoIpc {
    shared: SharedRef,
    stop: Arc<AtomicBool>,
    socket_path: PathBuf,
}

pub type VersoNoteCallback = Option<extern "C" fn(*const c_char, *mut c_void)>;

fn to_c_string(s: impl AsRef<str>) -> *mut c_char {
    let clean = s.as_ref().replace('\0', "");
    CString::new(clean)
        .unwrap_or_else(|_| CString::new("").unwrap())
        .into_raw()
}

unsafe fn set_err(out_err: *mut *mut c_char, msg: impl AsRef<str>) {
    if !out_err.is_null() {
        unsafe {
            *out_err = to_c_string(msg);
        }
    }
}

unsafe fn clear_err(out_err: *mut *mut c_char) {
    if !out_err.is_null() {
        unsafe {
            *out_err = ptr::null_mut();
        }
    }
}

unsafe fn c_str<'a>(p: *const c_char) -> Result<&'a str, &'static str> {
    if p.is_null() {
        return Err("null string pointer");
    }
    unsafe { CStr::from_ptr(p) }
        .to_str()
        .map_err(|_| "invalid UTF-8")
}

unsafe fn c_secret(p: *const c_char) -> Result<Zeroizing<String>, &'static str> {
    let s = unsafe { c_str(p)? };
    Ok(Zeroizing::new(s.to_string()))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_free_string(s: *mut c_char) {
    if !s.is_null() {
        unsafe {
            let cs = CString::from_raw(s);
            let mut bytes = cs.into_bytes();
            bytes.zeroize();
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_free_bytes(buf: *mut u8, len: usize) {
    if !buf.is_null() {
        unsafe {
            let slice_ref = slice::from_raw_parts_mut(buf, len);
            slice_ref.zeroize();
            let _ = Box::from_raw(ptr::slice_from_raw_parts_mut(buf, len));
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn verso_default_dir() -> *mut c_char {
    to_c_string(vault::default_dir().to_string_lossy())
}

#[unsafe(no_mangle)]
pub extern "C" fn verso_socket_path() -> *mut c_char {
    to_c_string(ipc::socket_path().to_string_lossy())
}

#[unsafe(no_mangle)]
pub extern "C" fn verso_config_dir() -> *mut c_char {
    to_c_string(verso::config::dir().to_string_lossy())
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_config_get(name: *const c_char) -> *mut c_char {
    let Ok(name) = (unsafe { c_str(name) }) else {
        return ptr::null_mut();
    };
    match verso::config::get(name) {
        Some(v) => to_c_string(v),
        None => ptr::null_mut(),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_config_set(name: *const c_char, value: *const c_char) {
    let Ok(name) = (unsafe { c_str(name) }) else {
        return;
    };
    if value.is_null() {
        verso::config::set(name, None);
    } else if let Ok(v) = unsafe { c_str(value) } {
        verso::config::set(name, Some(v));
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_exists(dir: *const c_char) -> bool {
    let Ok(dir) = (unsafe { c_str(dir) }) else {
        return false;
    };
    Vault::exists(Path::new(dir))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_id(dir: *const c_char) -> *mut c_char {
    let Ok(dir) = (unsafe { c_str(dir) }) else {
        return ptr::null_mut();
    };
    match vault::read_vault_id(Path::new(dir)) {
        Some(id) => to_c_string(id),
        None => ptr::null_mut(),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_create(
    dir: *const c_char,
    password: *const c_char,
    out_err: *mut *mut c_char,
) -> *mut VersoVault {
    unsafe { clear_err(out_err) };
    let (dir, password) = match (unsafe { c_str(dir) }, unsafe { c_secret(password) }) {
        (Ok(d), Ok(p)) => (d, p),
        (Err(e), _) | (_, Err(e)) => {
            unsafe { set_err(out_err, e) };
            return ptr::null_mut();
        }
    };
    match Vault::create(Path::new(dir), &password) {
        Ok(v) => Box::into_raw(Box::new(VersoVault { inner: v })),
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_open(
    dir: *const c_char,
    password: *const c_char,
    out_err: *mut *mut c_char,
) -> *mut VersoVault {
    unsafe { clear_err(out_err) };
    let (dir, password) = match (unsafe { c_str(dir) }, unsafe { c_secret(password) }) {
        (Ok(d), Ok(p)) => (d, p),
        (Err(e), _) | (_, Err(e)) => {
            unsafe { set_err(out_err, e) };
            return ptr::null_mut();
        }
    };
    match Vault::open(Path::new(dir), &password) {
        Ok(v) => Box::into_raw(Box::new(VersoVault { inner: v })),
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_close(vault: *mut VersoVault) {
    if !vault.is_null() {
        unsafe {
            drop(Box::from_raw(vault));
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_change_password(
    vault: *mut VersoVault,
    new_password: *const c_char,
    out_err: *mut *mut c_char,
) -> i32 {
    unsafe { clear_err(out_err) };
    if vault.is_null() {
        unsafe { set_err(out_err, "null vault") };
        return -1;
    }
    let password = match unsafe { c_secret(new_password) } {
        Ok(p) => p,
        Err(e) => {
            unsafe { set_err(out_err, e) };
            return -1;
        }
    };
    let v = unsafe { &(*vault).inner };
    match v.change_password(&password) {
        Ok(()) => 0,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            -1
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_load_entries(
    vault: *mut VersoVault,
    out_err: *mut *mut c_char,
) -> *mut c_char {
    unsafe { clear_err(out_err) };
    if vault.is_null() {
        unsafe { set_err(out_err, "null vault") };
        return ptr::null_mut();
    }
    let v = unsafe { &(*vault).inner };
    match v.load_entries().and_then(|es| Ok(serde_json::to_string(&es)?)) {
        Ok(json) => to_c_string(json),
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_save_entry(
    vault: *mut VersoVault,
    entry_json: *const c_char,
    out_err: *mut *mut c_char,
) -> i32 {
    unsafe { clear_err(out_err) };
    if vault.is_null() {
        unsafe { set_err(out_err, "null vault") };
        return -1;
    }
    let json = match unsafe { c_str(entry_json) } {
        Ok(s) => s,
        Err(e) => {
            unsafe { set_err(out_err, e) };
            return -1;
        }
    };
    let entry: Entry = match serde_json::from_str(json) {
        Ok(e) => e,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            return -1;
        }
    };
    let v = unsafe { &(*vault).inner };
    match v.save_entry(&entry) {
        Ok(()) => 0,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            -1
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_delete_entry(vault: *mut VersoVault, id: *const c_char) {
    if vault.is_null() {
        return;
    }
    if let Ok(id) = unsafe { c_str(id) } {
        unsafe { (*vault).inner.delete_entry(id) };
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_media_kind(path: *const c_char) -> i32 {
    let Ok(path) = (unsafe { c_str(path) }) else {
        return -1;
    };
    match vault::media_kind(Path::new(path)) {
        Some(false) => 0,
        Some(true) => 1,
        None => -1,
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_import_media_path(
    vault: *mut VersoVault,
    path: *const c_char,
    out_err: *mut *mut c_char,
) -> *mut c_char {
    unsafe { clear_err(out_err) };
    if vault.is_null() {
        unsafe { set_err(out_err, "null vault") };
        return ptr::null_mut();
    }
    let path = match unsafe { c_str(path) } {
        Ok(s) => s,
        Err(e) => {
            unsafe { set_err(out_err, e) };
            return ptr::null_mut();
        }
    };
    let v = unsafe { &(*vault).inner };
    match v.import_media(Path::new(path)).and_then(|m| Ok(serde_json::to_string(&m)?)) {
        Ok(json) => to_c_string(json),
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_import_media_bytes(
    vault: *mut VersoVault,
    name: *const c_char,
    ext: *const c_char,
    video: bool,
    data: *const u8,
    len: usize,
    out_err: *mut *mut c_char,
) -> *mut c_char {
    unsafe { clear_err(out_err) };
    if vault.is_null() {
        unsafe { set_err(out_err, "null vault") };
        return ptr::null_mut();
    }
    if data.is_null() && len > 0 {
        unsafe { set_err(out_err, "null media buffer") };
        return ptr::null_mut();
    }
    let (name, ext) = match (unsafe { c_str(name) }, unsafe { c_str(ext) }) {
        (Ok(n), Ok(e)) => (n, e),
        (Err(e), _) | (_, Err(e)) => {
            unsafe { set_err(out_err, e) };
            return ptr::null_mut();
        }
    };
    let bytes: &[u8] = if len == 0 {
        &[]
    } else {
        unsafe { slice::from_raw_parts(data, len) }
    };
    let v = unsafe { &(*vault).inner };
    match v.import_bytes(name, ext, video, bytes).and_then(|m| Ok(serde_json::to_string(&m)?)) {
        Ok(json) => to_c_string(json),
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_read_media(
    vault: *mut VersoVault,
    file: *const c_char,
    out_len: *mut usize,
    out_err: *mut *mut c_char,
) -> *mut u8 {
    unsafe { clear_err(out_err) };
    if !out_len.is_null() {
        unsafe { *out_len = 0 };
    }
    if vault.is_null() {
        unsafe { set_err(out_err, "null vault") };
        return ptr::null_mut();
    }
    let file = match unsafe { c_str(file) } {
        Ok(s) => s,
        Err(e) => {
            unsafe { set_err(out_err, e) };
            return ptr::null_mut();
        }
    };
    let v = unsafe { &(*vault).inner };
    match v.read_media(file) {
        Ok(bytes) => {
            let boxed: Box<[u8]> = bytes.into_boxed_slice();
            let len = boxed.len();
            let raw = Box::into_raw(boxed) as *mut u8;
            if !out_len.is_null() {
                unsafe { *out_len = len };
            }
            raw
        }
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_decrypt_media_to(
    vault: *mut VersoVault,
    file: *const c_char,
    dest_path: *const c_char,
    out_err: *mut *mut c_char,
) -> i32 {
    unsafe { clear_err(out_err) };
    if vault.is_null() {
        unsafe { set_err(out_err, "null vault") };
        return -1;
    }
    let (file, dest) = match (unsafe { c_str(file) }, unsafe { c_str(dest_path) }) {
        (Ok(f), Ok(d)) => (f, d),
        (Err(e), _) | (_, Err(e)) => {
            unsafe { set_err(out_err, e) };
            return -1;
        }
    };
    let v = unsafe { &(*vault).inner };
    match v.decrypt_media_to(file, Path::new(dest)) {
        Ok(()) => 0,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            -1
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_delete_media(vault: *mut VersoVault, file: *const c_char) {
    if vault.is_null() {
        return;
    }
    if let Ok(file) = unsafe { c_str(file) } {
        unsafe { (*vault).inner.delete_media(file) };
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_vault_export(
    vault: *mut VersoVault,
    entries_json: *const c_char,
    dest_dir: *const c_char,
    out_err: *mut *mut c_char,
) -> i64 {
    unsafe { clear_err(out_err) };
    if vault.is_null() {
        unsafe { set_err(out_err, "null vault") };
        return -1;
    }
    let (entries_json, dest_dir) = match (unsafe { c_str(entries_json) }, unsafe { c_str(dest_dir) }) {
        (Ok(e), Ok(d)) => (e, d),
        (Err(e), _) | (_, Err(e)) => {
            unsafe { set_err(out_err, e) };
            return -1;
        }
    };
    let entries: Vec<Entry> = match serde_json::from_str(entries_json) {
        Ok(es) => es,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            return -1;
        }
    };
    let v = unsafe { &(*vault).inner };
    match v.export(&entries, Path::new(dest_dir)) {
        Ok(n) => n as i64,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            -1
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_backup(
    dir: *const c_char,
    dest_dir: *const c_char,
    out_err: *mut *mut c_char,
) -> i64 {
    unsafe { clear_err(out_err) };
    let (dir, dest) = match (unsafe { c_str(dir) }, unsafe { c_str(dest_dir) }) {
        (Ok(a), Ok(b)) => (a, b),
        (Err(e), _) | (_, Err(e)) => {
            unsafe { set_err(out_err, e) };
            return -1;
        }
    };
    match vault::backup(Path::new(dir), Path::new(dest)) {
        Ok(n) => n as i64,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            -1
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_sync_with(
    dir: *const c_char,
    host: *const c_char,
    out_err: *mut *mut c_char,
) -> *mut c_char {
    unsafe { clear_err(out_err) };
    let (dir, host) = match (unsafe { c_str(dir) }, unsafe { c_str(host) }) {
        (Ok(a), Ok(b)) => (a, b),
        (Err(e), _) | (_, Err(e)) => {
            unsafe { set_err(out_err, e) };
            return ptr::null_mut();
        }
    };
    match vault::sync_with(Path::new(dir), host) {
        Ok(msg) => to_c_string(msg),
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_day_markdown(
    date_iso: *const c_char,
    entries_json: *const c_char,
    out_err: *mut *mut c_char,
) -> *mut c_char {
    unsafe { clear_err(out_err) };
    let (date_iso, entries_json) = match (unsafe { c_str(date_iso) }, unsafe { c_str(entries_json) }) {
        (Ok(a), Ok(b)) => (a, b),
        (Err(e), _) | (_, Err(e)) => {
            unsafe { set_err(out_err, e) };
            return ptr::null_mut();
        }
    };
    let date = match NaiveDate::parse_from_str(date_iso, "%Y-%m-%d") {
        Ok(d) => d,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            return ptr::null_mut();
        }
    };
    let entries: Vec<Entry> = match serde_json::from_str(entries_json) {
        Ok(es) => es,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            return ptr::null_mut();
        }
    };
    let refs: Vec<&Entry> = entries.iter().collect();
    to_c_string(vault::day_markdown(date, &refs))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_markdown_parse(md: *const c_char) -> *mut c_char {
    let Ok(md) = (unsafe { c_str(md) }) else {
        return to_c_string("[]");
    };
    let parsed = markdown::parse_markdown(md);
    to_c_string(serde_json::to_string(&parsed).unwrap_or_else(|_| "[]".to_string()))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_markdown_serialize(
    lines_json: *const c_char,
    out_err: *mut *mut c_char,
) -> *mut c_char {
    unsafe { clear_err(out_err) };
    let json = match unsafe { c_str(lines_json) } {
        Ok(s) => s,
        Err(e) => {
            unsafe { set_err(out_err, e) };
            return ptr::null_mut();
        }
    };
    let lines: Vec<MdLine> = match serde_json::from_str(json) {
        Ok(ls) => ls,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            return ptr::null_mut();
        }
    };
    to_c_string(markdown::serialize_markdown(&lines))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_plain_text(md: *const c_char) -> *mut c_char {
    let Ok(md) = (unsafe { c_str(md) }) else {
        return to_c_string("");
    };
    to_c_string(ipc::plain(md))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_public_text(md: *const c_char) -> *mut c_char {
    let Ok(md) = (unsafe { c_str(md) }) else {
        return ptr::null_mut();
    };
    match ipc::public_text(md) {
        Some(s) => to_c_string(s),
        None => ptr::null_mut(),
    }
}

#[derive(Serialize)]
struct SearchHit {
    id: String,
    date: String,
    time: String,
    snippet: String,
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_search(
    entries_json: *const c_char,
    query: *const c_char,
    limit: usize,
    out_err: *mut *mut c_char,
) -> *mut c_char {
    unsafe { clear_err(out_err) };
    let (entries_json, query) = match (unsafe { c_str(entries_json) }, unsafe { c_str(query) }) {
        (Ok(a), Ok(b)) => (a, b),
        (Err(e), _) | (_, Err(e)) => {
            unsafe { set_err(out_err, e) };
            return ptr::null_mut();
        }
    };
    let entries: Vec<Entry> = match serde_json::from_str(entries_json) {
        Ok(es) => es,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            return ptr::null_mut();
        }
    };
    let hits: Vec<SearchHit> = ipc::search(&entries, query, limit)
        .into_iter()
        .map(|(e, snippet)| SearchHit {
            id: e.id.clone(),
            date: e.date().to_string(),
            time: e.time_label(),
            snippet,
        })
        .collect();
    match serde_json::to_string(&hits) {
        Ok(s) => to_c_string(s),
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            ptr::null_mut()
        }
    }
}

struct SendPtr(*mut c_void);
unsafe impl Send for SendPtr {}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_ipc_start(
    cb: VersoNoteCallback,
    userdata: *mut c_void,
    out_err: *mut *mut c_char,
) -> *mut VersoIpc {
    unsafe { clear_err(out_err) };
    let shared: SharedRef = Arc::new(Mutex::new(Shared::default()));
    let stop = Arc::new(AtomicBool::new(false));
    let (tx, rx) = channel::<String>();
    let path = match ipc::serve_cancellable(shared.clone(), tx, stop.clone()) {
        Ok(p) => p,
        Err(e) => {
            unsafe { set_err(out_err, e.to_string()) };
            return ptr::null_mut();
        }
    };
    let ud = SendPtr(userdata);
    let stop_rx = stop.clone();
    std::thread::spawn(move || {
        let ud = ud;
        while let Ok(msg) = rx.recv() {
            if stop_rx.load(Ordering::Relaxed) {
                break;
            }
            if let Some(f) = cb {
                if let Ok(cs) = CString::new(msg.replace('\0', "")) {
                    f(cs.as_ptr(), ud.0);
                }
            }
        }
    });
    Box::into_raw(Box::new(VersoIpc {
        shared,
        stop,
        socket_path: path,
    }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_ipc_set_state(
    ipc_ptr: *mut VersoIpc,
    vault: *const VersoVault,
    entries_json: *const c_char,
    out_err: *mut *mut c_char,
) -> i32 {
    unsafe { clear_err(out_err) };
    if ipc_ptr.is_null() {
        unsafe { set_err(out_err, "null ipc handle") };
        return -1;
    }
    let ipc = unsafe { &*ipc_ptr };
    if vault.is_null() {
        let mut s = ipc.shared.lock().unwrap();
        s.vault = None;
        s.entries.clear();
        return 0;
    }
    let entries: Vec<Entry> = if entries_json.is_null() {
        Vec::new()
    } else {
        let json = match unsafe { c_str(entries_json) } {
            Ok(s) => s,
            Err(e) => {
                unsafe { set_err(out_err, e) };
                return -1;
            }
        };
        match serde_json::from_str(json) {
            Ok(es) => es,
            Err(e) => {
                unsafe { set_err(out_err, e.to_string()) };
                return -1;
            }
        }
    };
    let mut s = ipc.shared.lock().unwrap();
    s.vault = Some(unsafe { (*vault).inner.clone() });
    s.entries = entries;
    0
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn verso_ipc_stop(ipc_ptr: *mut VersoIpc) {
    if !ipc_ptr.is_null() {
        let ipc = unsafe { Box::from_raw(ipc_ptr) };
        ipc.stop.store(true, Ordering::Relaxed);
        {
            let mut s = ipc.shared.lock().unwrap();
            s.vault = None;
            s.entries.clear();
        }
        // Wake the accept() loop so the thread exits and removes the socket.
        let _ = UnixStream::connect(&ipc.socket_path);
        let _ = std::fs::remove_file(&ipc.socket_path);
    }
}
