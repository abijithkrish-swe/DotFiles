#!/bin/zsh -f
# use_android_ndk against a fake SDK (never the real ~/Library/Android/sdk).
# Same rules as toolshelf's androidEnv: exact or segment prefix, none = newest
# in numeric order, ambiguous and missing versions fail.
# Run: zsh -f tests/components/android-ndk-test.zsh
T=$(mktemp -d); export ANDROID_SDK_DIR=$T/sdk
for v in 27.0.12077973 28.2.13676358 28.10.1; do mkdir -p $ANDROID_SDK_DIR/ndk/$v; done
mkdir -p $ANDROID_SDK_DIR/ndk/.tmp
source ${0:A:h}/../../DotFiles/zsh.d/77-android-ndk.zsh

ok=0 bad=0
check() { if [[ "$2" == "$3" ]]; then ((ok++)); echo "ok  $1"; else ((bad++)); echo "XX  $1: got [$2] want [$3]"; fi; }
use_android_ndk >/dev/null;        check "no version = newest (numeric)" "${ANDROID_NDK_HOME:t}" 28.10.1
use_android_ndk 27 >/dev/null;     check "prefix 27"                     "${ANDROID_NDK_HOME:t}" 27.0.12077973
use_android_ndk 28.2 >/dev/null;   check "prefix 28.2"                   "${ANDROID_NDK_HOME:t}" 28.2.13676358
check "ANDROID_HOME is the SDK" "$ANDROID_HOME" "$ANDROID_SDK_DIR"
out=$(use_android_ndk 28); rc=$?;   check "28 is ambiguous (rc)" $rc 1
[[ $out == *ambiguous* ]];          check "28 is ambiguous (message)" $? 0
out=$(use_android_ndk 28.1); rc=$?; check "28.1 is not a prefix of 28.10.1" $rc 1
[[ $out == *"not installed"* ]];    check "missing lists installed" $? 0
check "list: newest first" "$(android_ndk_list | head -1 | tr -d ' ')" 28.10.1
android_ndk_clear >/dev/null;       check "clear" "${ANDROID_NDK_HOME:-unset}" unset
rm -rf $T
echo "\n$ok passed, $bad failed"
(( bad == 0 ))
