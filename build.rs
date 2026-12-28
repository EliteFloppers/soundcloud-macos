fn main() {
    println!("cargo:rerun-if-changed=VERSION");
    assert_eq!(include_str!("VERSION").trim(), env!("CARGO_PKG_VERSION"));
    #[cfg(windows)]
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        println!("cargo:rerun-if-changed=Resources/SoundCloud.ico");
        println!("cargo:rerun-if-changed=Resources/app.manifest");
        winresource::WindowsResource::new()
            .set_icon("Resources/SoundCloud.ico")
            .set_manifest_file("Resources/app.manifest")
            .set("ProductName", "SoundCloud")
            .set("FileDescription", "SoundCloud")
            .set("OriginalFilename", "SoundCloud.exe")
            .set("ProductVersion", env!("CARGO_PKG_VERSION"))
            .set("FileVersion", concat!(env!("CARGO_PKG_VERSION"), ".0"))
            .compile()
            .expect("compile Windows resources");
    }
}
