# --- rust help module --------------------------------------------------------
_devhelp_rust() {
cat <<'EOF2'
Rust — Quick Reference
======================

Your portable layout
--------------------
~/Components/Rust/<ver>/        # standalone installer output (no rustup)
  ├─ bin/     # rustc, cargo, rustfmt, clippy-driver, rust-analyzer, rustdoc
  └─ lib/     # rustlib (std for aarch64-apple-darwin)

Helper commands
---------------
rust_list            # approved Rust versions (from the components manifest)
use_rust [ver]|off   # put that toolchain on PATH (no ver = manifest default)
rust_clear           # remove it from PATH

Aliases
-------
rust_versions -> rust_list
rust_use      -> use_rust
rust_off      -> rust_clear

Install a new toolchain (not rustup — it self-updates)
-------------------------------------------------------
1. download rust-<ver>-aarch64-apple-darwin.tar.xz and unpack it anywhere
2. ./install.sh --prefix=$HOME/Components/Rust/<ver> --disable-ldconfig
3. add "rust <ver>" to the components manifest; components_check
   (delete the unpacked installer afterwards)

Everyday
--------
cargo new app && cd app      # new project
cargo build / run / test     # build, run, test
cargo fmt / cargo clippy     # format / lint
rustc --version              # confirm toolchain

Notes
-----
• PATH only. CARGO_HOME is ~/.local/share/cargo (registry cache, cargo-installed
  bins on PATH via $CARGO_HOME/bin).
• Targets other than aarch64-apple-darwin need their rust-std installed too.
• Agents' cargo install bins aren't on their PATH (the sandbox has its own
  CARGO_HOME): a cargo tool agents need is a component, like cargo-ndk.

iOS
---
Installed for 1.99.1: aarch64-apple-ios (iPhone/iPad), aarch64-apple-ios-sim
  (Simulator on Apple silicon; x86_64-apple-ios is Intel-only, not installed).
cargo build --release --target aarch64-apple-ios       # links with Xcode (xcrun)
Install another: same rust-std steps as Android below, with the iOS target name.

Android (cargo-ndk)
-------------------
use_cargo_ndk [ver] / cargo_ndk_list / cargo_ndk_clear   (aliases cargo_ndk_use, cargo_ndk_off)
cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 build --release   # needs the rust-std below + the NDK
Install cargo-ndk: cargo install cargo-ndk --version <ver> --locked --root ~/Components/CargoNdk/<ver>
  then add "cargo-ndk <ver>" to the manifest.
Android rust-std, one per ABI, into the same Rust version. Installed for 1.99.1:
  arm64-v8a = aarch64-linux-android, armeabi-v7a = armv7-linux-androideabi,
  x86_64 = x86_64-linux-android   (x86 = i686-linux-android, not installed)
  curl -fLO https://static.rust-lang.org/dist/rust-std-<rustver>-<target>.tar.xz
  curl -fsSL https://static.rust-lang.org/dist/rust-std-<rustver>-<target>.tar.xz.sha256
  shasum -a 256 rust-std-*.tar.xz     # must match; then unpack and:
  ./install.sh --prefix=$HOME/Components/Rust/<rustver> --disable-ldconfig
NDK/SDK: Android Studio's ~/Library/Android/sdk (add NDKs in its SDK Manager).
  use_android_ndk [ver] / android_ndk_list / android_ndk_clear   (aliases android_ndk_use, android_ndk_off)
    sets ANDROID_HOME, ANDROID_SDK_ROOT, ANDROID_NDK_HOME; ver = exact or prefix
    (28.2 → 28.2.13676358), none = newest. $ANDROID_SDK_DIR overrides the SDK path.
  toolshelf runs may read the SDK and get the same vars: the project's
    ANDROID_NDK= in .toolsrc, else the newest NDK.
adb / fastboot: on PATH from the SDK's platform-tools (at login and after
  use_android_ndk / toolup); toolshelf runs have them too. For agents to reach a
  phone, start the server yourself first: adb start-server
.toolsrc for an Android Rust project:
  RUST=1.99
  CARGO_NDK=4.1
  ANDROID_NDK=28.2
Agents: run with tools {"rust": "", "cargo-ndk": ""}.
EOF2
}

_devhelp_register "rust" _devhelp_rust
