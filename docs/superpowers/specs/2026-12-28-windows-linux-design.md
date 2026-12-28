# Windows and Linux app

**Intent:** bring Gooya's hold-to-talk dictation to Windows and Linux, without tone rewriting for now.

**Goals:** hold a key, talk, text appears at the cursor while talking; on-device TinyASR; language packs;
filler word removal by word list. **Non-goals:** tone rewriting, changes to the Mac app, a release.

**Approaches**
- One Rust app using TinyASR as a library (picked): small, one core for both systems.
- Port the Swift code: AppKit, Carbon and Apple's model do not exist there.
- Electron or Tauri shell: a heavier app, and the hard parts (key hook, typing) stay native.

**My calls:** tray menu only, no window; Right Ctrl as the default key, because Right Alt is AltGr on many
layouts; X11 before Wayland; `desktop/` in this repo.
