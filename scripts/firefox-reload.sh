#!/bin/sh
# firefox-reload.sh - restart Firefox so userChrome.css / userContent.css /
# user.js changes load, and bring every open tab back.
# Quits cleanly (SIGTERM = normal quit), waits for exit, tells session restore
# to resume once, then starts Firefox again. Bound to mod+Shift+F5 in sway.
PROFILE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/mozilla/firefox"
PROFILE=$(find "$PROFILE_DIR" -maxdepth 1 -name '*.default-default*' | head -n1)

if pgrep -x firefox >/dev/null; then
	pkill -TERM -x firefox
	i=0
	while pgrep -x firefox >/dev/null; do
		i=$((i + 1))
		if [ "$i" -ge 100 ]; then
			notify-send "Firefox reload" "Firefox did not quit within 10s, not restarting"
			exit 1
		fi
		sleep 0.1
	done
fi

# Firefox rewrites prefs.js on quit, so append only after it has exited.
[ -n "$PROFILE" ] && echo 'user_pref("browser.sessionstore.resume_session_once", true);' >> "$PROFILE/prefs.js"

setsid -f firefox >/dev/null 2>&1
