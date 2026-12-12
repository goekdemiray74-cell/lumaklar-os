#!/bin/sh
# Brieftasche einmalig ausschalten; danach gilt die Wahl des Benutzers.
if [ ! -e "${XDG_CONFIG_HOME:-$HOME/.config}/lumaklar/brieftasche.done" ]; then
  /usr/bin/lumaklar-brieftasche off >/dev/null 2>&1
fi
