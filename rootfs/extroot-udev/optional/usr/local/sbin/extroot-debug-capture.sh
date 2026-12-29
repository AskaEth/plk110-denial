#!/bin/sh
OUT=/var/log/extroot-debug
mkdir -p "$OUT" 2>/dev/null
LOG=$OUT/live.log
while :; do
  echo "=== uptime=$(cat /proc/uptime 2>/dev/null) ===" >> "$LOG"
  dmesg >> "$LOG" 2>&1
  ( sync ) >/dev/null 2>&1 &
  sleep 2
done
