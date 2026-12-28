//! Gooya for Windows and Linux: hold a key, talk, and the words are typed where the cursor is.
// No console window when started from Explorer.
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod audio;
mod catalog;
mod engine;
mod menu;
mod text;

#[cfg(windows)]
#[path = "windows.rs"]
mod platform;
#[cfg(target_os = "linux")]
#[path = "linux.rs"]
mod platform;
/// Elsewhere only the command line works. The Mac has its own app.
#[cfg(not(any(windows, target_os = "linux")))]
mod platform {
    pub fn run(_: crate::menu::App) -> Result<(), String> {
        Err("Only --transcribe and --install work here.".into())
    }
}

fn run() -> Result<(), String> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    match arguments.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["--transcribe", file, language] => println!("{}", engine::transcribe_file(file, language)?),
        ["--install", language] => {
            catalog::catalog().pack_for(language).ok_or("Unknown language")?.install()?;
            println!("installed {language}");
        }
        [] => {
            let settings = std::sync::Arc::new(std::sync::Mutex::new(catalog::Settings::load()));
            platform::run(menu::App { settings, installing: Default::default() })?;
        }
        _ => return Err("Usage: gooya [--transcribe file.wav language|auto] [--install language]".into()),
    }
    Ok(())
}

fn main() {
    if let Err(error) = run() {
        eprintln!("{error}");
        std::process::exit(1);
    }
}
