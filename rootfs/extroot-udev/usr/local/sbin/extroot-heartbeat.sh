#!/bin/sh
OUT=/var/log/extroot-debug
mkdir -p "$OUT" 2>/dev/null
HB=$OUT/heartbeat.log
ST=$OUT/status.log
JL=$OUT/journal-follow.log
journalctl -b -f --no-pager >> "$JL" 2>&1 &
n=0
started=0
while :; do
  U=$(cut -d' ' -f1 /proc/uptime 2>/dev/null)
  echo "$U $(date +%s 2>/dev/null)" >> "$HB"
  if [ "$started" = 0 ] && [ "${U%.*}" -ge 22 ] 2>/dev/null; then
    started=1
    /usr/local/sbin/extroot-udev-probe.sh &
  fi
  if [ $((n % 10)) -eq 0 ]; then
    timeout 2 dmesg >> "$OUT/live.log" 2>/dev/null
    {
      echo "=== status uptime=$U ==="
      echo "-- targets:"; systemctl is-active sysinit.target basic.target multi-user.target graphical.target denial.service 2>&1
      echo "-- list-jobs:"; systemctl --no-pager list-jobs 2>&1
      echo "-- failed:"; systemctl --no-pager --failed --no-legend 2>&1
      echo "-- denial:"; systemctl --no-pager status denial.service 2>&1 | head -15
      echo "-- ps:"; ps -eo pid,ppid,stat,wchan:24,comm,args 2>&1 | awk '$1 >= 900 {print}' | head -80
      echo "-- udev:"; ps -eo pid,ppid,stat,wchan:24,comm,args 2>&1 | grep -E "udev|systemctl" | head -20
      echo "-- dev:"; ls -l /dev/dri /dev/fb* /dev/input 2>&1
      echo "-- drmdiag:"
      for d in 9800000.display-subsystem 9801000.display-controller 9ac0000.dsi 9ac1000.phy 9ad2000.displayport-controller 9ba2000.clock-controller 3d00000.gpu 3d37000.gmu 88e8000.phy 88e3000.phy; do
        printf "%s -> %s\n" "$d" "$(readlink -f /sys/bus/platform/devices/$d/driver 2>/dev/null)"
      done
      ls -l /sys/class/drm /sys/class/drm/* 2>&1 | head -20
      ls -l /sys/bus/auxiliary/devices 2>&1 | head -10
      cat /sys/kernel/debug/devices_deferred 2>&1 | head -30
      dmesg 2>/dev/null | grep -iE "msm_drm|msm_dp|displayport|aux_bridge|qmp|phy@88e8|drm" | tail -25
      echo "-- pid1 wchan:"; cat /proc/1/wchan 2>&1; echo
    } >> "$ST" 2>&1
    ( sync ) >/dev/null 2>&1 &
  fi
  n=$((n+1))
  sleep 0.2
done
