# 78) Flutter (with its own Dart)
# Versions come from the components manifest: a git checkout of the stable tag
# in ~/Components/Flutter/<version>. bin/ holds flutter and dart; FLUTTER_ROOT
# is set to the version folder. A new version is a new folder: never
# `flutter upgrade` or `flutter channel` (they rewrite the approved folder).
flutter_list() { components_list flutter Flutter; }

use_flutter() {
  if [[ "$1" == "off" ]]; then flutter_clear; return; fi
  components_activate flutter Flutter _FLUTTER_ACTIVE_BIN "$1" || return 1
  echo "Switched to Flutter $CM_V"; flutter --version 2>/dev/null | head -1
  return 0   # activation decides the result, not the version check (toolup counts failures)
}

flutter_clear() { components_deactivate flutter Flutter _FLUTTER_ACTIVE_BIN; echo "Flutter removed"; }
alias flutter_use='use_flutter'
alias flutter_off='flutter_clear'
alias flutter_versions='flutter_list'

load_components_completion "use_flutter" "flutter"
