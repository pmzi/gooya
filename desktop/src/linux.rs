//! X11: the talk key, typing (XTest) and the tray icon (StatusNotifierItem).

use crate::engine::{Engine, Msg, Output, Phase};
use crate::menu::{Action, App, Item, icon};
use enigo::{Enigo, Keyboard, Settings as Typing};
use ksni::blocking::TrayMethods;
use ksni::menu::{CheckmarkItem, MenuItem, StandardItem, SubMenu};
use std::sync::mpsc::{Sender, channel};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use x11rb::connection::Connection;
use x11rb::protocol::Event;
use x11rb::protocol::xproto::*;
use x11rb::rust_connection::RustConnection;

/// A keysym no app reacts to. An empty mapping would not do: typing Unicode borrows empty keys.
const VOID: u32 = 0x00ff_ffff;
const ESCAPE: u8 = 9;

/// Keycode (the same on every evdev X server) and its usual keysym.
fn talk_key(name: &str) -> (u8, u32) {
    match name {
        "right-alt" => (108, 0xffea),
        "right-win" => (134, 0xffec),
        "caps-lock" => (66, 0xffe5),
        _ => (105, 0xffe4),
    }
}

/// The talk key with its own job taken away while Gooya runs, and everything needed to give it back.
struct Remap {
    code: u8,
    symbols: Vec<u32>,
    width: u8,
    modifiers: Vec<u8>,
}

impl Remap {
    fn apply(x: &RustConnection, code: u8, usual: u32) -> Result<Remap, Box<dyn std::error::Error>> {
        let mapping = x.get_keyboard_mapping(code, 1)?.reply()?;
        let width = mapping.keysyms_per_keycode;
        let mut symbols = mapping.keysyms;
        // Left over from a run that was killed.
        if symbols.first() == Some(&VOID) {
            symbols = vec![0; width as usize];
            symbols[0] = usual;
        }
        let modifiers = x.get_modifier_mapping()?.reply()?.keycodes;
        let mut void = vec![0; width as usize];
        void[0] = VOID;
        x.change_keyboard_mapping(1, code, width, &void)?.check()?;
        let without: Vec<u8> = modifiers.iter().map(|&m| if m == code { 0 } else { m }).collect();
        x.set_modifier_mapping(&without)?.reply()?;
        // A repeat would grab the keyboard again in the middle of typing.
        x.change_keyboard_control(&ChangeKeyboardControlAux::new().key(u32::from(code)).auto_repeat_mode(AutoRepeatMode::OFF))?
            .check()?;
        Ok(Remap { code, symbols, width, modifiers })
    }

    fn restore(&self, x: &RustConnection) -> Result<(), Box<dyn std::error::Error>> {
        x.change_keyboard_mapping(1, self.code, self.width, &self.symbols)?.check()?;
        x.set_modifier_mapping(&self.modifiers)?.reply()?;
        x.change_keyboard_control(
            &ChangeKeyboardControlAux::new().key(u32::from(self.code)).auto_repeat_mode(AutoRepeatMode::DEFAULT),
        )?
        .check()?;
        Ok(())
    }
}

fn down(keys: &[u8; 32], code: u8) -> bool {
    keys[code as usize / 8] & (1 << (code % 8)) != 0
}

/// A grab sees the key go down. The grab is then let go at once, or Gooya's own typing would come back to
/// it, and the release is found by asking for the keyboard's state.
fn watch(x: &RustConnection, code: u8, to: &Sender<Msg>) -> Result<(), Box<dyn std::error::Error>> {
    loop {
        let Event::KeyPress(press) = x.wait_for_event()? else { continue };
        if press.detail != code {
            continue;
        }
        x.ungrab_keyboard(x11rb::CURRENT_TIME)?;
        x.flush()?;
        to.send(Msg::Press)?;
        let mut cancelled = false;
        loop {
            std::thread::sleep(Duration::from_millis(15));
            let keys = x.query_keymap()?.reply()?.keys;
            if !down(&keys, code) {
                break;
            }
            if down(&keys, ESCAPE) && !cancelled {
                cancelled = true;
                to.send(Msg::Cancel)?;
            }
        }
        to.send(Msg::Release)?;
        while x.poll_for_event()?.is_some() {}
    }
}

struct Tray {
    app: App,
    phase: Phase,
    error: String,
    quit: Sender<()>,
}

type Shared = Arc<Mutex<Option<ksni::blocking::Handle<Tray>>>>;

fn entries(items: Vec<Item>) -> Vec<MenuItem<Tray>> {
    items
        .into_iter()
        .map(|item| match item {
            Item::Entry { label, checked, action } => {
                let activate = Box::new(move |tray: &mut Tray| tray.perform(action.clone()));
                match checked {
                    Some(checked) => CheckmarkItem { label, checked, activate, ..Default::default() }.into(),
                    None => StandardItem { label, activate, ..Default::default() }.into(),
                }
            }
            Item::Sub { label, items } => SubMenu { label, submenu: entries(items), ..Default::default() }.into(),
            Item::Separator => MenuItem::Separator,
        })
        .collect()
}

impl Tray {
    fn perform(&mut self, action: Action) {
        if !self.app.perform(action, |e| eprintln!("{e}")) {
            let _ = self.quit.send(());
        }
    }
}

impl ksni::Tray for Tray {
    fn id(&self) -> String {
        "gooya".into()
    }

    fn title(&self) -> String {
        if self.error.is_empty() { "Gooya".into() } else { format!("Gooya: {}", self.error) }
    }

    fn icon_pixmap(&self) -> Vec<ksni::Icon> {
        let (mut pixels, width, height) = icon(self.phase == Phase::Listening);
        // RGBA to ARGB.
        for pixel in pixels.chunks_exact_mut(4) {
            pixel.rotate_right(1);
        }
        vec![ksni::Icon { width: width as i32, height: height as i32, data: pixels }]
    }

    fn menu(&self) -> Vec<MenuItem<Self>> {
        entries(self.app.menu())
    }
}

struct Typist {
    enigo: Enigo,
    tray: Shared,
}

impl Typist {
    fn update(&self, edit: impl FnOnce(&mut Tray)) {
        if let Some(tray) = self.tray.lock().unwrap_or_else(|e| e.into_inner()).as_ref() {
            tray.update(edit);
        }
    }
}

impl Output for Typist {
    fn type_text(&mut self, text: &str) {
        if let Err(e) = self.enigo.text(text) {
            self.report(&format!("Typing failed: {e}"));
        }
    }

    fn show(&mut self, phase: Phase) {
        self.update(|tray| tray.phase = phase);
    }

    fn report(&mut self, message: &str) {
        eprintln!("{message}");
        self.update(|tray| tray.error = message.to_string());
    }
}

pub fn run(app: App) -> Result<(), String> {
    let say = |e: &dyn std::fmt::Display| e.to_string();
    if std::env::var_os("WAYLAND_DISPLAY").is_some() {
        eprintln!("Gooya supports X11 only. Under Wayland it types into X11 apps at best.");
    }
    let (x, screen) = x11rb::connect(None).map_err(|e| format!("No X11 display: {e}"))?;
    let root = x.setup().roots[screen].root;
    let (code, usual) = talk_key(&app.settings().talk_key);
    x.grab_key(false, root, ModMask::ANY, code, GrabMode::ASYNC, GrabMode::ASYNC)
        .map_err(|e| say(&e))?
        .check()
        .map_err(|_| "The talk key is taken. Is Gooya already running?".to_string())?;
    let enigo = Enigo::new(&Typing::default()).map_err(|e| say(&e))?;
    let remap = Arc::new(Remap::apply(&x, code, usual).map_err(|e| say(&e))?);
    let x = Arc::new(x);

    // Quit, a signal and a lost keyboard all end here, so the key gets its own job back.
    let (quit, quitting) = channel();
    let signal = quit.clone();
    ctrlc::set_handler(move || drop(signal.send(()))).map_err(|e| say(&e))?;

    let shared: Shared = Default::default();
    let (sender, messages) = channel();
    let engine = Engine::new(app.settings.clone(), sender.clone(), messages, Typist { enigo, tray: shared.clone() });
    std::thread::spawn(move || engine.run());
    let watcher = (x.clone(), quit.clone());
    std::thread::spawn(move || {
        if let Err(e) = watch(&watcher.0, code, &sender) {
            eprintln!("The talk key stopped working: {e}");
        }
        let _ = watcher.1.send(());
    });
    match (Tray { app: app.clone(), phase: Phase::Ready, error: String::new(), quit }).spawn() {
        Ok(handle) => *shared.lock().unwrap_or_else(|e| e.into_inner()) = Some(handle),
        Err(e) => eprintln!("No tray icon ({e}). Change settings in {}.", crate::catalog::settings_file().display()),
    }

    loop {
        match quitting.recv_timeout(Duration::from_secs(3)) {
            Ok(()) => break,
            // Downloads finish on their own, and the menu has to show it.
            Err(_) => {
                if let Some(tray) = shared.lock().unwrap_or_else(|e| e.into_inner()).as_ref() {
                    tray.update(|_| {});
                }
            }
        }
    }
    remap.restore(&x).map_err(|e| say(&e))
}
