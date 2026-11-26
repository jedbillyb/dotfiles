#!/bin/bash
# Right-click menu for the Bluetooth bar module: pick a paired device to
# connect or disconnect it, or pair a new one. Uses wofi in dmenu mode.
#
# A connect that fails with br-connection-key-missing (or
# br-connection-create-socket on a device that reads Paired: no) means the
# device forgot this laptop's link key, usually because it was paired to a
# phone or reset. Reconnecting never fixes that, so the menu offers a re-pair:
# remove, scan while the device is in pairing mode, pair, trust, connect.
# On the WH-1000XM5, pairing mode is a 7 second hold of the power button.

SIGNAL=14
SCAN_SECS=15

bt() { timeout "${T:-5}" bluetoothctl "$@" 2>&1; }
refresh() { pkill -RTMIN+$SIGNAL waybar 2>/dev/null; }
note() { notify-send -a Bluetooth "Bluetooth" "$1"; }
menu() { wofi --dmenu --insensitive --prompt "$1" --lines 10 --width 420; }

ensure_on() {
    if rfkill list bluetooth 2>/dev/null | grep -q "Soft blocked: yes"; then
        rfkill unblock bluetooth
        sleep 1
    fi
    bt power on >/dev/null
}

repair() {
    local mac="$1" name="$2"
    note "Put $name in pairing mode now\n(XM5: hold power 7s). Scanning ${SCAN_SECS}s."
    bt remove "$mac" >/dev/null
    T=$((SCAN_SECS + 2)) bt --timeout "$SCAN_SECS" scan on >/dev/null
    if ! bt devices | grep -q "$mac"; then
        note "$name not found. Is it in pairing mode?"
        return 1
    fi
    T=20 bt pair "$mac" >/dev/null
    bt trust "$mac" >/dev/null
    connect "$mac" "$name" norepair
}

connect() {
    local mac="$1" name="$2" out
    note "Connecting $name..."
    out="$(T=20 bt connect "$mac")"
    if grep -q "Connection successful" <<<"$out"; then
        note "$name connected"
    elif [ "$3" != norepair ] && grep -qE "key-missing|create-socket" <<<"$out"; then
        if [ "$(printf 'Re-pair %s\nCancel' "$name" | menu "$name forgot this laptop")" = "Re-pair $name" ]; then
            repair "$mac" "$name"
        fi
    else
        note "$name failed: $(grep -o 'org.bluez.Error.*' <<<"$out" | head -1)"
    fi
    refresh
}

pair_new() {
    local list pick mac name
    note "Scanning ${SCAN_SECS}s. Put the device in pairing mode."
    T=$((SCAN_SECS + 2)) bt --timeout "$SCAN_SECS" scan on >/dev/null
    list="$(comm -23 <(bt devices | sort) <(bt devices Paired | sort) \
        | sed -n 's/^Device \([0-9A-F:]*\) \(.*\)/\2  \1/p' \
        | grep -vE '^([0-9A-F]{2}-){5}[0-9A-F]{2}  ')"
    [ -z "$list" ] && { note "No new devices found"; return; }
    pick="$(printf '%s\n' "$list" | menu "Pair")" || return
    mac="${pick##* }"; name="${pick%  *}"
    T=20 bt pair "$mac" >/dev/null
    bt trust "$mac" >/dev/null
    connect "$mac" "$name" norepair
}

ensure_on

connected="$(bt devices Connected | awk '{print $2}')"
cards="$(pactl list cards short 2>/dev/null)"

# A headset whose link key is gone still gets an ACL link, so BlueZ says
# Connected: yes, but no audio profile ever comes up and PipeWire has no
# bluez_card for it. Count an audio device as connected only once its card
# exists, otherwise the menu would offer "disconnect" for a dead link.
really_connected() {
    local mac="$1"
    grep -q "$mac" <<<"$connected" || return 1
    bt info "$mac" | grep -q "Audio Sink" || return 0
    grep -q "bluez_card.${mac//:/_}" <<<"$cards"
}

entries="$(bt devices Paired | while read -r _ mac name; do
    if really_connected "$mac"; then
        echo "● $name  $mac"
    else
        echo "○ $name  $mac"
    fi
done)"

pick="$(printf '%s\n+ Pair new device\n' "$entries" | menu "Bluetooth")" || exit 0

case "$pick" in
    "+ Pair new device") pair_new ;;
    "● "*)
        mac="${pick##* }"; name="${pick#● }"; name="${name%  *}"
        bt disconnect "$mac" >/dev/null && note "$name disconnected"
        refresh ;;
    "○ "*)
        mac="${pick##* }"; name="${pick#○ }"; name="${name%  *}"
        connect "$mac" "$name" ;;
esac
