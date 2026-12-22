//! Gives the Windows programs their icon and their name, which the firewall and Task Manager show.

const ICON: &str = "packaging/windows/flaccy-server.ico";

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-changed={ICON}");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }
    let mut resource = winresource::WindowsResource::new();
    resource
        .set_icon(ICON)
        .set("ProductName", "Flaccy Server")
        .set("FileDescription", "Flaccy Server")
        .set("CompanyName", "Midgar Oy")
        .set("LegalCopyright", "Midgar Oy, GPL-3.0");
    if let Err(error) = resource.compile() {
        println!("cargo:warning=the Windows programs have no icon and no name: {error}");
    }
}
