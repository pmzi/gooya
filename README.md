# Gooya

Tiny native macOS dictation app. Hold fn, talk, release: the text lands where your cursor is. Speech recognition runs on your Mac with [TinyASR](https://github.com/dkaraush/tinyasr). Filler removal and tone rewriting use Apple's on-device model.

## Build

Needs Xcode and Rust, on Apple Silicon.

```sh
./scripts/setup.sh   # once: builds TinyASR, unpacks models
./scripts/build.sh   # builds build/Gooya.app
open build/Gooya.app
```

Gooya needs Microphone access and permission to control other apps, and does not record until both are on. From macOS 27.3 the second one is System Settings › Privacy & Security › System & App Protection Override: click +, choose Gooya, then Override System Protections. On older versions it is Accessibility. In System Settings › Keyboard, set "Press 🌐 key to" to "Do Nothing".

## Features

- 92 languages and variants, offline. English, Spanish, Italian and Portuguese are built in; the rest download on demand (30 to 40 MB per pack, checked by SHA-256).
- Auto detects which installed language you speak.
- Live text under the menu bar icon while you talk.
- Filler removal, preset tones and a custom tone, with Apple's on-device model.
- Custom words for names and jargon.
- Talk key: fn, Right ⌥, Right ⌘ or Right ⌃. Hold, or tap to start and stop. Escape cancels.

## Test without the UI

```sh
G=build/Gooya.app/Contents/MacOS/Gooya
$G --install fa
$G --transcribe speech.wav auto Kubernetes Terraform
$G --clean "um, can we, uh, meet Friday?" en Official
```

## Limits

- Cleanup works only in the languages Apple's model supports. Persian is not one of them, so it is inserted as spoken.
- TinyASR is GPL-3.0. Settle Gooya's license before distributing it.
