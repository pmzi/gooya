#!/bin/bash
# Holds the talk key while a recording plays into a virtual microphone, and checks what was typed.
# Needs: xvfb openbox xdotool pulseaudio python3-tk, a built gooya and vendor/models.
set -euo pipefail
cd "$(dirname "$0")/.."
export DISPLAY=:99 LANG=C.UTF-8 LC_ALL=C.UTF-8 HOME=$(mktemp -d)
export XDG_CONFIG_HOME=$HOME/config XDG_DATA_HOME=$HOME/data XDG_RUNTIME_DIR=$HOME/run
mkdir -p -m 700 "$XDG_RUNTIME_DIR"
export GOOYA_MODELS=$PWD/../vendor/models
gooya=$PWD/target/release/gooya

Xvfb $DISPLAY -screen 0 1024x768x24 >/dev/null 2>&1 &
sleep 2
openbox >/dev/null 2>&1 &
pulseaudio -D --exit-idle-time=-1 --system=false 2>/dev/null
pactl load-module module-null-sink sink_name=speaker >/dev/null
pactl set-default-source speaker.monitor
printf 'pcm.!default { type pulse }\nctl.!default { type pulse }\n' > "$HOME/.asoundrc"

keys() { xmodmap -pke | grep '^keycode 105 '; xmodmap -pm | grep '^control'; }
before=$(keys)
failed=0

# dictate <language> <recording> <expected text>
dictate() {
    mkdir -p "$XDG_CONFIG_HOME/Gooya"
    echo "{\"language\": \"$1\"}" > "$XDG_CONFIG_HOME/Gooya/settings.json"
    python3 tests/field.py "$HOME/typed.txt" & local field=$!
    sleep 2
    "$gooya" 2>"$HOME/gooya.log" & local app=$!
    sleep 2
    xdotool search --sync --name '^tk$' windowactivate --sync
    sleep 1
    xdotool keydown 105
    sleep 1
    paplay --device=speaker "$2"
    sleep 1
    local during=$(cat "$HOME/typed.txt")
    xdotool keyup 105
    sleep 5
    local typed=$(cat "$HOME/typed.txt")
    echo "[$1] typed while held: $during"
    echo "[$1] typed in total:   $typed"
    # Nothing more may arrive once the last words are in.
    sleep 2
    [ "$typed" = "$(cat "$HOME/typed.txt")" ] || { echo "FAIL: text kept arriving"; failed=1; }
    # Punctuation and capitals differ between the live and the final pass.
    local plain=$(echo "$typed" | python3 -c 'import sys; print(" ".join("".join(c for c in sys.stdin.read().lower() if c.isalnum() or c in " \u200c").split()))')
    # The model writes numbers as words or digits.
    [[ "$plain" =~ ^$3$ ]] || { echo "FAIL: expected '$3', got '$plain'"; failed=1; }
    [ -s "$HOME/gooya.log" ] && sed 's/^/  log: /' "$HOME/gooya.log"
    kill -TERM $app; wait $app || true
    kill $field; wait $field 2>/dev/null || true
    [ "$(keys)" = "$before" ] || { echo "FAIL: the talk key was not restored"; keys; failed=1; }
}

"$gooya" --transcribe tests/en.wav en
dictate en tests/en.wav "the meeting is tomorrow at 10 please bring the quarterly report and do not forget your laptop"
"$gooya" --install fa
"$gooya" --transcribe tests/fa.wav fa
dictate fa tests/fa.wav "سلام فردا ساعت (ده|۱۰) می‌بینمت"
[ $failed = 0 ] && echo PASS
exit $failed
