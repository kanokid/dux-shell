#!/bin/sh
set -eu

src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
dest="${XDG_CONFIG_HOME:-$HOME/.config}/dms/plugins/kwinSupport"

mkdir -p "$(dirname "$dest")"
rm -rf "$dest"
cp -R "$src" "$dest"
find "$dest" -type d -name '__pycache__' -prune -exec rm -rf {} +
find "$dest" -type f -name '*.pyc' -delete

printf 'Installed KWin Support to %s\n' "$dest"
printf 'Restart DMS if it is running, then enable "KWin Support" in Settings -> Plugins.\n'
