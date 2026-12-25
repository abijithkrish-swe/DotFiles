#!/bin/sh
# Starts OpenObserve with the settings in openobserve.env (next to this file).
# launchd runs it at login (com.openobserve.server.plist); you can also run it
# in a terminal. Data: ~/.local/share/openobserve (ZO_DATA_DIR to change).
DIR=$(cd "$(dirname "$0")" && pwd)
set -a
. "$DIR/openobserve.env"
set +a
ZO_DATA_DIR=${ZO_DATA_DIR:-$HOME/.local/share/openobserve}
export ZO_DATA_DIR
mkdir -p "$ZO_DATA_DIR"
cd "$ZO_DATA_DIR" || exit 1
exec "$DIR/bin/openobserve"
