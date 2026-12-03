# 77) cargo-ndk (Rust for Android)
# Versions come from the components manifest: cargo-ndk's binaries in
# ~/Components/CargoNdk/<version>/bin (cargo install --root …). cargo finds
# `cargo ndk` on PATH, so activate it next to use_rust.
cargo_ndk_list() { components_list cargo-ndk CargoNdk; }

use_cargo_ndk() {
  if [[ "$1" == "off" ]]; then cargo_ndk_clear; return; fi
  components_activate cargo-ndk CargoNdk _CARGO_NDK_ACTIVE_BIN "$1" || return 1
  echo "Switched to cargo-ndk $CM_V"; cargo-ndk --version 2>/dev/null
}

cargo_ndk_clear() { components_deactivate cargo-ndk CargoNdk _CARGO_NDK_ACTIVE_BIN; echo "cargo-ndk removed"; }
alias cargo_ndk_use='use_cargo_ndk'
alias cargo_ndk_off='cargo_ndk_clear'

load_components_completion "use_cargo_ndk" "cargo-ndk"
