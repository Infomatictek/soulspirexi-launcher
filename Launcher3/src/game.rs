use super::{io, Result};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::{
    fs::File,
    io::Write,
    os::windows::fs::OpenOptionsExt,
    path::PathBuf,
    process::{Command, Stdio},
};

fn field<'a>(plan: &'a Value, key: &str) -> Result<&'a str> {
    plan[key]
        .as_str()
        .filter(|s| !s.chars().any(char::is_control))
        .ok_or_else(|| format!("Invalid {key}"))
}

fn args(plan: &Value) -> Result<Vec<String>> {
    let mut args = vec![
        "--ini",
        field(plan, "ini")?,
        "--server",
        field(plan, "host")?,
    ];
    if !field(plan, "username")?.is_empty() {
        args.extend(["--user", field(plan, "username")?]);
        if !field(plan, "password")?.is_empty() {
            args.push("--password-stdin");
        }
    }
    match field(plan, "language")? {
        lang @ ("JP" | "EU") => args.extend(["--lang", lang]),
        "US" => (),
        _ => return Err("Unsupported language".into()),
    }
    Ok(args.into_iter().map(String::from).collect())
}

fn unlock(protected: &str) -> Result<String> {
    use base64::{engine::general_purpose::STANDARD, Engine};
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::{
        Foundation::LocalFree,
        Security::Cryptography::{
            CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
        },
    };
    if protected.is_empty() {
        return Ok(String::new());
    }
    let mut bytes = STANDARD
        .decode(protected)
        .map_err(|_| "Invalid protected profile.")?;
    let blob = CRYPT_INTEGER_BLOB {
        cbData: bytes.len() as u32,
        pbData: bytes.as_mut_ptr(),
    };
    let mut out = CRYPT_INTEGER_BLOB::default();
    // DPAPI owns the output allocation until LocalFree. Never expose cleartext over IPC.
    unsafe {
        if CryptUnprotectData(
            &blob,
            null_mut(),
            null(),
            null(),
            null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut out,
        ) == 0
            || out.pbData.is_null()
        {
            return Err("Re-enter your password in Settings for this Windows account.".into());
        }
        let raw = std::slice::from_raw_parts_mut(out.pbData, out.cbData as usize);
        let password = String::from_utf8(raw.to_vec());
        raw.fill(0);
        LocalFree(out.pbData.cast());
        password.map_err(|_| "Invalid credential encoding.".into())
    }
}

pub fn launch(mut plan: Value) -> Result<()> {
    let dir = PathBuf::from(field(&plan, "profile")?);
    let exe = dir.join("VanaCore.exe");
    let mut f = File::options()
        .read(true)
        .share_mode(1)
        .open(&exe)
        .map_err(io)?;
    let mut hash = Sha256::new();
    std::io::copy(&mut f, &mut hash).map_err(io)?;
    if !format!("{:x}", hash.finalize()).eq_ignore_ascii_case(field(&plan, "sha256")?) {
        return Err("VanaCore changed. Run Repair.".into());
    }
    plan["password"] = unlock(field(&plan, "protectedPassword")?)?.into();
    let arguments = args(&plan)?;
    if field(&plan, "username")?.trim().is_empty() || field(&plan, "password")?.is_empty() {
        return Err("Enter your account and password before playing.".into());
    }
    let mut game = Command::new(exe)
        .current_dir(dir)
        .args(arguments)
        .stdin(Stdio::piped())
        .spawn()
        .map_err(io)?;
    if let Some(mut stdin) = game.stdin.take() {
        writeln!(stdin, "{}", field(&plan, "password")?).map_err(io)?;
    }
    Ok(())
}

#[test]
fn secrets_never_in_args() {
    let mut p = serde_json::json!({"ini":"one.ini","host":"server","username":"player","password":"example only","language":"JP"});
    let a = args(&p).unwrap();
    assert!(a.contains(&"--password-stdin".to_string()));
    assert!(!a.join(" ").contains("example only"));
    p["password"] = "a\nb".into();
    assert!(args(&p).is_err());
}
