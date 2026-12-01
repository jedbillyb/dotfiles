#!/bin/sh
# dunst runs this for Packet's "Incoming Transfer" notification (rule
# [quickshare_popup] in dunst/dunstrc). Raising the app presents its window,
# which already shows the Accept/Decline dialog, so an incoming Quick Share
# pops up on screen the way AirDrop does instead of hiding in dunst.
flatpak run io.github.nozwock.Packet >/dev/null 2>&1 &
