//! The talk key (a low-level keyboard hook), typing (SendInput) and the tray icon.

use crate::engine::{Engine, Msg, Output, Phase};
use crate::menu::{Action, App, Item, icon};
use std::collections::HashMap;
use std::ptr::{null, null_mut};
use std::sync::atomic::{AtomicBool, AtomicU16, AtomicU8, Ordering};
use std::sync::mpsc::{Sender, channel};
use std::sync::{Mutex, OnceLock};
use tray_icon::menu::{CheckMenuItem, IsMenuItem, Menu, MenuEvent, MenuItem, PredefinedMenuItem, Submenu};
use tray_icon::{Icon, TrayIcon, TrayIconBuilder};
use windows_sys::Win32::Foundation::{ERROR_ALREADY_EXISTS, GetLastError, LPARAM, LRESULT, WPARAM};
use windows_sys::Win32::System::Console::{ATTACH_PARENT_PROCESS, AttachConsole};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::Threading::CreateMutexW;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::*;
use windows_sys::Win32::UI::WindowsAndMessaging::*;

/// Marks the keys Gooya types, so the hook leaves them alone.
const OURS: usize = 0x676F_6F79;

static KEYS: OnceLock<Mutex<Sender<Msg>>> = OnceLock::new();
static TALK: AtomicU16 = AtomicU16::new(VK_RCONTROL);
static HELD: AtomicBool = AtomicBool::new(false);
static PHASE: AtomicU8 = AtomicU8::new(0);
static ERROR: Mutex<String> = Mutex::new(String::new());

fn send(message: Msg) {
    if let Some(sender) = KEYS.get() {
        let _ = sender.lock().unwrap_or_else(|e| e.into_inner()).send(message);
    }
}

/// Swallows the talk key, so it never acts as Ctrl or Alt on the words typed while it is held.
unsafe extern "system" fn hook(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if code >= 0 {
        // SAFETY: for a WH_KEYBOARD_LL hook, lparam points to a KBDLLHOOKSTRUCT.
        let key = unsafe { &*(lparam as *const KBDLLHOOKSTRUCT) };
        let down = wparam as u32 == WM_KEYDOWN || wparam as u32 == WM_SYSKEYDOWN;
        if key.dwExtraInfo != OURS {
            if key.vkCode == TALK.load(Ordering::SeqCst) as u32 {
                // Holding a key repeats it, and only the first press counts.
                if HELD.swap(down, Ordering::SeqCst) != down {
                    send(if down { Msg::Press } else { Msg::Release });
                }
                return 1;
            }
            if key.vkCode == VK_ESCAPE as u32 && down && HELD.load(Ordering::SeqCst) {
                send(Msg::Cancel);
                return 1;
            }
        }
    }
    unsafe { CallNextHookEx(null_mut(), code, wparam, lparam) }
}

fn key(vk: u16, scan: u16, flags: u32) -> INPUT {
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: vk, wScan: scan, dwFlags: flags, time: 0, dwExtraInfo: OURS } },
    }
}

struct Typist;

impl Output for Typist {
    fn type_text(&mut self, text: &str) {
        let mut inputs = vec![];
        for unit in text.encode_utf16() {
            let (vk, scan, flags) = if unit == '\n' as u16 { (VK_RETURN, 0, 0) } else { (0, unit, KEYEVENTF_UNICODE) };
            inputs.push(key(vk, scan, flags));
            inputs.push(key(vk, scan, flags | KEYEVENTF_KEYUP));
        }
        // SAFETY: the slice is valid for the length given.
        let sent = unsafe { SendInput(inputs.len() as u32, inputs.as_ptr(), size_of::<INPUT>() as i32) };
        if sent != inputs.len() as u32 {
            self.report("Windows blocked the typing. Apps run as administrator need Gooya run the same way.");
        }
    }

    fn show(&mut self, phase: Phase) {
        PHASE.store(phase as u8, Ordering::SeqCst);
    }

    fn report(&mut self, message: &str) {
        report(message);
    }
}

fn report(message: &str) {
    eprintln!("{message}");
    *ERROR.lock().unwrap_or_else(|e| e.into_inner()) = message.to_string();
}

fn add(items: &[Item], menu: &dyn Fn(&dyn IsMenuItem), actions: &mut HashMap<String, Action>) {
    for item in items {
        match item {
            Item::Entry { label, checked, action } => {
                let id = actions.len().to_string();
                actions.insert(id.clone(), action.clone());
                match checked {
                    Some(on) => menu(&CheckMenuItem::with_id(id, label, true, *on, None)),
                    None => menu(&MenuItem::with_id(id, label, true, None)),
                }
            }
            Item::Sub { label, items } => {
                let sub = Submenu::new(label, true);
                add(items, &|item| drop(sub.append(item)), actions);
                menu(&sub);
            }
            Item::Separator => menu(&PredefinedMenuItem::separator()),
        }
    }
}

fn build(app: &App) -> (Menu, HashMap<String, Action>) {
    let (menu, mut actions) = (Menu::new(), HashMap::new());
    add(&app.menu(), &|item| drop(menu.append(item)), &mut actions);
    (menu, actions)
}

fn image(listening: bool) -> Result<Icon, String> {
    let (pixels, width, height) = icon(listening);
    Icon::from_rgba(pixels, width, height).map_err(|e| e.to_string())
}

fn refresh(tray: &TrayIcon, listening: bool) {
    if let Ok(icon) = image(listening) {
        let _ = tray.set_icon(Some(icon));
    }
}

pub fn run(app: App) -> Result<(), String> {
    // SAFETY: plain Win32 calls with valid arguments; the message loop runs on the thread that set the hook.
    unsafe {
        AttachConsole(ATTACH_PARENT_PROCESS);
        let name: Vec<u16> = "Local\\Gooya\0".encode_utf16().collect();
        if CreateMutexW(null(), 0, name.as_ptr()).is_null() || GetLastError() == ERROR_ALREADY_EXISTS {
            return Err("Gooya is already running.".into());
        }
        TALK.store(
            match app.settings().talk_key.as_str() {
                "right-alt" => VK_RMENU,
                "right-win" => VK_RWIN,
                "caps-lock" => VK_CAPITAL,
                _ => VK_RCONTROL,
            },
            Ordering::SeqCst,
        );
        let (sender, messages) = channel();
        let _ = KEYS.set(Mutex::new(sender.clone()));
        let engine = Engine::new(app.settings.clone(), sender, messages, Typist);
        std::thread::spawn(move || engine.run());
        if SetWindowsHookExW(WH_KEYBOARD_LL, Some(hook), GetModuleHandleW(null()), 0).is_null() {
            return Err("The talk key could not be watched.".into());
        }

        let (menu, mut actions) = build(&app);
        let tray = TrayIconBuilder::new()
            .with_menu(Box::new(menu))
            .with_icon(image(false)?)
            .with_tooltip("Gooya")
            .build()
            .map_err(|e| e.to_string())?;
        SetTimer(null_mut(), 0, 150, None);
        let (mut phase, mut ticks, mut shown) = (0, 0u32, String::new());
        let mut message: MSG = std::mem::zeroed();
        while GetMessageW(&mut message, null_mut(), 0, 0) > 0 {
            TranslateMessage(&message);
            DispatchMessageW(&message);
            let mut changed = false;
            while let Ok(event) = MenuEvent::receiver().try_recv() {
                if let Some(action) = actions.get(&event.id.0) {
                    if !app.perform(action.clone(), report) {
                        return Ok(());
                    }
                    changed = true;
                }
            }
            if message.message == WM_TIMER {
                ticks += 1;
                let now = PHASE.load(Ordering::SeqCst);
                if now != phase {
                    phase = now;
                    refresh(&tray, phase == Phase::Listening as u8);
                }
                let error = ERROR.lock().unwrap_or_else(|e| e.into_inner()).clone();
                if error != shown {
                    // Tray tooltips are short.
                    let tip: String = format!("Gooya: {error}").chars().take(120).collect();
                    let _ = tray.set_tooltip(Some(tip));
                    shown = error;
                }
                // Downloads finish on their own.
                changed |= ticks % 20 == 0 && !app.installing.lock().unwrap_or_else(|e| e.into_inner()).is_empty();
            }
            if changed {
                let (menu, new) = build(&app);
                actions = new;
                tray.set_menu(Some(Box::new(menu)));
            }
        }
    }
    Ok(())
}
