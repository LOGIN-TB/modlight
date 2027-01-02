#!/bin/sh
# Renders the app's pages with sample data and copies the ones the help shows, in both languages.
#
#   tools/help-screenshots.sh <Modlight.app>
#
# The names in spec/help/screenshots stay the same even when a page of the app gets a new name:
# the website copies them by name.
set -eu
app=$1
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
for lang in en de; do
  mkdir -p "$work/$lang"
  "$app/Contents/MacOS/Modlight" -ModlightSnapshots "$work/$lang" -AppleLanguages "($lang)" >/dev/null 2>&1 &
done
wait
for lang in en de; do
  for pair in overview overview-server models costs menubar schedule start start-price setup-key setup-venice setup-hetzner \
              add-venice add-hetzner venice-model=venice-model-details server-transfer \
              connection=agents server-connection=agents-server server-settings=device-server settings-hetzner=settings-hetzner; do
    cp "$work/$lang/${pair#*=}.png" "$root/spec/help/screenshots/$lang/${pair%%=*}.png"
  done
done
echo "Copied from $work"
