#!/bin/sh
label="${1:-snap}"
OUT=/var/log/extroot-debug
mkdir -p "$OUT" 2>/dev/null
printf '%s label=%s uptime=%s\n' "$(date -u 2>/dev/null)" "$label" "$(cat /proc/uptime 2>/dev/null)" > "$OUT/snap-$label-status.txt"
timeout -k 1 2 dmesg > "$OUT/snap-$label-dmesg.txt" 2>&1
timeout -k 1 2 journalctl -b --no-pager > "$OUT/snap-$label-journal.txt" 2>&1
timeout -k 1 2 systemctl --no-pager --failed > "$OUT/snap-$label-failed.txt" 2>&1
timeout -k 1 2 systemctl --no-pager list-jobs > "$OUT/snap-$label-jobs.txt" 2>&1
timeout -k 1 2 systemctl --no-pager status denial.service > "$OUT/snap-$label-denial.txt" 2>&1
timeout -k 1 2 ps -ef > "$OUT/snap-$label-ps.txt" 2>&1
for f in state kms framebuffer; do
  if [ -e "/sys/kernel/debug/dri/0/$f" ]; then
    timeout -k 1 1 cat "/sys/kernel/debug/dri/0/$f" > "$OUT/snap-$label-dri-$f.txt" 2>/dev/null
  fi
done
printf 'done label=%s uptime=%s\n' "$label" "$(cat /proc/uptime 2>/dev/null)" > "$OUT/snap-$label-done.txt"
exit 0
