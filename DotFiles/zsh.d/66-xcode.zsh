# 66) Xcode: SwiftPM's own sandbox (for agents' iPhone builds)
#
# Xcode runs package manifests (Package.swift) and package plugins in SwiftPM's
# sandbox. Inside toolshelf's sandbox that nested sandbox can't start
# ("sandbox-exec: sandbox_apply: Operation not permitted"), so agents' iOS
# builds need it off. Xcode reads these settings for every build (yours too):
# there is no per-project switch. With it off, agents' builds stay inside
# toolshelf's sandbox, but manifests and plugins in builds you start yourself
# run unsandboxed. User's decision 2026-12-08: off while agents do iOS work.
# Docs/AgentComponents.md, "Mobile builds in the sandbox". Agents can't run this
# (blocklist): it's the user's setting.
#
#   xcode_spm_sandbox          show the current state
#   xcode_spm_sandbox off      let agents' iOS builds resolve packages
#   xcode_spm_sandbox on       Xcode's default: SwiftPM sandbox back on

xcode_spm_sandbox() {
  emulate -L zsh
  local d=com.apple.dt.Xcode
  local -a keys=(IDEPackageSupportDisableManifestSandbox IDEPackageSupportDisablePluginExecutionSandbox)
  local k
  case "$1" in
    off)
      for k in $keys; do defaults write $d $k -bool YES; done
      echo "SwiftPM sandbox OFF: agents' iOS builds can resolve packages; your own builds run manifests/plugins unsandboxed."
      echo "Turn it back on when you're done: xcode_spm_sandbox on" ;;
    on)
      for k in $keys; do defaults delete $d $k 2>/dev/null; done
      echo "SwiftPM sandbox ON (Xcode's default). Agents' iOS builds will fail at package resolution." ;;
    ""|status)
      local v state
      for k in $keys; do
        v=$(defaults read $d $k 2>/dev/null)
        if [[ "$v" == 1 ]]; then state="YES: sandbox OFF"; else state="not set: sandbox on"; fi
        printf '  %-50s %s\n' "$k" "$state"
      done ;;
    *) echo "usage: xcode_spm_sandbox [on|off|status]"; return 1 ;;
  esac
  return 0
}
