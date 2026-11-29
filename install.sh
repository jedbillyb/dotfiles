#!/bin/sh
# install.sh - symlink dotfiles into place and set up scripts.
# Idempotent: re-running is safe. Existing real files are backed up to
# <file>.bak before being replaced with a symlink.
set -eu

# Absolute path to this repo, regardless of where the script is called from.
REPO="$(cd "$(dirname "$0")" && pwd)"

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
BIN="$HOME/.local/bin"

info() { printf '  %s\n' "$1"; }

# link SRC TARGET - symlink REPO/SRC -> TARGET, backing up a real file first.
link() {
	src="$REPO/$1"
	target="$2"
	mkdir -p "$(dirname "$target")"
	# Already the correct symlink? Nothing to do.
	if [ -L "$target" ] && [ "$(readlink "$target")" = "$src" ]; then
		info "ok    $target"
		return
	fi
	# A real file/dir (or wrong link) is in the way - back it up.
	if [ -e "$target" ] || [ -L "$target" ]; then
		backup="$target.bak"
		# Don't clobber an existing backup; fall back to a timestamped name.
		if [ -e "$backup" ] || [ -L "$backup" ]; then
			backup="$target.bak.$(date +%Y%m%d%H%M%S)"
		fi
		mv "$target" "$backup"
		info "backup $target -> $backup"
	fi
	ln -s "$src" "$target"
	info "link  $target"
}

echo "Installing dotfiles from $REPO"

echo "Packages:"
# autotiling powers the spiral/dwindle layout (exec_always in sway/config).
if command -v autotiling >/dev/null 2>&1; then
	info "ok    autotiling"
else
	info "installing autotiling"
	sudo xbps-install -y autotiling
fi
# tpm2-tools seals/unseals the login password for keyring-tpm.
if command -v tpm2_unseal >/dev/null 2>&1; then
	info "ok    tpm2-tools"
else
	info "installing tpm2-tools"
	sudo xbps-install -y tpm2-tools
fi

echo "Configs:"
link sway/config   "$CONFIG/sway/config"
link hypr/hyprland.conf "$CONFIG/hypr/hyprland.conf"
link i3/config     "$CONFIG/i3/config"
link waybar        "$CONFIG/waybar"
link wofi/config    "$CONFIG/wofi/config"
link wofi/style.css "$CONFIG/wofi/style.css"
link gtk/gtk-3.0/settings.ini "$CONFIG/gtk-3.0/settings.ini"
link gtk/gtk-4.0/settings.ini "$CONFIG/gtk-4.0/settings.ini"
link foot/foot.ini "$CONFIG/foot/foot.ini"
link xdg-desktop-portal/sway-portals.conf "$CONFIG/xdg-desktop-portal/sway-portals.conf"
link xdg-desktop-portal/portals.conf      "$CONFIG/xdg-desktop-portal/portals.conf"
link xdg-desktop-portal-wlr/config        "$CONFIG/xdg-desktop-portal-wlr/config"
link airdrop/config "$CONFIG/airdrop/config"
# Bluetooth sink roles off: the iPhone is paired for notifications, not audio.
link wireplumber/wireplumber.conf.d "$CONFIG/wireplumber/wireplumber.conf.d"
# Lua hook that makes Bluetooth headphones the default output on connect.
link wireplumber/scripts "${XDG_DATA_HOME:-$HOME/.local/share}/wireplumber/scripts"

echo "Shell + git (-> \$HOME):"
link emptty/emptty      "$CONFIG/emptty"
# Session picker entries. The Sway entry is the stock packaged
# sway.desktop; only Hyprland needs one of ours, and a user custom-session
# is the one shape that needs no root and no packaged file overwritten.
link emptty/custom-sessions "$CONFIG/emptty-custom-sessions"
# Pre-fill the login prompt with this user, so only the password is typed.
# Edited in place rather than copied, since /etc/emptty/conf is the packaged file.
if [ -f /etc/emptty/conf ]; then
	sudo sed -i "s/^#\?DEFAULT_USER=.*/DEFAULT_USER=$USER/" /etc/emptty/conf
fi

link shell/bashrc       "$HOME/.bashrc"
link shell/zshrc        "$HOME/.zshrc"
link shell/bash_profile "$HOME/.bash_profile"
link shell/profile      "$HOME/.profile"
link shell/inputrc      "$HOME/.inputrc"
link git/gitconfig      "$HOME/.gitconfig"
# gpg refuses a group- or world-readable homedir, and link() would create it 755.
mkdir -p -m 700 "$HOME/.gnupg"
link gnupg/gpg-agent.conf "$HOME/.gnupg/gpg-agent.conf"

echo "Scripts (-> $BIN):"
mkdir -p "$BIN"
# Everything in scripts/ that belongs in $BIN. touchpad-resume-fix.sh,
# sleep-quiet-fans.sh and wifi-recover-root.sh are deliberately absent: they
# are installed elsewhere below, into the elogind hook directory and
# /usr/local/bin respectively.
for s in hyprland-session.sh bitwarden-autostart.sh vpn-toggle.sh vpn-proxy.sh vpn-wstunnel.sh vpn-amnezia.sh vpn-autoconnect.sh caffeine-toggle.sh show-desktop.sh sway-idle.sh sway-lock.sh waybar-run.sh waybar-toggle.sh openclaw-send wifi-compare.sh wifi-recover.sh touch-gestures.sh touch-resize.sh touch-resized.py workspace-step.py wofi-dismiss.py wofi-backdrop.py pinentry-wayland.py touch-shield.py zed-wrapper gh-inbox; do
	chmod +x "$REPO/scripts/$s"
	link "scripts/$s" "$BIN/$s"
done
# Standalone launchers living in bin/ (e.g. the Spotlight-style wofi wrapper).
for b in spotlight; do
	chmod +x "$REPO/bin/$b"
	link "bin/$b" "$BIN/$b"
done
# Waybar status scripts run from the repo via the symlinked config dir;
# just make sure they are executable.
chmod +x "$REPO"/waybar/*.sh

echo "Privileged Wi-Fi recovery helper:"
# Installed as a root-owned COPY, not a symlink: it runs as root from the
# $mod+Shift+r keybinding, and a symlink back into this repo would make
# anything able to write the repo able to run code as root. The copy is
# unconditional so it tracks changes to the script. The matching sudoers rule
# is a manual step (see README), like the wg-quick one.
WIFI_ROOT="/usr/local/bin/wifi-recover-root"
sudo install -o root -g root -m 755 "$REPO/scripts/wifi-recover-root.sh" "$WIFI_ROOT"
info "copy  $WIFI_ROOT"

echo "VPN auto-connect (dispatcher + resume hook):"
# Same reasoning as the Wi-Fi helper: a root-owned COPY, because both hooks run
# as root and a symlink into this repo would turn repo write access into root
# execution. NetworkManager enforces this itself - it refuses to run a
# dispatcher script that is not root-owned - so the copy is the only shape that
# works anyway. The hooks are symlinks to the copy, not further copies, so
# there is one file to keep in step.
VPN_AUTO="/usr/local/bin/vpn-autoconnect"
chmod +x "$REPO/scripts/vpn-autoconnect.sh"
sudo install -o root -g root -m 755 "$REPO/scripts/vpn-autoconnect.sh" "$VPN_AUTO"
info "copy  $VPN_AUTO"

# NetworkManager: covers boot and every reconnect, including the one that
# follows a resume.
NM_HOOK="/etc/NetworkManager/dispatcher.d/50-vpn-autoconnect"
sudo mkdir -p "$(dirname "$NM_HOOK")"
sudo ln -sfn "$VPN_AUTO" "$NM_HOOK"
info "link  $NM_HOOK"

# elogind: the belt to that braces. Waking on a network the laptop never left
# does not always produce a NetworkManager activation, and the tunnel's own
# handshake can be stale by then.
VPN_SLEEP_HOOK="/usr/libexec/elogind/system-sleep/vpn-autoconnect"
sudo mkdir -p "$(dirname "$VPN_SLEEP_HOOK")"
sudo ln -sfn "$VPN_AUTO" "$VPN_SLEEP_HOOK"
info "link  $VPN_SLEEP_HOOK"

echo "Apple SuperDrive wake (udev):"
# Copied for the same reason as the touchscreen rule below.
SUPERDRIVE_RULE="/etc/udev/rules.d/91-superdrive.rules"
sudo install -o root -g root -m 644 "$REPO/udev/91-superdrive.rules" "$SUPERDRIVE_RULE"
info "copy  $SUPERDRIVE_RULE"

echo "Touchscreen gestures (udev + input group):"
# Copy, not symlink: udev reads its rules very early and before /mnt is
# necessarily mounted, so a rule that lives in this repo would be missing on
# some boots.
TOUCH_RULE="/etc/udev/rules.d/99-touchscreen-lisgd.rules"
sudo install -o root -g root -m 644 "$REPO/udev/99-touchscreen-lisgd.rules" "$TOUCH_RULE"
info "copy  $TOUCH_RULE"
sudo udevadm control --reload-rules
# Scoped to the touchscreen deliberately. Re-triggering every input device also
# hits the I2C-HID touchpad, which has a history of wedging on re-enumeration
# (see "Touchpad wedges after resume").
sudo udevadm trigger --subsystem-match=input --action=change \
	--property-match=ID_INPUT_TOUCHSCREEN=1
# lisgd itself is built by hand from a checkout, not by this script, and it needs
# four local patches (see "Keeping the patches applied" in the README). Losing
# them is silent -- gestures keep half-working and start eating one another --
# so at least say so here. Each patch adds a string the stock binary lacks;
# cardinals-before-diagonals only reorders code and cannot be detected this way.
LISGD_BIN="$BIN/lisgd"
if [ ! -x "$LISGD_BIN" ]; then
	info "warn  no lisgd at $LISGD_BIN; touch gestures will not start"
else
	for probe in LISGD_CUR_X "Pressed gesture declined" "/px=%.0f"; do
		if ! grep -qa "$probe" "$LISGD_BIN"; then
			info "warn  $LISGD_BIN looks unpatched (no '$probe') -- see README"
		fi
	done
fi

if id -nG "$USER" | tr ' ' '\n' | grep -qx input; then
	info "ok    $USER already in the input group"
else
	sudo usermod -aG input "$USER"
	info "group $USER added to input (takes effect at next login; the script
       bridges the gap with sg until then)"
fi

echo "Resume hooks (elogind system-sleep):"
SLEEP_HOOK="/usr/libexec/elogind/system-sleep/touchpad-resume-fix.sh"
chmod +x "$REPO/scripts/touchpad-resume-fix.sh"
if [ -L "$SLEEP_HOOK" ] && [ "$(readlink "$SLEEP_HOOK")" = "$REPO/scripts/touchpad-resume-fix.sh" ]; then
	info "ok    $SLEEP_HOOK"
else
	sudo mkdir -p "$(dirname "$SLEEP_HOOK")"
	sudo ln -sf "$REPO/scripts/touchpad-resume-fix.sh" "$SLEEP_HOOK"
	info "link  $SLEEP_HOOK"
fi
FAN_HOOK="/usr/libexec/elogind/system-sleep/sleep-quiet-fans.sh"
chmod +x "$REPO/scripts/sleep-quiet-fans.sh"
if [ -L "$FAN_HOOK" ] && [ "$(readlink "$FAN_HOOK")" = "$REPO/scripts/sleep-quiet-fans.sh" ]; then
	info "ok    $FAN_HOOK"
else
	sudo ln -sf "$REPO/scripts/sleep-quiet-fans.sh" "$FAN_HOOK"
	info "link  $FAN_HOOK"
fi

echo "WireGuard:"
WG_CONF="/etc/wireguard/wg0.conf"
# Test as root, not as $USER: /etc/wireguard is 0700 root:root, so an
# unprivileged [ -e ] cannot traverse it and reports "missing" even when the
# file is there. That silently sent every run down the copy path below and
# overwrote a working config with the placeholder template.
if sudo test -e "$WG_CONF"; then
	info "skip  $WG_CONF already exists (left untouched)"
else
	info "copying template -> $WG_CONF (fill in PrivateKey + IP)"
	sudo cp "$REPO/wireguard/wg0.conf.template" "$WG_CONF"
	sudo chmod 600 "$WG_CONF"
fi

echo "iPhone notifications (ANCS):"
# dunst is the notification server sway/config execs; without it ANCS
# notifications arrive on the bus and go nowhere.
if command -v dunst >/dev/null 2>&1; then
	info "ok    dunst"
else
	info "installing dunst"
	sudo xbps-install -y dunst
fi
# Copy, not symlink: runit reads /etc/sv at boot, long before /mnt/shared is
# mounted. The run scripts themselves wait for /mnt before exec'ing.
for svc in ancs4linux-observer ancs4linux-advertising ancs4linux-reconnect ancs4linux-watchdog; do
	sudo mkdir -p "/etc/sv/$svc"
	sudo install -o root -g root -m 755 "$REPO/ancs4linux/sv/$svc/run" "/etc/sv/$svc/run"
	sudo mkdir -p "/etc/sv/$svc/log" "/var/log/$svc"
	sudo install -o root -g root -m 755 "$REPO/ancs4linux/sv/$svc/log/run" "/etc/sv/$svc/log/run"
	sudo ln -sfn "/etc/sv/$svc" "/var/service/$svc"
	info "copy  /etc/sv/$svc"
done
# The daemons own system-bus names restricted to root and this group; the
# desktop-integration half runs as you and needs to talk to them.
sudo groupadd -f ancs4linux
sudo usermod -a -G ancs4linux "$USER"
for cfg in observer advertising; do
	sudo install -o root -g root -m 644 \
		"/mnt/shared/projects/ancs4linux/autorun/ancs4linux-$cfg.xml" \
		"/etc/dbus-1/system.d/ancs4linux-$cfg.conf"
done
info "copy  /etc/dbus-1/system.d/ancs4linux-*.conf"

# What the iPhone shows in its Bluetooth list. BlueZ otherwise falls back to
# the hostname ("void-btw"), which is meaningless on the phone. The BLE
# advertising name is set separately, in the advertising run script.
sudo bluetoothctl system-alias "Jeds Linux Laptop" >/dev/null 2>&1 || true
info "alias Jeds Linux Laptop"
# Stay discoverable and pairable indefinitely so any device can be paired at
# any time, and so the phone can be forgotten and re-paired to test. Both
# timeouts are non-zero by default, which drops the machine off other devices'
# lists minutes after boot. Safe because bt-pair-agent.py gates every pairing
# behind a passkey typed here. The advertising service sets these at runtime
# too; this makes them stick even if that service is not running.
sudo sed -i \
	-e 's/^#\?DiscoverableTimeout = .*/DiscoverableTimeout = 0/' \
	-e 's/^#\?PairableTimeout = .*/PairableTimeout = 0/' \
	-e 's/^#\?AlwaysPairable = .*/AlwaysPairable = true/' \
	/etc/bluetooth/main.conf
info "edit  /etc/bluetooth/main.conf (always discoverable + pairable)"
# Spare 2.4 GHz WiFi from the mt7921's shared radio (README "2.4 GHz,
# Bluetooth and the mt7921 combo chip"). Slow LE connections by default
# (300-480 ms, latency 3, 6 s), and cut the always-on background scan that
# auto-connects the keyboard/phone from 50% duty (30 ms every 60 ms) to 3.5%
# (22.5 ms every 640 ms).
sudo sed -i \
	-e 's/^#\?MinConnectionInterval=.*/MinConnectionInterval=240/' \
	-e 's/^#\?MaxConnectionInterval=.*/MaxConnectionInterval=384/' \
	-e 's/^#\?ConnectionLatency=.*/ConnectionLatency=3/' \
	-e 's/^#\?ConnectionSupervisionTimeout=.*/ConnectionSupervisionTimeout=600/' \
	-e 's/^#\?ScanIntervalAutoConnect=.*/ScanIntervalAutoConnect=1024/' \
	-e 's/^#\?ScanWindowAutoConnect=.*/ScanWindowAutoConnect=36/' \
	/etc/bluetooth/main.conf
info "edit  /etc/bluetooth/main.conf (LE params that spare 2.4 GHz WiFi)"
# Copy, not symlink: ancs4linux-watchdog runs it from /etc/sv at boot.
sudo install -o root -g root -m 755 "$REPO/ancs4linux/le-conn-param-req" /usr/local/sbin/le-conn-param-req
info "copy  /usr/local/sbin/le-conn-param-req"
link dunst/dunstrc "$CONFIG/dunst/dunstrc"
link scripts/ancs-pair.sh "$BIN/ancs-pair.sh"

# Bitwarden fingerprint unlock: the polkit action the desktop app asks for, and
# a PAM stack for polkit that includes system-auth (and so pam_fprintd).
# Copies, not symlinks: polkitd and PAM read these as root.
sudo install -o root -g root -m 644 "$REPO/bitwarden/com.bitwarden.Bitwarden.policy" /usr/share/polkit-1/actions/com.bitwarden.Bitwarden.policy
sudo install -o root -g root -m 644 "$REPO/bitwarden/pam-polkit-1" /etc/pam.d/polkit-1
# Firefox native messaging manifest, system-wide. The desktop app only writes
# its own into ~/.mozilla, which does not exist with Firefox's XDG profile dir.
sudo install -D -o root -g root -m 644 "$REPO/bitwarden/com.8bit.bitwarden.json" /usr/lib/mozilla/native-messaging-hosts/com.8bit.bitwarden.json
info "copy  bitwarden polkit policy, /etc/pam.d/polkit-1, firefox NMH manifest"

# Firefox live userChrome: autoconfig runs firefox.cfg at startup, which loads
# <profile>/chrome/userChrome-live.css and reloads it on save or on mod+Shift+r.
# Not owned by the firefox package, so xbps updates leave them in place.
sudo install -o root -g root -m 644 "$REPO/firefox/autoconfig/autoconfig.js" /usr/lib/firefox/defaults/pref/autoconfig.js
sudo install -o root -g root -m 644 "$REPO/firefox/autoconfig/firefox.cfg" /usr/lib/firefox/firefox.cfg
info "copy  firefox autoconfig (live userChrome reload)"

# Keyring unlock after a fingerprint login: the login password is sealed in
# the TPM at each password login (pam_exec in emptty's PAM file) and unsealed
# at session start. Unsealing needs the _tss group (/dev/tpmrm0).
sudo usermod -a -G _tss "$USER"
sudo install -o root -g root -m 755 "$REPO/keyring-tpm/keyring-tpm-seal" /usr/local/sbin/keyring-tpm-seal
sudo install -o root -g root -m 644 "$REPO/keyring-tpm/pam-emptty" /etc/pam.d/emptty
link keyring-tpm/keyring-tpm-unlock "$BIN/keyring-tpm-unlock"
info "copy  keyring-tpm-seal, /etc/pam.d/emptty (TPM keyring unlock)"

# emptty-fp: the emptty fork that takes a finger or the password at the same
# time and starts Sway unless a key is pressed within 1s. Built from its own
# repo; without that repo the stock emptty stays in place.
FP_SRC=/mnt/shared/projects/emptty-fp
if [ -d "$FP_SRC" ] && command -v go >/dev/null; then
	(cd "$FP_SRC" && go build -o dist/emptty -buildvcs=false \
		-ldflags "-X github.com/tvrzna/emptty/src.buildVersion=v0.16.1-fp" .)
	sudo install -o root -g root -m 755 "$FP_SRC/dist/emptty" /usr/local/bin/emptty-fp
	sudo install -o root -g root -m 644 "$FP_SRC/fp/pam/emptty-password" /etc/pam.d/emptty-password
	sudo install -o root -g root -m 644 "$FP_SRC/fp/pam/emptty-fingerprint" /etc/pam.d/emptty-fingerprint
	sudo install -o root -g root -m 755 "$REPO/emptty-fp/run" /etc/sv/emptty/run
	sudo install -o root -g root -m 644 "$REPO/emptty-fp/xbps-noextract.conf" /etc/xbps.d/emptty-fp.conf
	for kv in FINGERPRINT=true DEFAULT_SESSION=Sway DEFAULT_SESSION_ENV=wayland DEFAULT_SESSION_WAIT=0; do
		k=${kv%%=*}
		if grep -q "^#\?$k=" /etc/emptty/conf; then
			sudo sed -i "s/^#\?$k=.*/$kv/" /etc/emptty/conf
		else
			echo "$kv" | sudo tee -a /etc/emptty/conf >/dev/null
		fi
	done
	info "copy  emptty-fp, its PAM services, runit run file, emptty conf keys"
fi

# Fast boot: GRUB's menu stays hidden for 1s (Esc shows it) instead of a 5s
# menu, and Windows is reached with reboot-windows (grub-reboot, which needs
# GRUB_DEFAULT=saved). Lenovo's F12 boot menu also reaches Windows directly.
if [ -f /etc/default/grub ]; then
	for kv in GRUB_DEFAULT=saved GRUB_TIMEOUT=1 GRUB_TIMEOUT_STYLE=hidden; do
		k=${kv%%=*}
		if grep -q "^#\?$k=" /etc/default/grub; then
			sudo sed -i "s/^#\?$k=.*/$kv/" /etc/default/grub
		else
			echo "$kv" | sudo tee -a /etc/default/grub >/dev/null
		fi
	done
	sudo grub-editenv /boot/grub/grubenv set saved_entry=0
	# keystatus --shift never fired on this firmware, so the old script goes
	sudo rm -f /etc/grub.d/02_hold_shift_windows
	sudo update-grub >/dev/null 2>&1
	info "edit  /etc/default/grub (hidden 1s menu, GRUB_DEFAULT=saved)"
fi
link boot/reboot-windows "$BIN/reboot-windows"

# GPG passphrase by fingerprint: root helpers that seal/unseal it in the TPM,
# and the polkit action (fingerprint only, via /etc/pam.d/polkit-1) that
# guards the unseal. gpg-fp-setup does the one-time sealing.
sudo install -D -o root -g root -m 755 "$REPO/gpg-fingerprint/gpg-fp-store" /usr/local/libexec/gpg-fp-store
sudo install -o root -g root -m 755 "$REPO/gpg-fingerprint/gpg-fp-unseal" /usr/local/libexec/gpg-fp-unseal
sudo install -o root -g root -m 644 "$REPO/gpg-fingerprint/com.jedbillyb.gpg-fp.policy" /usr/share/polkit-1/actions/com.jedbillyb.gpg-fp.policy
link gpg-fingerprint/gpg-fp-setup "$BIN/gpg-fp-setup"
info "copy  gpg-fp-store, gpg-fp-unseal, gpg-fp polkit action"

# Finger OR password at the same time for su, sudo and TTY login. Only when
# pam_fprintd_grosshack.so is installed: these files name it, and without the
# module sudo would fail closed.
if [ -f /usr/lib/security/pam_fprintd_grosshack.so ]; then
  for f in su sudo login; do
    sudo install -o root -g root -m 644 "$REPO/fingerprint/pam-$f" "/etc/pam.d/$f"
  done
  info "copy  /etc/pam.d/{su,sudo,login} (fingerprint or password)"
fi

cat <<EOF

Done. Manual steps not handled here (see README):
  - WireGuard: edit $WG_CONF with your PrivateKey and IP
  - VPN passwordless sudo rule (/etc/sudoers.d/zz-wg-toggle)
  - Wi-Fi recovery passwordless sudo rule (/etc/sudoers.d/zz-wifi-recover)
  - swaylock-fprintd build + PAM setup for the lock screen
  - ANCS: clone pzmarzly/ancs4linux to /mnt/shared/projects and build its
    venv, then pair the iPhone fresh (see README)
  - Bitwarden desktop app extracted to /opt/bitwarden (see README)
Make sure "$BIN" is on your PATH.
EOF
