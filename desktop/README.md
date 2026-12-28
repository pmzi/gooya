# Gooya for Windows and Linux

Hold **Right Ctrl**, talk, and the words are typed where the cursor is. Escape cancels. Speech recognition
runs on your computer with [TinyASR](https://github.com/dkaraush/tinyasr). The Mac app is separate, in the
parent folder.

This is a prototype. It is not released.

The tray menu picks the language, downloads language packs and turns filler word removal on or off. The
settings file also holds `talk_key` (`right-ctrl`, `right-alt`, `right-win` or `caps-lock`), `custom_words`
and `auto_languages`. Restart Gooya after changing the talk key.

## Build

```sh
desktop/scripts/setup.sh                       # once
cd desktop && cargo build --release
GOOYA_MODELS=../vendor/models target/release/gooya
```

A packaged build keeps `models/` next to the program. Linux needs `libasound2-dev libssl-dev pkg-config`.

## Test

`tests/windows.ps1` and `tests/linux.sh` hold the talk key, play a recording and read back a real text field.
`tests/Dockerfile` runs the Linux one in a container.

## Not there yet

- No tone rewriting, settings window or live text panel.
- Linux: X11 only, not Wayland. The tray icon needs a desktop that shows StatusNotifierItem icons.
- Windows: typing into apps run as administrator needs Gooya run the same way.
- If no text field has focus, the words are lost. They are not copied to the clipboard.
- Not tried with a physical keyboard or microphone on either system.
