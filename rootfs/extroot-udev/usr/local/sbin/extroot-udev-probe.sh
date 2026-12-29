#!/bin/sh
OUT=/var/log/extroot-debug
L=$OUT/udev-probe.log
mods() { cut -d' ' -f1 /proc/modules 2>/dev/null | tr '\n' ','; }
log() { echo "$*" >> "$L"; sync "$L" 2>/dev/null; }
log "FULL PROBE START uptime=$(cut -d' ' -f1 /proc/uptime)"
for d in /sys/bus/platform/devices/*; do
  name=${d##*/}
  [ "$name" = "audio-codec" ] && { log "SKIP_P $name (known hang)"; continue; }
  log "BEFORE_P $name uptime=$(cut -d' ' -f1 /proc/uptime) mods=$(mods)"
  udevadm trigger --action=add --subsystem-match=platform --sysname-match="$name" >> "$L" 2>&1
  udevadm settle --timeout=2 >> "$L" 2>&1
  sleep 0.3
  log "AFTER_P $name uptime=$(cut -d' ' -f1 /proc/uptime) mods=$(mods)"
done
log "PLATFORM DONE uptime=$(cut -d' ' -f1 /proc/uptime)"
for s in auxiliary block mipi-dsi drm i2c spmi usb scsi net serio input iio sound thermal tty pci ufs mmc bluetooth phy regulator power_supply extcon leds hid nvmem tee remoteproc rpmsg watchdog pwm rtc misc; do
  log "BEFORE_S $s uptime=$(cut -d' ' -f1 /proc/uptime) mods=$(mods)"
  udevadm trigger --action=add --subsystem-match=$s >> "$L" 2>&1
  udevadm settle --timeout=3 >> "$L" 2>&1
  sleep 1
  log "AFTER_S $s uptime=$(cut -d' ' -f1 /proc/uptime) mods=$(mods)"
done
log "ALL PROBE DONE uptime=$(cut -d' ' -f1 /proc/uptime)"
