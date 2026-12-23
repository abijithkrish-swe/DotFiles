# Mac cleanup playbook: disk, memory, CPU

Steps to find and free space, memory and CPU by hand, offline, without an
agent. Short version in the terminal: `devhelp cleanup`.

Written after a cleanup on 23 Dec 2026, which took the Mac from 30 GB free,
load average 33 and 7 GB of swap to 60 GB free and a load around 5. Every
command here was used in that cleanup.

Order: **measure first**, then clean the biggest safe thing, then measure
again.

---

## 1. Measure

```sh
df -h /System/Volumes/Data            # free disk (keep > 10–15% free: below that macOS swaps and slows)
memory_pressure | tail -1             # "free percentage"
sysctl -n vm.swapusage                # swap used
uptime                                # load average (12 cores here: > 12 means a queue)
top -l 2 -s 5 -o cpu -n 12 -stats pid,command,cpu | tail -13   # CPU over 5 s
docker_usage                          # Colima VM memory, containers, images, volumes (read-only)
```

Memory by program, summed over all its processes:

```sh
ps -Ao rss=,comm= | awk '{n=$2; sub(/.*\//,"",n); m[n]+=$1; c[n]++}
  END {for (k in m) printf "%6d MB %4d  %s\n", m[k]/1024, c[k], k}' | sort -rn | head -15
```

Biggest folders in your home (`du -d1` is one level deep; add a path to drill in):

```sh
cd ~ && du -h -d1 . 2>/dev/null | sort -rh | head -20
du -h -d1 ~/.cache ~/Library/Caches ~/Library/Developer ~/.local/share 2>/dev/null | sort -rh | head -20
```

---

## 2. Disk

Biggest wins first. "Safe" means the tool rebuilds or re-downloads it.

### toolshelf's caches (safe)

`~/.cache/toolshelf` holds the build caches of agents' sandboxed runs. The Go
build cache grows fast with race builds (it was 34 GB; Go only drops entries
unused for 5 days).

```sh
du -h -d1 ~/.cache/toolshelf | sort -rh
curl -s 127.0.0.1:7341/health          # "active": 0 means no agent run is going
rm -rf ~/.cache/toolshelf/go-build     # next Go builds are slower, once
```

Old run folders in `~/.cache/toolshelf/tmp/run-*`: skip any a running process
uses. Some contain read-only folders (Go module sources), so make them
writable first:

```sh
cd ~/.cache/toolshelf/tmp && inuse=$(ps -Ao command= | grep -o 'toolshelf/tmp/run-[A-Za-z0-9]*' | sed 's|.*/||' | sort -u)
for d in run-*; do echo "$inuse" | grep -qx "$d" && continue; chmod -R u+w "$d"; rm -rf "$d"; done
```

### Docker (safe with `docker_clean`; it asks before each step)

```sh
docker_usage                            # what's there
docker_clean cache                      # build cache (was 9 GB)
docker_clean images <repo> 1 -n         # preview: all tags of <repo> but the newest; drop -n to remove
docker_clean containers                 # stopped containers; asks which to keep (or --keep a,b)
docker_clean dangling                   # untagged images
colima ssh -- sudo fstrim -av           # THEN give the space back to macOS (38 GB → 17 GB file)
```

`docker_clean` never removes images pinned in the components manifest, images
a container uses, or `signoz-*` volumes. It must run in a real terminal (not
`!` in an agent chat): it asks y/N. Always keep: `DOCKER_CLEAN_KEEP=(mysqllab)`
in `~/.zshrc.local`. Removing a container never deletes its volumes.

Without `fstrim`, nothing comes back: the VM's disk file
(`~/.config/colima/_lima/_disks/colima/datadisk`) never shrinks on its own.

### macOS update staging

`/System/Volumes/Update` holds a downloaded macOS update (15 GB in Dec 2026),
plus an update snapshot. **Install the update** (System Settings → General →
Software Update); macOS removes both afterwards. Don't delete them by hand.

```sh
du -sh /System/Volumes/Update /Library/Updates 2>/dev/null
tmutil listlocalsnapshots /
```

### Xcode (safe)

```sh
du -h -d1 ~/Library/Developer/Xcode | sort -rh
ls ~/Library/Developer/Xcode/iOS\ DeviceSupport     # one folder per iOS version you connected
```

- **iOS DeviceSupport**: keep the version your iPhone runs now, delete older
  ones (~7 GB each). Xcode has no button for this; delete the folder, or use
  System Settings → General → Storage → Developer (close that pane after: its
  scanner uses a lot of CPU).
- **DerivedData**: build output, rebuilt by Xcode:
  `rm -rf ~/Library/Developer/Xcode/DerivedData`

### Gradle (partly safe)

```sh
du -h -d1 ~/.local/share/gradle/caches ~/.local/share/gradle/wrapper/dists | sort -rh
grep -E '^gradle ' ~/.config/components/components.conf     # approved versions
```

A cache or distribution for a Gradle version not in the manifest (9.5.0 in
Dec 2026) can go: `caches/<version>` and `wrapper/dists/gradle-<version>-*`.
Keep the approved ones: projects' wrappers use them. `~/.cache/toolshelf/gradle`
is the sandbox's own copy (agents' runs).

### JetBrains

Settings, plugins and indexes per IDE and version, kept after an uninstall:

```sh
du -h -d1 ~/Library/Application\ Support/JetBrains ~/Library/Caches/JetBrains | sort -rh
```

Uninstall in Toolbox, then delete that IDE's folders in both places (e.g.
`PyCharm2026.3`). Android Studio's are under `Google/`.

### Claude desktop VM images (check first)

`~/Library/Application Support/Claude*/vm_bundles` is the local Linux VM the
Claude desktop apps use for Cowork (~10–13 GB per app: `rootfs.img` plus a
compressed copy, and `sessiondata.img`). If you don't use Cowork in an app,
quit it and delete that app's `vm_bundles`; it downloads a fresh VM when you
use Cowork again. `sessiondata.img` may hold files from past Cowork sessions:
check first.

### Other caches

```sh
du -h -d1 ~/Library/Caches | sort -rh | head      # browsers, IDEs, Copilot …
npm cache clean --force                            # ~/.cache/npm (2 GB)
```

Browser and app caches refill; clear them from the app itself if needed.

---

## 3. Memory

```sh
memory_pressure | tail -1; sysctl -n vm.swapusage
```

- **Colima VM**: its memory counts in full once touched. Run it small and
  without Kubernetes: `costop && costart_lite --memory 5` (Kubernetes only when
  needed: `costart`).
- **Old Claude sessions**: each still on an old stdio toolshelf copy carries an
  extra node process. Find them and their tmux windows:

  ```sh
  ps -axo pid=,ppid=,command= | grep '[t]oolshelf-mcp/dist/index.js$' | while read pid ppid rest; do
    t=$(ps -o tty= -p $ppid | tr -d ' ')
    tmux list-panes -a -F '#{pane_tty} #{session_name}:#{window_index} #{window_name}' | awk -v t=/dev/$t '$1==t'
  done
  ```

  Restart those (`/exit`, then `claude --resume`). A Mac restart clears them all.

- **Leftover test daemons** (processes whose parent is gone, `ppid 1`), e.g.
  from agents' test runs. toolshelf stops what its runs leave behind; look for
  older ones:

  ```sh
  ps -U $UID -o ppid=,etime=,rss=,command= | awk '$1==1' \
    | grep -v -E ' (/System/|/Applications/|/Library/|/usr/|/sbin/|/opt/homebrew/)' | head -30
  ```

  Stop them by path, e.g. `pkill -f '/.cache/toolshelf/tmp/run-'`.

---

## 4. CPU

```sh
top -l 2 -s 5 -o cpu -n 12 -stats pid,command,cpu | tail -13
docker stats --no-stream --format '{{.CPUPerc}}\t{{.MemUsage}}\t{{.Name}}' | sort -rn | head
```

- **`com.apple.Virtualization.VirtualMachine`** is the Colima VM: look at
  `docker stats` for the container inside. If the VM is busy but its
  containers aren't, look inside the VM: `colima ssh -- top -bn1 | head -15`.
  - **`dockerd` high** (it was ~120%): Colima's file watching. With
    `mountInotify: true` in `~/.config/colima/default/colima.yaml` it watches
    all of `~` and calls `docker ps`/`docker inspect` on every file change.
    `costart`/`costart_lite` now start with `--mount-inotify=false`; fix a VM
    started otherwise with `costop && costart_lite`. Files still sync, but a
    hot-reloading dev server inside a container must poll.
  - Otherwise, check what calls Docker: sample for `docker` commands with
    `for i in $(seq 30); do ps -Ao ppid=,command= | grep '[d]ocker '; sleep 0.5; done | sort | uniq -c | sort -rn`.
- **ClickHouse (SigNoz)**: what it spends on merges in the last hour. Its own
  monitoring tables are off (casting); if one shows up here again, see
  `Docs/Observability.md`.

  ```sh
  docker exec signoz-telemetrystore-clickhouse-0-0 clickhouse-client -q "
    SELECT table, count() merges, round(sum(duration_ms)/1000) secs FROM system.part_log
    WHERE event_time > now() - 3600 AND event_type = 'MergeParts'
    GROUP BY table ORDER BY secs DESC LIMIT 5"
  ```

- **A timed-out toolshelf container still running** (toolshelf removes them
  since Dec 2026; check for older ones): `docker ps --filter name=toolshelf-`.
  Its run log (`~/.local/state/toolshelf/runs/<id>.log`) says whether it timed
  out. Remove it: `docker rm -f <name>` (your project files are untouched).
- **`StorageManagement` / `ApplicationsStorage`**: macOS scanning the disk,
  because System Settings → Storage is open. Close the pane.
- **`kernel_task`** high together with swap: memory pressure. Free memory
  (section 3), not CPU.
- **ManageEngine, CrowdStrike, osquery, `trustd`**: company security agents;
  not yours to change. `trustd` checks every new binary, so many test builds
  make it busier.

---

## Don't delete

- `signoz-*` Docker volumes (your telemetry history; back up with `obs_backup`).
- `~/Components` (approved tool versions).
- `/System/Volumes/Update` and update snapshots by hand (install the update).
- `~/.config/secrets`.
- A run folder or container an agent is using right now (`curl -s
  127.0.0.1:7341/health` → `"active"`).
