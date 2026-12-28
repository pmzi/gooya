# Gooya

Tiny native macOS dictation app. Hold Right ⌘ and talk: words appear where your cursor is as you speak. Speech recognition runs on your Mac with [TinyASR](https://github.com/dkaraush/tinyasr). Filler removal and tone rewriting use Apple's on-device model.

## Build

Needs Xcode and Rust, on Apple Silicon.

```sh
./scripts/setup.sh   # once: builds TinyASR, unpacks models
./scripts/build.sh   # builds build/Gooya.app
open build/Gooya.app
```

Click into a text field and talk while holding a key:

- **Right ⌘** (default; fn, Right ⌥ or Right ⌃ on the Shortcuts page) needs Microphone access and System & App Protection Override (macOS 27.3 or later) or Accessibility (earlier). Home shows the steps.
- **⌥⌘Space** needs Microphone access only. Tap it instead to insert everything at once.

## How text gets in

`Dictate with Gooya` is a macOS Service. The app you type in handles the shortcut, asks Gooya for text and inserts the answer itself, so Gooya needs no permission to control other apps and does not touch the clipboard. While the shortcut is held, the key repeats and each repeat asks again, which is how words go in live. An app that was already open when Gooya was first installed may need a restart to see the shortcut.

With a single key, Gooya types the words itself.

## Features

- 92 languages and variants, offline. English, Spanish, Italian and Portuguese are built in; the rest download on demand (30 to 40 MB per pack, checked by SHA-256).
- Auto detects which installed language you speak.
- Live text under the menu bar icon while you talk.
- Filler removal, preset tones and a custom tone, with Apple's on-device model.
- Custom words for names and jargon.
- Microphone picker.

## Test without the UI

```sh
G=build/Gooya.app/Contents/MacOS/Gooya
$G --install fa
$G --transcribe speech.wav auto Kubernetes Terraform
$G --clean "um, can we, uh, meet Friday?" en Official
```

## Limits

- Live words cannot be corrected after they are inserted. Tapping uses the more accurate full pass, and only tapping can rewrite the tone.
- Cleanup works only in the languages Apple's model supports. Persian is not one of them, so it is inserted as spoken.
- TinyASR is GPL-3.0. Settle Gooya's license before distributing it.
