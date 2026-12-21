#![windows_subsystem = "windows"]
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    env,
    fs::{self, File},
    io::{BufRead, BufReader, Write},
    os::windows::{fs::OpenOptionsExt, process::CommandExt},
    path::PathBuf,
    process::{ChildStdin, Command, Stdio},
    sync::Mutex,
};
use tauri::{AppHandle, Emitter, Manager, State};

type Result<T> = std::result::Result<T, String>;
#[derive(Default)]
struct Session {
    busy: Mutex<()>,
    control: Mutex<Option<ChildStdin>>,
}

fn home() -> Result<PathBuf> {
    let root = PathBuf::from(env::var_os("APPDATA").ok_or("No roaming profile folder")?)
        .join("SoulspireXI");
    Ok(root.join("Launcher3"))
}
fn valid(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 32
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}
fn profile(name: &str) -> Result<PathBuf> {
    if !valid(name) {
        return Err("Use letters, digits, underscores or dashes for profiles.".into());
    }
    Ok(home()?.join(format!("profile-{name}")))
}
fn io(e: std::io::Error) -> String {
    e.to_string()
}

#[tauri::command]
fn profiles() -> Result<Value> {
    let root = home()?;
    let default = profile("Default")?;
    fs::create_dir_all(&default).map_err(io)?;
    // One-way migration. Never save 3.x changes into 2.x's rollback profile.
    let legacy = root.parent().unwrap().join("settings.json");
    let settings = default.join("settings.json");
    if legacy.is_file() && !settings.exists() {
        let data = fs::read(&legacy).map_err(io)?;
        serde_json::from_slice::<Value>(&data.strip_prefix(&[239, 187, 191]).unwrap_or(&data))
            .map_err(|_| "Invalid legacy settings")?;
        let tmp = default.join(format!("import-{}.tmp", std::process::id()));
        File::create_new(&tmp)
            .map_err(io)?
            .write_all(&data)
            .map_err(io)?;
        fs::rename(tmp, settings).map_err(io)?;
    }
    let mut names = vec![];
    for entry in fs::read_dir(root).map_err(io)?.flatten() {
        if let Some(n) = entry.file_name().to_string_lossy().strip_prefix("profile-") {
            if valid(n) && entry.path().is_dir() {
                names.push(n.to_string())
            }
        }
    }
    names.sort();
    Ok(json!(names))
}

#[tauri::command]
fn pause(session: State<Session>, paused: bool) -> Result<()> {
    let mut guard = session.control.lock().unwrap();
    let pipe = guard.as_mut().ok_or("No active transfer")?;
    writeln!(pipe, "{}", if paused { "pause" } else { "resume" }).map_err(io)
}

mod game;
mod startup;
// The installer can lose power between replacing the EXE and the updater.
// Recover with the archived copy of this exact companion, never an unverified
// neighbor or a path supplied by the local journal.
fn verified_worker(path: &std::path::Path) -> Result<File> {
    let mut file = File::options()
        .read(true)
        .share_mode(1)
        .open(path)
        .map_err(io)?;
    let mut hash = Sha256::new();
    std::io::copy(&mut file, &mut hash).map_err(io)?;
    if format!("{:x}", hash.finalize()) != env!("UPDATER_HASH") {
        return Err("Updater integrity failed. Restore the signed launcher pair.".into());
    }
    Ok(file)
}

fn archived_updater(root: &std::path::Path, mode: &str) -> Result<()> {
    let archive = root
        .join("releases")
        .join(env!("CARGO_PKG_VERSION"))
        .join("SoulspireUpdater.exe");
    let _lock = verified_worker(&archive)?;
    Command::new(&archive)
        .arg(mode)
        .arg("--install-root")
        .arg(root)
        .arg("--parent-pid")
        .arg(std::process::id().to_string())
        .creation_flags(0x08000000)
        .spawn()
        .map_err(io)?;
    Ok(())
}

fn execute(
    app: AppHandle,
    action: String,
    name: String,
    options: Value,
    password: String,
) -> Result<Value> {
    let session = app.state::<Session>();
    let _job = session
        .busy
        .try_lock()
        .map_err(|_| "Another operation is running")?;
    if !matches!(
        action.as_str(),
        "load" | "save" | "refresh" | "sync" | "play" | "verify" | "rollback" | "update" | "retail" | "startup" | "play-update"
    ) {
        return Err("Unknown command".into());
    }
    let home = profile(&name)?;
    let worker = env::current_exe()
        .map_err(io)?
        .with_file_name("SoulspireUpdater.exe");
    let root = worker.parent().ok_or("Invalid install path")?;
    if root.join("pending-release-pair.json").exists() {
        if action != "load" {
            return Err("Restart the launcher to finish recovery.".into());
        }
        archived_updater(root, "--recover")?;
        app.exit(0);
        return Ok(Value::Null);
    }
    let file = verified_worker(&worker)?;
    let mut child = Command::new(&worker)
        .arg("--worker")
        .creation_flags(0x08000000)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(io)?;
    drop(file);
    let mut input = child.stdin.take().unwrap();
    let options = if matches!(action.as_str(), "startup" | "play-update") {
        json!({"skip": skip_automatic_update(&action, env::args().skip(1))})
    } else {
        options
    };
    let request = json!({"action":action,"home":home,"parent":std::process::id(),"options":options,"password":password});
    writeln!(input, "{request}").map_err(io)?;
    drop(request);
    *session.control.lock().unwrap() = Some(input);
    let mut result =
        Err("Updater unavailable. Restore the signed launcher and updater together.".into());
    for line in BufReader::new(child.stdout.take().unwrap())
        .lines()
        .map_while(std::result::Result::ok)
    {
        let Ok(mut v) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        if v.get("progress").is_some() {
            let _ = app.emit("transfer", v);
        } else if let Some(error) = v["error"].as_str() {
            result = Err(error.into());
            break;
        } else if v.get("result").is_some() {
            result = Ok(v["result"].take());
            break;
        }
    }
    session.control.lock().unwrap().take();
    let exit = child.wait().map_err(io)?;
    if !exit.success() && result.is_ok() {
        return Err("Updater failed".into());
    }
    if let Ok(v) = &mut result {
        if action == "play" {
            let launch = v
                .as_object_mut()
                .and_then(|o| o.remove("handoff"))
                .ok_or("Missing native launch plan")?;
            game::launch(launch)?;
        }
        if v["exit"] == true {
            app.exit(0);
        }
    }
    result
}
#[tauri::command]
async fn run(
    app: AppHandle,
    action: String,
    name: String,
    options: Value,
    password: String,
) -> Result<Value> {
    tauri::async_runtime::spawn_blocking(move || execute(app, action, name, options, password))
        .await
        .map_err(|e| e.to_string())?
}

fn skip_automatic_update(action: &str, mut args: impl Iterator<Item = String>) -> bool {
    args.any(|arg| {
        arg == "--update-failed"
            || (action == "startup" && matches!(arg.as_str(), "--just-updated" | "--rolled-back"))
    })
}

#[tauri::command]
fn startup_failed(app: AppHandle) {
    if env::args_os().any(|arg| arg == "--just-updated") {
        app.exit(1);
    }
}

// WebView2 is needed before Tauri can display even an error page. Only
// invoke our hash-checked, self-contained companion for a missing runtime.
fn ensure_webview() -> Result<bool> {
    if tauri::webview_version().is_ok() {
        return Ok(true);
    }
    let worker = env::current_exe()
        .map_err(io)?
        .with_file_name("SoulspireUpdater.exe");
    let _lock = verified_worker(&worker)?;
    let status = Command::new(worker)
        .arg("--ensure-webview")
        .creation_flags(0x08000000)
        .status()
        .map_err(io)?;
    Ok(status.success())
}

fn main() {
    match ensure_webview() {
        Ok(true) => {}
        Ok(false) => std::process::exit(1),
        Err(_) => {
            startup::missing_worker();
            std::process::exit(1);
        }
    }
    let result = tauri::Builder::default()
        .manage(Session::default())
        .invoke_handler(tauri::generate_handler![profiles, run, pause, startup_failed])
        .run(tauri::generate_context!());
    if result.is_err() {
        // On first start the staged runner owns automatic rollback.
        if env::args_os().any(|arg| arg == "--just-updated") {
            std::process::exit(1);
        }
        startup::offer_recovery(|| {
            let exe = env::current_exe().map_err(io)?;
            let root = exe.parent().ok_or("Invalid install path")?;
            archived_updater(root, "--rollback")
        });
        std::process::exit(1);
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn no_update_loop_on_restart() {
        for flag in ["--just-updated", "--rolled-back", "--update-failed"] {
            assert!(skip_automatic_update("startup", [flag.to_string()].into_iter()));
            assert_eq!(
                skip_automatic_update("play-update", [flag.to_string()].into_iter()),
                flag == "--update-failed"
            );
        }
        assert!(!skip_automatic_update("startup", std::iter::empty()));
        assert!(!skip_automatic_update("play-update", std::iter::empty()));
    }
    #[test]
    fn isolated_profile_names() {
        assert!(valid("Alt-02"));
        for n in ["", "../a", r"..\me", "x:y", "x."] {
            assert!(!valid(n))
        }
    }
}
