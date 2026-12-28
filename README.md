# Goya

Tiny native macOS dictation app. Hold fn, talk, release: the text lands where your cursor is. Speech recognition runs on your Mac with [TinyASR](https://github.com/dkaraush/tinyasr). Filler removal and tone rewriting use Apple's on-device model.

## Build

Needs Xcode and Rust, on Apple Silicon.

```sh
./scripts/setup.sh   # once: builds TinyASR, unpacks models
./scripts/build.sh   # builds build/Goya.app
open build/Goya.app
```

Goya asks for Microphone and Accessibility access. In System Settings › Keyboard, set "Press 🌐 key to" to "Do Nothing".

## Test without the UI

```sh
G=build/Goya.app/Contents/MacOS/Goya
$G --transcribe speech.wav en
$G --clean "um, can we, uh, meet Friday?" en Official
```

## Limits

- Languages: English, Spanish, Italian, Portuguese, Persian. TinyASR has more packs.
- Apple's model does not support Persian, so Persian is inserted as spoken.
- TinyASR is GPL-3.0. Settle Goya's license before distributing it.
