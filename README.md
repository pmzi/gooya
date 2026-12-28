# Gooya

[![Gooya demo: free, fast, on-device and multilingual dictation](docs/demo.gif)](docs/demo.mp4)

Watch the full demo with sound: [English narration](docs/demo.mp4) (40 s) or [Persian narration](docs/demo-fa.mp4) (43 s). Its scenes are animated; the words, their timing and the rewrite come from real Gooya output. The voices are generated with Google Gemini.

Tiny native macOS dictation app. Hold Right ⌘ and talk: words appear where your cursor is as you speak. Speech recognition runs on your Mac with [TinyASR](https://github.com/dkaraush/tinyasr). Filler removal and tone rewriting use Apple's on-device model.

## Build

Needs Xcode and Rust, on Apple Silicon.

```sh
./scripts/setup.sh   # once: builds TinyASR, unpacks models
./scripts/build.sh   # builds build/Gooya.app
./scripts/package.sh # optional: packs it into a DMG
open build/Gooya.app
```

Click into a text field, hold **Right ⌘** (or Right ⌥, Right ⌃, Caps Lock; see the Shortcuts page) or **⌥⌘Space**, and talk. You can record another shortcut on the Shortcuts page. Release to finish; Escape cancels.

Gooya needs Microphone access, and your consent to its input method: click **Set Up…** on Home, then **Allow**. Apps that were open before may need to be reopened once.

## Unsigned build

```sh
SIGN=- OUT=build/release ./scripts/build.sh
OUT=build/release ./scripts/package.sh
```

This DMG is ad-hoc signed and not notarized, so macOS blocks the first launch: open Gooya once, then choose **Open Anyway** under System Settings, Privacy & Security. Without a signing team, the input method recognizes the app by a code hash that the app records in `~/Library/Application Support/Gooya`. Another program running as you could overwrite that record, so a signed build is safer.

## How text gets in

Gooya installs a hidden palette input method in `~/Library/Input Methods`, the same kind Apple's Dictation uses. It stays selected next to your keyboard layout and inserts text into the focused field of any app, without the clipboard and without System & App Protection Override. macOS warns that an input method can access what you type. This one never receives keys; it only checks the cursor position and text length to see whether words arrived. The app and the input method check each other's code signature.

Until the input method is set up, Gooya falls back to a macOS Service, which does not work in every app (Telegram and WhatsApp have none).

A single modifier can't be a hot key, so Gooya remaps the talk key to F18 while it is open, and restores it when it quits. If Gooya crashes, reopen and quit it, or restart the Mac, to restore the key.

To uninstall, quit Gooya and delete `~/Library/Input Methods/GooyaInput.app`.

The input method idea and several findings come from [nimbo](https://github.com/vladkens/nimbo) (MIT).

## Features

- 92 languages and variants, offline. English, Spanish, Italian and Portuguese are built in; the rest download on demand (30 to 40 MB per pack, checked by SHA-256).
- Auto detects which of your languages you speak.
- Keeps no history of what you say.
- Live text under the menu bar icon while you talk.
- Filler removal, preset tones and a custom tone, with Apple's on-device model. Languages it doesn't support, such as Persian, are typed as spoken.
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

- Live words cannot be corrected after they are inserted. When a tone is on, the text is inserted on release instead, from a more accurate full pass.
- Cleanup works only in the languages Apple's model supports. Persian is not one of them, so it is inserted as spoken.
- TinyASR is GPL-3.0. Settle Gooya's license before distributing it.
