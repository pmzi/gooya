//! What the tray menu holds. Each platform draws it its own way.

use crate::catalog::{Settings, catalog, settings_file};
use std::sync::{Arc, Mutex};

#[derive(Clone, Debug, PartialEq)]
pub enum Action {
    Language(String),
    Install(String),
    ToggleFillers,
    OpenSettings,
    Quit,
}

pub enum Item {
    /// A checkable or plain entry.
    Entry { label: String, checked: Option<bool>, action: Action },
    Sub { label: String, items: Vec<Item> },
    Separator,
}

#[derive(Clone)]
pub struct App {
    pub settings: Arc<Mutex<Settings>>,
    /// Packs being downloaded.
    pub installing: Arc<Mutex<Vec<String>>>,
}

impl App {
    pub fn settings(&self) -> Settings {
        self.settings.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    fn change(&self, edit: impl FnOnce(&mut Settings)) {
        let mut settings = self.settings.lock().unwrap_or_else(|e| e.into_inner());
        edit(&mut settings);
        settings.save();
    }

    pub fn menu(&self) -> Vec<Item> {
        let settings = self.settings();
        let entry = |label: &str, checked, action| Item::Entry { label: label.into(), checked, action };
        let language = |id: &str, name: &str| entry(name, Some(settings.language == id), Action::Language(id.into()));
        let mut languages = vec![language("auto", "Auto")];
        languages.extend(catalog().installed_languages().iter().map(|l| language(&l.id, &l.name)));
        let installing = self.installing.lock().unwrap_or_else(|e| e.into_inner()).clone();
        let downloads = catalog()
            .packs
            .iter()
            .filter(|p| !p.installed())
            .map(|p| {
                let busy = if installing.contains(&p.id) { "Downloading " } else { "" };
                entry(&format!("{busy}{}", p.name()), None, Action::Install(p.id.clone()))
            })
            .collect();
        vec![
            Item::Sub { label: "Language".into(), items: languages },
            Item::Sub { label: "Download a language".into(), items: downloads },
            entry("Remove filler words", Some(settings.remove_fillers), Action::ToggleFillers),
            entry("Settings file", None, Action::OpenSettings),
            Item::Separator,
            entry("Quit Gooya", None, Action::Quit),
        ]
    }

    /// Returns false to quit. `report` gets download errors.
    pub fn perform(&self, action: Action, report: impl Fn(&str) + Send + 'static) -> bool {
        match action {
            Action::Language(id) => self.change(|s| s.language = id),
            Action::ToggleFillers => self.change(|s| s.remove_fillers = !s.remove_fillers),
            Action::OpenSettings => {
                let program = if cfg!(windows) { "notepad" } else { "xdg-open" };
                if let Err(e) = std::process::Command::new(program).arg(settings_file()).spawn() {
                    report(&e.to_string());
                }
            }
            Action::Install(id) => {
                let installing = self.installing.clone();
                let mut busy = installing.lock().unwrap_or_else(|e| e.into_inner());
                if busy.contains(&id) {
                    return true;
                }
                busy.push(id.clone());
                drop(busy);
                let installing = self.installing.clone();
                std::thread::spawn(move || {
                    if let Some(pack) = catalog().packs.iter().find(|p| p.id == id)
                        && let Err(e) = pack.install()
                    {
                        report(&e);
                    }
                    installing.lock().unwrap_or_else(|e| e.into_inner()).retain(|i| *i != id);
                });
            }
            Action::Quit => return false,
        }
        true
    }
}

/// The app icon, or a red dot while listening: RGBA pixels, width and height.
pub fn icon(listening: bool) -> (Vec<u8>, u32, u32) {
    if listening {
        let size = 64u32;
        let mut pixels = vec![0; (size * size * 4) as usize];
        for (i, pixel) in pixels.chunks_exact_mut(4).enumerate() {
            let (x, y) = ((i as u32 % size) as f32 - 31.5, (i as u32 / size) as f32 - 31.5);
            if x * x + y * y <= 28.0 * 28.0 {
                pixel.copy_from_slice(&[255, 0x47, 0x57, 255]);
            }
        }
        return (pixels, size, size);
    }
    let decoder = png::Decoder::new(&include_bytes!("../../site/assets/icon-180.png")[..]);
    let mut reader = decoder.read_info().expect("icon");
    let mut pixels = vec![0; reader.output_buffer_size()];
    let info = reader.next_frame(&mut pixels).expect("icon");
    pixels.truncate(info.buffer_size());
    if info.color_type == png::ColorType::Rgb {
        pixels = pixels.chunks_exact(3).flat_map(|p| [p[0], p[1], p[2], 255]).collect();
    }
    (pixels, info.width, info.height)
}
