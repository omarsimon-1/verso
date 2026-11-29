use verso::ipc;
#[cfg(feature = "gui")]
use verso::ui;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.is_empty() {
        #[cfg(feature = "gui")]
        {
            ui::run();
            return;
        }
        #[cfg(not(feature = "gui"))]
        {
            #[cfg(target_os = "macos")]
            if launch_mac_app() {
                return;
            }
            let _ = ipc::cli(&["help".to_string()]);
            return;
        }
    }
    if let Err(e) = ipc::cli(&args) {
        eprintln!("{e}");
        std::process::exit(1);
    }
}

#[cfg(all(not(feature = "gui"), target_os = "macos"))]
fn launch_mac_app() -> bool {
    if let Ok(exe) = std::env::current_exe().and_then(|p| p.canonicalize()) {
        // Expected bundle layout: Verso.app/Contents/Resources/bin/verso
        if let Some(app) = exe
            .parent()
            .and_then(|p| p.parent())
            .and_then(|p| p.parent())
            .and_then(|p| p.parent())
        {
            if app.extension().and_then(|e| e.to_str()) == Some("app") {
                return std::process::Command::new("open")
                    .arg(app)
                    .status()
                    .is_ok_and(|s| s.success());
            }
        }
    }
    false
}
