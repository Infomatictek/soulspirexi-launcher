use sha2::{Digest, Sha256};
fn main() {
    println!("cargo:rerun-if-changed=publish/SoulspireUpdater.exe");
    println!("cargo:rerun-if-changed=dist");
    let bytes = std::fs::read("publish/SoulspireUpdater.exe").expect("Run build.ps1 first");
    println!("cargo:rustc-env=UPDATER_HASH={:x}", Sha256::digest(bytes));
    tauri_build::build();
}
