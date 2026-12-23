# --- devhelp: cleanup --------------------------------------------------------
_devhelp_cleanup() {
  cat <<'EOF'
Mac cleanup — disk, memory, CPU (full playbook: Docs/MacCleanup.md)
==================================================================
Measure:
  df -h /System/Volumes/Data      # free disk; keep > 10-15% free
  memory_pressure | tail -1; sysctl -n vm.swapusage
  top -l 2 -s 5 -o cpu -n 12 -stats pid,command,cpu | tail -13
  docker_usage                    # Colima VM, containers, images (read-only)
  cd ~ && du -h -d1 . | sort -rh | head -20     # biggest folders

Disk (biggest safe wins):
  rm -rf ~/.cache/toolshelf/go-build            # agents' Go cache (check health "active": 0)
  docker_clean cache                            # Docker build cache
  docker_clean images <repo> 1 -n               # old tags (drop -n to remove)
  docker_clean containers                       # asks which to keep (--keep a,b)
  colima ssh -- sudo fstrim -av                 # THEN return the space to macOS
  rm -rf ~/Library/Developer/Xcode/DerivedData  # Xcode build output
  ls ~/Library/Developer/Xcode/iOS\ DeviceSupport   # delete iOS versions you no longer run
  # macOS update staging (/System/Volumes/Update): install the update, don't delete

Memory:
  costop && costart_lite --memory 5             # small Colima, no Kubernetes
  # Claude sessions still on an old stdio toolshelf: see Docs/MacCleanup.md §3, restart them

CPU:
  docker stats --no-stream                      # what's busy inside the Colima VM
  colima ssh -- top -bn1 | head -15             # VM busy, containers not: dockerd high = file
                                                # watching on; costop && costart_lite fixes it
  docker ps --filter name=toolshelf-            # a stuck agent container: docker rm -f <name>
  # StorageManagement high: close System Settings -> Storage
EOF
}
