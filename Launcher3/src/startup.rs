use windows_sys::Win32::UI::WindowsAndMessaging::{
    MessageBoxW, IDYES, MB_DEFBUTTON2, MB_ICONWARNING, MB_OK, MB_YESNO,
};

fn dialog(message: &str, flags: u32) -> i32 {
    let title: Vec<_> = "SoulspireXI Launcher\0".encode_utf16().collect();
    let text: Vec<_> = message.encode_utf16().chain(Some(0)).collect();
    // Both NUL-terminated buffers live through this synchronous Win32 call.
    unsafe {
        MessageBoxW(
            std::ptr::null_mut(),
            text.as_ptr(),
            title.as_ptr(),
            MB_ICONWARNING | flags,
        )
    }
}

pub fn missing_worker() {
    dialog(
        "WebView2 is missing and its setup helper could not start. Run SoulspireSetup.exe again or restore the signed launcher and updater together.",
        MB_OK,
    );
}

pub fn offer_recovery(rollback: impl FnOnce() -> Result<(), String>) {
    let answer = dialog(
        "Launcher 3 could not open. Install or repair Microsoft Edge WebView2 Runtime.\n\nTry to restore the previous verified launcher now?",
        MB_YESNO | MB_DEFBUTTON2,
    );
    if answer == IDYES && rollback().is_err() {
        dialog(
            "Could not start verified recovery. Repair WebView2 or restore the signed launcher and updater together.",
            MB_OK,
        );
    }
}
