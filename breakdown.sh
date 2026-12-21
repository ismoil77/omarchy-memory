#!/bin/sh
# Split one row of the popup's list into what is inside it.
#
#   breakdown.sh NAME
#
# Same matching rule as apps.py (basename of argv[0]). Each process gets
# a label, and processes with the same label are summed:
#   - Chromium/Electron helpers: their --type (renderer, gpu-process, ...),
#     with extension and browser-UI renderers told apart from tabs;
#   - everything else: the script it runs (first non-flag argument) and the
#     folder it runs in (/proc/PID/cwd), e.g. "vite · amberflip".
#
# Prints: rss_kb \t count \t label \t pids   (sorted by rss, largest first)
# Each of pids is PID:START (start time, field 22 of /proc/PID/stat): the pair
# names one process even after the kernel hands the number to another.
#
# ps only proposes PIDs. Each one is then entered (cd /proc/PID) and its name,
# memory, arguments, folder and start time are all read through that directory.
# It stays with the process it was entered for (reads fail once that process
# ends), so one line never mixes two processes that had the same number.

name=$1
[ -n "$name" ] || { echo "breakdown.sh: no name given" >&2; exit 2; }

nl='
'
ps -eo pid=,rss=,args= | want=$name awk '$2 > 0 { n = $3; sub(/.*\//, "", n); sub(/:$/, "", n); if (n == ENVIRON["want"]) print $1 }' |
while read -r pid; do
  cd "/proc/$pid" 2>/dev/null || continue
  # Chromium rewrites its argv into one space-separated string, so split on spaces too.
  args=$(tr '\0 ' '\n\n' < cmdline 2>/dev/null) || continue
  # ps looked the PID up on its own: check the name again on the entered process.
  n=${args%%"$nl"*}; n=${n##*/}; n=${n%:}
  [ "$n" = "$name" ] || continue
  rss=$(awk '/^VmRSS:/ { print $2 }' status 2>/dev/null)
  [ "${rss:-0}" -gt 0 ] 2>/dev/null || continue
  # PSS where it can be read, as in apps.py: shared pages counted once.
  pss=$(awk '/^Pss:/ { print $2 }' smaps_rollup 2>/dev/null)
  [ "${pss:-0}" -gt 0 ] 2>/dev/null && rss=$pss
  dir=$(readlink cwd 2>/dev/null)
  # First line: Chromium process type (or empty). Then up to 4 non-flag arguments.
  info=$(printf '%s\n' "$args" | awk '
    NR == 1 { next }
    /^--type=/ { t = substr($0, 8) }
    /^--utility-sub-type=/ { u = substr($0, 20); sub(/.*\./, "", u) }
    /^--extension-process$/ { ext = 1 }
    /^--top-chrome-webui$/ { ui = 1 }
    !/^-/ && NF && n < 4 { a[++n] = $0 }
    END {
      if (t == "renderer") print ext ? "extensions" : ui ? "browser UI" : "tab"
      else if (t == "utility") print "utility" (u ? ": " u : "")
      else print t
      for (i = 1; i <= n; i++) print a[i]
    }')
  label=$(printf '%s\n' "$info" | head -n 1)
  if [ -z "$label" ]; then
    # The script is the first argument that is a real file (flag values are not),
    # plus the word after it when that is a subcommand: "artisan serve".
    # Unreadable cwd (another user's process) -> trust the first argument.
    script=$(printf '%s\n' "$info" | tail -n +2 | {
      found=
      while read -r a; do
        if [ -n "$found" ]; then
          case $a in */*) ;; *) found="$found $a" ;; esac
          break
        fi
        case $a in /*) f=$a ;; *) f="$dir/$a" ;; esac
        # /proc/PID/root also finds scripts inside containers.
        if [ -z "$dir" ] || { [ -f "$f" ] || [ -f "root$f" ]; } 2>/dev/null; then
          found=${a##*/}
        fi
      done
      printf '%s\n' "$found"
    })
    case $dir in ""|/|"$HOME") place= ;; *) place=${dir##*/} ;; esac
    label="${script}${script:+${place:+ · }}${place}"
  fi
  [ -n "$label" ] || label="(main)"
  # Each tab is its own line so one heavy tab can be stopped alone.
  [ "$label" = tab ] && label="tab · pid $pid"
  stat=$(cat stat 2>/dev/null) || continue
  # After the name (it may hold spaces): field 3 is first, the start time is 20th.
  set -- ${stat##*) }
  printf '%s\t%s\t%s\n' "$rss" "$pid:${20}" "$label"
done | awk -F '\t' '{ r[$3] += $1; c[$3]++; p[$3] = p[$3] " " $2 } END { for (k in r) printf "%d\t%d\t%s\t%s\n", r[k], c[k], k, substr(p[k], 2) }' | sort -rn
