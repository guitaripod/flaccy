//! Runs `flaccy-server` without a window on Windows; see [`flaccy_server::keeper`].
#![cfg_attr(windows, windows_subsystem = "windows")]

#[cfg(windows)]
fn main() {
    std::process::exit(flaccy_server::keeper::keep_running());
}

#[cfg(not(windows))]
fn main() {
    eprintln!("flaccy-serverw runs the server without a window on Windows. Here, run `flaccy-server serve`.");
    std::process::exit(1);
}
