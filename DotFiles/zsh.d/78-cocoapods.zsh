# 78) CocoaPods
# Versions come from the components manifest: ~/Components/CocoaPods/<version>
# links to Homebrew's build (/opt/homebrew/Cellar/cocoapods/<ver>_<rev>), which
# bundles its gems and runs Homebrew's Ruby. Keep both pinned
# (brew pin cocoapods ruby) so an upgrade can't break the link.
cocoapods_list() { components_list cocoapods CocoaPods; }

use_cocoapods() {
  if [[ "$1" == "off" ]]; then cocoapods_clear; return; fi
  components_activate cocoapods CocoaPods _COCOAPODS_ACTIVE_BIN "$1" || return 1
  echo "Switched to CocoaPods $CM_V"; pod --version 2>/dev/null
  return 0   # activation decides the result, not the version check (toolup counts failures)
}

cocoapods_clear() { components_deactivate cocoapods CocoaPods _COCOAPODS_ACTIVE_BIN; echo "CocoaPods removed"; }
alias cocoapods_use='use_cocoapods'
alias cocoapods_off='cocoapods_clear'

load_components_completion "use_cocoapods" "cocoapods"
