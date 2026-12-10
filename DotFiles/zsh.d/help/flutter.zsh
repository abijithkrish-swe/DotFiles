# --- flutter help module -------------------------------------------------------
_devhelp_flutter() {

cat <<-'EOF2'
Flutter Component Management (Flutter + its own Dart)
=====================================================

flutter_list            # Approved Flutter versions (from the components manifest)
use_flutter [version]   # Activate (exact or prefix: 3.50 → 3.50.1; none = default)
use_flutter off         # Deactivate Flutter
flutter_clear           # Same as 'use_flutter off'
                        # aliases: flutter_use, flutter_off, flutter_versions

Environment Variables
---------------------
FLUTTER_ROOT            # the version folder (set by use_flutter)
                        # `dart` comes from $FLUTTER_ROOT/bin as well

Install a version
-----------------
git clone -b <ver> --depth 1 https://github.com/flutter/flutter.git ~/Components/Flutter/<ver>
~/Components/Flutter/<ver>/bin/flutter --version   # once: fills bin/cache (Dart SDK, engine)
flutter --disable-analytics                        # once per machine
then add "flutter <ver>" to the manifest. Never `flutter upgrade` / `flutter channel`:
a new version is a new folder (agents are blocked from both).

Examples
--------
use_flutter && flutter create demo && cd demo && flutter test
flutter doctor          # what's missing for iOS / Android / web builds

CocoaPods (iOS plugins with native pods)
----------------------------------------
cocoapods_list / use_cocoapods [ver] / cocoapods_clear   (aliases cocoapods_use, cocoapods_off)
  ~/Components/CocoaPods/<ver> links to Homebrew's build; keep `brew pin cocoapods ruby`.
  Agents: tools {"flutter": "", "cocoapods": ""} with .toolsrc IOS=build|device.

Per project
-----------
.toolsrc:  FLUTTER=3.50     then: toolup
Agents: toolshelf run with tools {"flutter": ""}. In the sandbox, packages go to
  ~/.cache/toolshelf/pub (PUB_CACHE) and analytics are off.

Status
------
components_status       # See the active Flutter version
EOF2
}

_devhelp_register "flutter" _devhelp_flutter
