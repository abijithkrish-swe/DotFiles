# 77) Android NDK (from Android Studio's SDK, not a component)
# Android Studio installs NDKs in ~/Library/Android/sdk/ndk/<version>
# (Linux: ~/Android/Sdk; $ANDROID_SDK_DIR overrides). use_android_ndk sets ANDROID_HOME,
# ANDROID_SDK_ROOT and ANDROID_NDK_HOME; cargo-ndk and Gradle read them.
# Version: exact or a unique prefix on a segment boundary (28.2 -> 28.2.13676358),
# none = newest, like the components. toolshelf runs follow the same rule
# (.toolsrc ANDROID_NDK=, else the newest).

if [[ $OSTYPE == darwin* ]]; then
  _android_sdk() { print -r -- "${ANDROID_SDK_DIR:-$HOME/Library/Android/sdk}"; }
else
  _android_sdk() { print -r -- "${ANDROID_SDK_DIR:-$HOME/Android/Sdk}"; }
fi

# adb and fastboot live in the SDK's platform-tools (Android Studio keeps them
# up to date). Appended at login, and again by use_android_ndk, because toolup
# resets PATH first. toolshelf runs get it too when the SDK exists.
_android_platform_tools() {
  local pt="$(_android_sdk)/platform-tools"
  [[ -x "$pt/adb" ]] && path+=("$pt")
  return 0
}
_android_platform_tools

android_ndk_list() {
  emulate -L zsh
  local sdk="$(_android_sdk)" v
  local -a vers; vers=( ${(On)${(f)"$(command ls "$sdk/ndk" 2>/dev/null | grep -E '^[0-9]+(\.[0-9]+)*$')"}} )
  (( $#vers )) || { echo "No NDKs in $sdk/ndk (install them in Android Studio's SDK Manager)"; return 1; }
  for v in $vers; do
    [[ "$ANDROID_NDK_HOME" == "$sdk/ndk/$v" ]] && echo "  $v  (active)" || echo "  $v"
  done
}

use_android_ndk() {
  emulate -L zsh
  [[ "$1" == "off" ]] && { android_ndk_clear; return; }
  local sdk="$(_android_sdk)" want="$1"
  local -a vers hits; vers=( ${(On)${(f)"$(command ls "$sdk/ndk" 2>/dev/null | grep -E '^[0-9]+(\.[0-9]+)*$')"}} )
  (( $#vers )) || { echo "No NDKs in $sdk/ndk (install them in Android Studio's SDK Manager)"; return 1; }
  if [[ -z "$want" ]]; then hits=( $vers[1] )
  elif (( ${vers[(Ie)$want]} )); then hits=( $want )
  else hits=( ${(M)vers:#${want}.*} ); fi
  if (( $#hits == 0 )); then
    echo "Android NDK $want is not installed; installed: ${(j:, :)vers}"; return 1
  elif (( $#hits > 1 )); then
    echo "Android NDK $want is ambiguous (${(j:, :)hits}); give more of the version"; return 1
  fi
  export ANDROID_HOME="$sdk" ANDROID_SDK_ROOT="$sdk" ANDROID_NDK_HOME="$sdk/ndk/$hits[1]"
  _android_platform_tools
  echo "Android NDK $hits[1]"
  return 0
}

android_ndk_clear() {
  path=( ${path:#$(_android_sdk)/platform-tools} )
  unset ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK_HOME; echo "Android NDK cleared"
}
alias android_ndk_use='use_android_ndk'
alias android_ndk_off='android_ndk_clear'
