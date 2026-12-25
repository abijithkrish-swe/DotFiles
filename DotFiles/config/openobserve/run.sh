#!/bin/sh
# launchd's entry point for OpenObserve and the collector (plists written by
# oo_setup in 64-openobserve.zsh). Plain sh: launchd has no zsh setup or XDG vars.
#   run.sh openobserve <path to openobserve>
#   run.sh collector   <path to otelcol-contrib>
set -eu
CFG="${OO_CFG:-${XDG_CONFIG_HOME:-$HOME/.config}/openobserve}"
STATE="${OO_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/openobserve}"
# Talk to 127.0.0.1 directly, never through a proxy a shell may have set.
export NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY 2>/dev/null || true

case "${1:-}" in
  openobserve)
    set -a; . "$CFG/openobserve.env"; set +a
    # Overrides for tests (tests/openobserve/setup-test.zsh); unset normally.
    [ -n "${OO_HTTP_PORT:-}" ] && ZO_HTTP_PORT=$OO_HTTP_PORT
    [ -n "${OO_GRPC_PORT:-}" ] && ZO_GRPC_PORT=$OO_GRPC_PORT
    ZO_DATA_DIR="${OO_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/openobserve}"
    export ZO_DATA_DIR
    mkdir -p "$ZO_DATA_DIR"
    cd "$ZO_DATA_DIR"
    exec "$2"
    ;;
  collector)
    auth="${OO_AUTH_FILE:-$HOME/.config/secrets/openobserve-ingest}"
    if [ ! -r "$auth" ]; then
      echo "run.sh: no login in $auth; run oo_setup" >&2
      exit 78
    fi
    OO_AUTH=$(cat "$auth"); export OO_AUTH
    # The `device` stamp (collector.yaml). Set OBS_DEVICE in the env to choose a name.
    if [ -z "${OBS_DEVICE:-}" ]; then
      OBS_DEVICE=$(scutil --get LocalHostName 2>/dev/null || hostname -s 2>/dev/null || echo unknown)
    fi
    export OBS_DEVICE
    bin="$2"
    set -- --config "$CFG/collector.yaml"
    [ -f "$STATE/signoz-copy" ] && set -- "$@" --config "$CFG/collector-signoz-copy.yaml"
    exec "$bin" "$@"
    ;;
  *)
    echo "usage: run.sh openobserve|collector <binary>" >&2
    exit 64
    ;;
esac
