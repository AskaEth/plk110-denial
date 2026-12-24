#!/usr/bin/env bash
# Read-only post-flash bring-up diagnostic for Denial Mobile / Perpetua on
# OnePlus 15 (PLK110, SM8850 / kaanapali / infiniti).
#
# This script only reads procfs/sysfs, devfs listings, kernel logs and a few
# read-only CLI queries. It never writes to the system, never modifies sysfs,
# never loads or unloads modules, never restarts services and never reboots.
# Serial numbers, MAC addresses, modem identifiers and similar device-private
# values are not queried; displayed log lines are redacted for MAC-like and
# 15-digit identifier strings.

set -u
shopt -s nullglob

count_pass=0
count_warn=0
count_fail=0
count_skip=0

DMESG=""
DMESG_SOURCE=""
DT_ROOT=""

pass() { count_pass=$((count_pass + 1)); printf '[PASS] %s\n' "$*"; }
warn() { count_warn=$((count_warn + 1)); printf '[WARN] %s\n' "$*"; }
fail() { count_fail=$((count_fail + 1)); printf '[FAIL] %s\n' "$*"; }
note() { printf '[INFO] %s\n' "$*"; }
skip() { count_skip=$((count_skip + 1)); printf '[SKIP] %s\n' "$*"; }

section() { printf '\n=== %s ===\n' "$1"; }
indent() { sed 's/^/       /'; }

have() { command -v -- "$1" >/dev/null 2>&1; }

is_uint() {
  case "${1:-}" in
    ''|*[!0-9]*) return 1 ;;
    *) return 0 ;;
  esac
}

read_one() {
  [ -r "$1" ] || return 0
  head -n 1 -- "$1" 2>/dev/null | tr -d '\r'
}

redact() {
  sed -E \
    -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<mac>/g' \
    -e 's/(androidboot\.serialno=)[^[:space:]]+/\1<redacted>/g' \
    -e 's/(imei[=:[:space:]]+)[0-9]{10,}/\1<redacted>/g' \
    -e 's/[0-9]{15}/<redacted>/g'
}

dt_str() {
  local out
  [ -r "$1" ] || return 0
  out=$(tr '\0' '\n' < "$1" 2>/dev/null | sed '/^$/d' | tr '\n' ' ')
  printf '%s' "${out% }"
}

fw_found() {
  local rel=$1 base
  for base in /lib/firmware /usr/lib/firmware; do
    if [ -e "$base/$rel" ]; then
      return 0
    fi
  done
  return 1
}

proc_running() {
  have pgrep && pgrep -x -- "$1" >/dev/null 2>&1
}

init_dmesg() {
  DMESG=""
  DMESG_SOURCE=""
  if have dmesg; then
    if DMESG=$(dmesg 2>/dev/null) && [ -n "$DMESG" ]; then
      DMESG_SOURCE="dmesg"
    else
      DMESG=""
    fi
  fi
  if [ -z "$DMESG_SOURCE" ] && have journalctl; then
    if DMESG=$(journalctl -k -b --no-pager 2>/dev/null) && [ -n "$DMESG" ]; then
      DMESG_SOURCE="journalctl -k -b"
    else
      DMESG=""
    fi
  fi
}

dm_available() { [ -n "$DMESG" ]; }

dm_lines() {
  local pat=$1 max=${2:-30}
  [ -n "$DMESG" ] || return 0
  printf '%s\n' "$DMESG" | grep -iE -- "$pat" | tail -n "$max" | redact || true
}

dm_error_lines() {
  local pat=$1 max=${2:-20}
  [ -n "$DMESG" ] || return 0
  printf '%s\n' "$DMESG" | grep -iE -- "$pat" \
    | grep -iE 'fail|error|timeout|timed out|crash|unable|not found|reject|mismatch|invalid|denied|refused|abort|panic|corrupt' \
    | tail -n "$max" | redact || true
}

report_dm_errors() {
  local label=$1 pat=$2 out
  if ! dm_available; then
    skip "$label: kernel log unavailable (read permission or tool missing)"
    return
  fi
  out=$(dm_error_lines "$pat" 15)
  if [ -n "$out" ]; then
    fail "$label: kernel log reports errors"
    printf '%s\n' "$out" | head -n 12 | indent
  else
    pass "$label: no matching error lines in kernel log"
  fi
}

check_boot() {
  section "1. Boot / FDT handoff"
  local model compat keys handoff handoff_dir sb kver arch out handoff_err

  model=$(dt_str "$DT_ROOT/model")
  compat=$(dt_str "$DT_ROOT/compatible")
  if [ -n "$model" ]; then
    note "DT model: $model"
  else
    fail "cannot read device tree model ($DT_ROOT/model)"
  fi
  if [ -n "$compat" ]; then
    note "DT compatible: $compat"
  fi

  handoff=0
  handoff_dir="$DT_ROOT/chosen/fdt-handoff"
  if [ -e "$handoff_dir/stock-bootargs" ] || [ -e "$handoff_dir/stock-model" ] || [ -e "$handoff_dir/stock-compatible" ]; then
    handoff=1
  fi
  if [ "$handoff" -eq 1 ]; then
    sb=$(dt_str "$handoff_dir/stock-bootargs")
    if [ -n "$sb" ]; then
      note "handoff stock-bootargs: $sb"
    fi
    if [ -n "$sb" ] && ! printf '%s' "$sb" | grep -q '24831'; then
      warn "handoff node present but stock-bootargs does not include 24831: $sb"
    else
      pass "Perpetua built-in DT is active ($handoff_dir stock-* properties present)"
    fi
  elif [ -z "$model" ]; then
    :
  else
    case "$model $compat" in
      *Canoe*|*qcom,canoe*)
        fail "stock Qualcomm Canoe DT appears active - FDT handoff did not select the Perpetua DTB"
        ;;
      *)
        if printf '%s %s' "$model" "$compat" | grep -qiE 'oneplus|infiniti'; then
          warn "DT identity looks mainline, but no handoff stock-* properties found under chosen/fdt-handoff; verify handoff manually"
        else
          warn "DT identity unconfirmed (no handoff properties and unrecognized model)"
        fi
        ;;
    esac
  fi

  keys=""
  if [ -r /proc/cmdline ]; then
    keys=$(tr ' ' '\n' < /proc/cmdline 2>/dev/null \
      | grep -E '^(androidboot\.slot_suffix|oplusboot\.prjname|androidboot\.hardware|androidboot\.bootloader|androidboot\.boot_devices|msm_drm\.dsi_display0|console)=' \
      | redact || true)
  fi
  if [ -n "$keys" ]; then
    note "selected bootargs:"
    printf '%s\n' "$keys" | indent
    case "$keys" in
      *oplusboot.prjname=24831*)
        pass "bootloader project id 24831 present in /proc/cmdline"
        ;;
      *oplusboot.prjname=*)
        warn "oplusboot.prjname present but not 24831: $(printf '%s' "$keys" | grep -o 'oplusboot\.prjname=[^ ]*' | head -n 1)"
        ;;
      *)
        warn "oplusboot.prjname not found in selected bootargs; handoff matching cannot be confirmed from cmdline"
        ;;
    esac
    case "$keys" in
      *androidboot.slot_suffix=*)
        note "active slot: $(printf '%s' "$keys" | grep -o 'androidboot\.slot_suffix=[^ ]*' | head -n 1)"
        ;;
    esac
    case "$keys" in
      *msm_drm.dsi_display0=*)
        note "stock panel bootarg present: $(printf '%s' "$keys" | grep -o 'msm_drm\.dsi_display0=[^ ]*' | head -n 1 | cut -c1-200)"
        ;;
    esac
  else
    warn "/proc/cmdline unreadable or contains none of the expected bootargs"
  fi

  kver=$(uname -r 2>/dev/null || true)
  arch=$(uname -m 2>/dev/null || true)
  note "kernel: ${kver:-?} ${arch:-?}"
  case "$kver" in
    7.3.*) pass "kernel version is Perpetua 7.3.x" ;;
    *) warn "kernel version ${kver:-?} is not 7.3.x; confirm expected Perpetua build" ;;
  esac
  case "$arch" in
    aarch64) pass "architecture is aarch64" ;;
    *) warn "unexpected architecture: ${arch:-?}" ;;
  esac

  if ! dm_available; then
    skip "FDT handoff log check: kernel log unavailable"
  else
    handoff_err=$(dm_error_lines 'fdt|handoff|stock-bootargs' 10)
    if [ -n "$handoff_err" ]; then
      fail "kernel log reports FDT handoff errors"
      printf '%s\n' "$handoff_err" | head -n 10 | indent
    else
      pass "no FDT handoff errors in kernel log"
    fi
    out=$(dm_lines 'fdt|handoff|prjname|24831' 10)
    if [ -n "$out" ]; then
      note "handoff-related kernel log lines:"
      printf '%s\n' "$out" | head -n 8 | indent
    fi
  fi
}

check_kernel() {
  section "2. Kernel probe / firmware errors"
  local out fw_all fw_crit fw_other t pf dd

  if ! dm_available; then
    skip "kernel log unavailable (dmesg restricted or not installed); re-run as root for this section"
    return
  fi
  note "kernel log source: $DMESG_SOURCE"

  out=$(dm_lines 'Oops|kernel BUG|BUG:|general protection fault|Unable to handle kernel|soft lockup|hard LOCKUP|watchdog: BUG' 15)
  if [ -n "$out" ]; then
    fail "kernel log contains Oops/BUG/panic/lockup lines"
    printf '%s\n' "$out" | head -n 12 | indent
  else
    pass "no Oops/BUG/panic/lockup lines in kernel log"
  fi

  out=$(dm_lines 'Unknown symbol|disagrees about version of symbol|module verification failed|no symbol version for' 15)
  if [ -n "$out" ]; then
    fail "kernel log reports module symbol/version errors"
    printf '%s\n' "$out" | head -n 10 | indent
  else
    pass "no module symbol/version errors in kernel log"
  fi

  fw_all=$(dm_error_lines 'firmware|request_firmware|direct firmware load' 60)
  if [ -z "$fw_all" ]; then
    pass "no firmware load failures in kernel log"
  else
    local crit_pat
    crit_pat='qcom/kaanapali|adsp|cdsp|modem|ipa_fws|\bipa\b|ath12k|brhbtfw|brhbtnv|gen80200|zap|vpu40|tfa9865|wcn7860|imx906|ov50d40|s5kjn5|imx709'
    fw_crit=$(printf '%s\n' "$fw_all" | grep -iE "$crit_pat" || true)
    fw_other=$(printf '%s\n' "$fw_all" | grep -ivE "$crit_pat" || true)
    if [ -n "$fw_crit" ]; then
      fail "critical firmware load failures in kernel log"
      printf '%s\n' "$fw_crit" | head -n 15 | indent
    fi
    if [ -n "$fw_other" ]; then
      warn "other firmware load failure lines in kernel log"
      printf '%s\n' "$fw_other" | head -n 10 | indent
    fi
  fi

  report_dm_errors "kernel probe errors" 'probe'

  out=$(dm_lines 'deferred probe|probe.*defer|EPROBE_DEFER' 15)
  if [ -n "$out" ]; then
    warn "deferred probe messages present (some may have resolved later during boot)"
    printf '%s\n' "$out" | head -n 10 | indent
  else
    pass "no deferred probe messages in kernel log"
  fi

  if [ -r /sys/kernel/debug/devices_deferred ]; then
    dd=$(cat /sys/kernel/debug/devices_deferred 2>/dev/null || true)
    if [ -n "$dd" ]; then
      warn "devices still deferred at check time:"
      printf '%s\n' "$dd" | head -n 15 | indent
    else
      pass "no devices remain in the deferred probe list"
    fi
  else
    note "deferred-device list unavailable (debugfs not mounted or needs root)"
  fi

  if [ -r /proc/sys/kernel/tainted ]; then
    t=$(read_one /proc/sys/kernel/tainted)
    if is_uint "$t" && [ "$t" -ne 0 ]; then
      warn "kernel is tainted (tainted=$t; check kernel taint flag bits)"
    else
      pass "kernel is not tainted"
    fi
  fi

  if [ -r /sys/module/ramoops/parameters/mem_size ]; then
    rs=$(read_one /sys/module/ramoops/parameters/mem_size)
    if is_uint "$rs" && [ "$rs" -gt 0 ]; then
      pass "ramoops backend registered (mem_size=$rs)"
    else
      warn "ramoops backend present but mem_size is not positive"
    fi
  else
    note "ramoops backend not registered (check reserved-memory ramoops node)"
  fi

  if [ -r /sys/kernel/debug/usb_f_ecm_auto_enable ]; then
    note "debugfs USB ECM auto-enable=$(read_one /sys/kernel/debug/usb_f_ecm_auto_enable) (1 = auto-enabled at boot)"
  fi

  if [ -d /sys/fs/pstore ]; then
    pf=$(ls -1 /sys/fs/pstore 2>/dev/null || true)
    if [ -n "$pf" ]; then
      warn "pstore holds prior-boot crash records (content not printed): $(printf '%s' "$pf" | tr '\n' ' ')"
    else
      pass "pstore is empty"
    fi
  else
    note "pstore not mounted"
  fi
}

check_drm() {
  section "3. DRM / panel / backlight"
  local conns conn dir m card_dir drv cards r renders rstr bls b br max act pwr pout
  local dsi_seen=0 dsi_connected=0 dsi_enabled=0 modes_ok=0

  conns=$(ls -1 /sys/class/drm 2>/dev/null | grep -E '^card[0-9]+-' || true)
  if [ -n "$conns" ]; then
    for conn in $conns; do
      dir="/sys/class/drm/$conn"
      note "connector $conn: status=$(read_one "$dir/status") enabled=$(read_one "$dir/enabled")"
    done
  fi

  for dir in /sys/class/drm/card*-DSI-*; do
    [ -d "$dir" ] || continue
    dsi_seen=$((dsi_seen + 1))
    conn=${dir##*/}
    if [ "$(read_one "$dir/status")" = "connected" ]; then
      dsi_connected=1
    fi
    if [ "$(read_one "$dir/enabled")" = "enabled" ]; then
      dsi_enabled=1
    fi
    if [ -r "$dir/modes" ] && grep -q '^1272x2772' "$dir/modes" 2>/dev/null; then
      modes_ok=1
    fi
    m=$(grep -E '^[0-9]+x[0-9]+' "$dir/modes" 2>/dev/null | head -n 8 | tr '\n' ' ' || true)
    if [ -n "$m" ]; then
      note "$conn modes: $m"
    fi
  done

  if [ "$dsi_seen" -eq 0 ]; then
    fail "no DSI connector under /sys/class/drm (panel not registered with DRM)"
  else
    if [ "$dsi_connected" -eq 1 ]; then
      pass "DSI panel connector reports connected"
    else
      fail "DSI connector present but status is not connected"
    fi
    if [ "$modes_ok" -eq 1 ]; then
      pass "DSI connector advertises 1272x2772 mode"
    else
      warn "1272x2772 mode not listed on DSI connector"
    fi
    if [ "$dsi_enabled" -eq 1 ]; then
      pass "DSI connector is enabled"
    else
      warn "DSI connector is not enabled (compositor may not have modeset the panel yet)"
    fi
  fi

  cards=0
  for card_dir in /sys/class/drm/card[0-9]; do
    [ -d "$card_dir" ] || continue
    cards=$((cards + 1))
    drv=$(readlink -f "$card_dir/device/driver" 2>/dev/null || true)
    drv=${drv##*/}
    if [ "$drv" = "msm" ] || [ "$drv" = "msm_drm" ]; then
      pass "DRM card ${card_dir##*/} bound to $drv driver"
    elif [ -n "$drv" ]; then
      fail "DRM card ${card_dir##*/} bound to unexpected driver: $drv"
    else
      warn "could not determine DRM driver for ${card_dir##*/}"
    fi
  done
  if [ "$cards" -eq 0 ]; then
    fail "no DRM card device under /sys/class/drm"
  fi

  renders=""
  for r in /dev/dri/renderD*; do
    [ -e "$r" ] || continue
    renders="$renders ${r##*/}"
  done
  if [ -n "$renders" ]; then
    pass "DRM render node(s) present:$renders"
  else
    warn "no /dev/dri/renderD* render node (GPU render device unavailable)"
  fi

  bls=()
  for b in /sys/class/backlight/*; do
    [ -d "$b" ] || continue
    bls+=("$b")
  done
  if [ "${#bls[@]}" -eq 0 ]; then
    fail "no backlight device under /sys/class/backlight"
  else
    for b in "${bls[@]}"; do
      br=$(read_one "$b/brightness")
      max=$(read_one "$b/max_brightness")
      act=$(read_one "$b/actual_brightness")
      pwr=$(read_one "$b/bl_power")
      note "backlight ${b##*/}: brightness=${br:-?} actual=${act:-?} max=${max:-?} bl_power=${pwr:-?}"
      if is_uint "$max" && [ "$max" -gt 0 ]; then
        pass "backlight ${b##*/} exposes valid max_brightness=$max"
        if is_uint "$br" && [ "$br" -eq 0 ]; then
          warn "backlight ${b##*/} brightness is 0 (panel may be blanked)"
        fi
      else
        fail "backlight ${b##*/} has invalid max_brightness=${max:-?}"
      fi
    done
  fi

  pout=$(dm_lines 'msm_drm|drm_panel|dsi_|panel-oneplus|infiniti-ad296|infiniti-aa601|AD296|AA601|backlight|adreno|gen80200|\bgmu\b' 20)
  if [ -n "$pout" ]; then
    note "DRM/panel/GPU kernel log lines (last 12):"
    printf '%s\n' "$pout" | head -n 12 | indent
  fi
  report_dm_errors "DRM/panel/GPU errors" 'msm_drm|drm_panel|dsi_|panel-oneplus|adreno|gen80200|\bgmu\b|backlight'
}

check_touch() {
  section "4. Touch / input"
  local names touch_names key_names ev=() e drv_path dev_path drv_name bound tout

  if [ -r /proc/bus/input/devices ]; then
    names=$(grep -E '^N: Name=' /proc/bus/input/devices 2>/dev/null | sed -e 's/^N: Name=//' -e 's/"//g' || true)
    if [ -n "$names" ]; then
      note "input devices:"
      printf '%s\n' "$names" | head -n 25 | indent
    else
      warn "/proc/bus/input/devices lists no input device names"
    fi
    touch_names=$(printf '%s\n' "$names" | grep -iE 'synaptics|s3910|s3908|\btcm\b|touch' || true)
    if [ -n "$touch_names" ]; then
      pass "touch input device present: $(printf '%s' "$touch_names" | tr '\n' ',' | sed 's/,$//')"
    else
      fail "no Synaptics/touch input device in /proc/bus/input/devices"
    fi
    key_names=$(printf '%s\n' "$names" | grep -iE 'gpio-keys|hall|volume|power|pmic|key|button' || true)
    if [ -n "$key_names" ]; then
      pass "key/hall input device(s) present: $(printf '%s' "$key_names" | tr '\n' ',' | sed 's/,$//')"
    else
      warn "no key/hall input device names matched"
    fi
  else
    fail "/proc/bus/input/devices not readable"
  fi

  for e in /dev/input/event*; do
    [ -e "$e" ] || continue
    ev+=("$e")
  done
  if [ "${#ev[@]}" -eq 0 ]; then
    fail "no /dev/input/event* nodes"
  elif [ -r "${ev[0]}" ]; then
    pass "${#ev[@]} input event node(s) present and readable"
  else
    warn "${#ev[@]} input event node(s) present but not readable by current user (re-run as root or add to 'input' group)"
  fi

  bound=""
  for drv_path in /sys/bus/spi/devices/*/driver /sys/bus/i2c/devices/*/driver; do
    [ -e "$drv_path" ] || continue
    dev_path=${drv_path%/driver}
    drv_name=$(readlink -f "$drv_path" 2>/dev/null || true)
    drv_name=${drv_name##*/}
    case "$drv_name" in
      *synaptics*|*s3910*|*s3908*|*tcm*)
        bound="$bound ${dev_path##*/}->$drv_name"
        ;;
    esac
  done
  if [ -n "$bound" ]; then
    pass "touch driver binding found:$bound"
  else
    warn "no synaptics/tcm driver binding found in sysfs (check kernel log)"
  fi

  tout=$(dm_lines 'syna|s3910|s3908|\btcm\b|touchscreen' 15)
  if [ -n "$tout" ]; then
    note "touch kernel log lines (last 10):"
    printf '%s\n' "$tout" | head -n 10 | indent
  fi
  report_dm_errors "touch/input errors" 'synaptics|\bsyna\b|s3910|s3908|\btcm\b|touchscreen'
}

check_sensors() {
  section "5. Sensors / ADSP"
  local rp n s any_rp=0 found_adsp=0 found_cdsp=0
  local nf nm iio_count=0 iio_list="" iio_known=""
  local f frs="" rp_procs="" rp_missing="" sout

  for rp in /sys/class/remoteproc/remoteproc*; do
    [ -d "$rp" ] || continue
    any_rp=1
    n=$(read_one "$rp/name")
    s=$(read_one "$rp/state")
    note "remoteproc ${rp##*/}: ${n:-?} state=${s:-?}"
    case "$n" in
      adsp) [ "$s" = "running" ] && found_adsp=1 ;;
      cdsp) [ "$s" = "running" ] && found_cdsp=1 ;;
    esac
  done
  if [ "$any_rp" -eq 0 ]; then
    fail "no remoteproc devices under /sys/class/remoteproc"
  else
    if [ "$found_adsp" -eq 1 ]; then
      pass "ADSP remoteproc is running"
    else
      fail "ADSP remoteproc is not running"
    fi
    if [ "$found_cdsp" -eq 1 ]; then
      pass "CDSP remoteproc is running"
    else
      warn "CDSP remoteproc is not running"
    fi
  fi

  for nf in /sys/bus/iio/devices/iio:device*/name; do
    [ -r "$nf" ] || continue
    nm=$(read_one "$nf")
    iio_count=$((iio_count + 1))
    iio_list="$iio_list ${nm:-?}"
    case "$nm" in
      *lsm6ds*|*ak09919*|*tcs3760*|*wise*|*icm*|*bmi*)
        iio_known="$iio_known $nm"
        ;;
    esac
  done
  if [ "$iio_count" -eq 0 ]; then
    warn "no IIO devices under /sys/bus/iio/devices (sensor hub may not be exposed)"
  else
    note "IIO devices ($iio_count):$iio_list"
    if [ -n "$iio_known" ]; then
      pass "expected sensor IIO device(s) present:$iio_known"
    else
      warn "IIO devices present but no known sensor names (lsm6dsv/ak09919/tcs3760/wise_rgb) matched"
    fi
  fi

  for f in /dev/fastrpc* /dev/adsprpc*; do
    [ -e "$f" ] || continue
    frs="$frs ${f##*/}"
  done
  if [ -n "$frs" ]; then
    pass "FastRPC device node(s) present:$frs"
  else
    warn "no FastRPC device node (/dev/fastrpc* or /dev/adsprpc*)"
  fi

  for f in hexagonrpcd steinerd; do
    if proc_running "$f"; then
      rp_procs="$rp_procs $f"
    else
      rp_missing="$rp_missing $f"
    fi
  done
  if [ -z "$rp_missing" ]; then
    pass "sensor userland processes running:$rp_procs"
  else
    warn "sensor userland process(es) not running:$rp_missing (running:${rp_procs:- none})"
  fi

  sout=$(dm_lines 'adsp|hexagon|fastrpc|steiner|\biio\b' 20)
  if [ -n "$sout" ]; then
    note "sensor/ADSP kernel log lines (last 12):"
    printf '%s\n' "$sout" | head -n 12 | indent
  fi
  report_dm_errors "sensor/ADSP errors" 'adsp|hexagon|fastrpc|steiner|\biio\b'
}

check_wireless() {
  section "6. Wi-Fi / Bluetooth"
  local nd n st car wlan_found=0 wifis=""
  local ph drv phys="" iwout rf rname rtype soft hard blocked="" rfs=()
  local missing="" rel bts="" bt wout bout

  for nd in /sys/class/net/*; do
    [ -e "$nd" ] || continue
    n=${nd##*/}
    if [ "$n" = "lo" ]; then
      continue
    fi
    st=$(read_one "$nd/operstate")
    car=$(read_one "$nd/carrier")
    note "netdev $n: operstate=${st:-?} carrier=${car:-?}"
    case "$n" in
      wlan*|wlp*)
        wlan_found=1
        wifis="$wifis $n"
        ;;
    esac
  done
  if [ "$wlan_found" -eq 1 ]; then
    pass "wireless interface present:$wifis"
    for nd in /sys/class/net/wlan* /sys/class/net/wlp*; do
      [ -e "$nd" ] || continue
      st=$(read_one "$nd/operstate")
      case "$st" in
        up) pass "${nd##*/} operstate is up" ;;
        *) warn "${nd##*/} operstate is ${st:-?} (not up: unassociated, radio off or driver not ready)" ;;
      esac
    done
  else
    fail "no wlan*/wlp* interface under /sys/class/net"
  fi

  for ph in /sys/class/ieee80211/phy*; do
    [ -e "$ph" ] || continue
    ph=${ph##*/}
    drv=$(readlink -f "/sys/class/ieee80211/$ph/device/driver" 2>/dev/null || true)
    drv=${drv##*/}
    phys="$phys $ph(${drv:-unknown})"
  done
  if [ -n "$phys" ]; then
    pass "ieee80211 phy registered:$phys"
    case "$phys" in
      *ath12k*) pass "Wi-Fi driver is ath12k" ;;
      *) warn "Wi-Fi driver is not ath12k (expected WCN7860/ath12k)" ;;
    esac
  else
    fail "no ieee80211 phy registered"
  fi

  if have iw; then
    iwout=$(iw dev 2>/dev/null | grep -Ev 'addr|ssid' | head -n 20 || true)
    if [ -n "$iwout" ]; then
      note "iw dev (addresses omitted):"
      printf '%s\n' "$iwout" | indent
    else
      note "iw dev returned no wireless interface details"
    fi
  else
    skip "iw not installed; wireless detail limited to sysfs/rfkill"
  fi

  for rf in /sys/class/rfkill/rfkill*; do
    [ -d "$rf" ] || continue
    rname=$(read_one "$rf/name")
    rtype=$(read_one "$rf/type")
    soft=$(read_one "$rf/soft")
    hard=$(read_one "$rf/hard")
    rfs+=("$rf")
    note "rfkill ${rname:-?} (${rtype:-?}): soft=${soft:-?} hard=${hard:-?}"
    if [ "$soft" = "1" ] || [ "$hard" = "1" ]; then
      blocked="$blocked ${rname:-?}(${rtype:-?})"
    fi
  done
  if [ "${#rfs[@]}" -eq 0 ]; then
    warn "no rfkill devices registered"
  elif [ -n "$blocked" ]; then
    warn "rfkill blocked:$blocked"
  else
    pass "no rfkill blocks active"
  fi

  for rel in \
    ath12k/WCN7860/hw2.0/board.bin \
    ath12k/WCN7860/hw2.0/regdb.bin \
    ath12k/WCN7860/hw2.0/amss.bin \
    ath12k/WCN7860/hw2.0/aux_ucode.bin \
    ath12k/WCN7860/hw2.0/m3.bin \
    qca/brhbtfw20.tlv \
    qca/brhbtnv20.bin; do
    if ! fw_found "$rel"; then
      missing="$missing $rel"
    fi
  done
  if [ -n "$missing" ]; then
    warn "expected tail firmware not found under /lib/firmware or /usr/lib/firmware:$missing"
  else
    pass "expected Wi-Fi/Bluetooth firmware files present in firmware search path"
  fi

  for bt in /sys/class/bluetooth/hci*; do
    [ -e "$bt" ] || continue
    bts="$bts ${bt##*/}"
  done
  if [ -n "$bts" ]; then
    pass "Bluetooth HCI controller(s) present:$bts"
  else
    fail "no Bluetooth hci* device registered"
  fi
  if proc_running bluetoothd; then
    pass "bluetoothd is running"
  else
    warn "bluetoothd is not running (Bluetooth stack may be managed differently or not started)"
  fi

  wout=$(dm_lines 'ath12k|wcn7860|mac80211' 15)
  if [ -n "$wout" ]; then
    note "Wi-Fi kernel log lines (last 10):"
    printf '%s\n' "$wout" | head -n 10 | indent
  fi
  bout=$(dm_lines 'hci_qca|bluetooth|brhbtfw|brhbtnv' 15)
  if [ -n "$bout" ]; then
    note "Bluetooth kernel log lines (last 10):"
    printf '%s\n' "$bout" | head -n 10 | indent
  fi
  report_dm_errors "Wi-Fi errors" 'ath12k|wcn7860|mac80211'
  report_dm_errors "Bluetooth errors" 'hci_qca|bluetooth|brhbtfw|brhbtnv'
}

check_modem() {
  section "7. Modem"
  local rp n s found=0 missing="" rel procs="" f wwans="" mout
  local mm_list idx summary

  for rp in /sys/class/remoteproc/remoteproc*; do
    [ -d "$rp" ] || continue
    n=$(read_one "$rp/name")
    s=$(read_one "$rp/state")
    if [ "$n" = "modem" ]; then
      found=1
      if [ "$s" = "running" ]; then
        pass "modem remoteproc is running"
      else
        fail "modem remoteproc state is ${s:-?} (expected running)"
      fi
    fi
  done
  if [ "$found" -eq 0 ]; then
    fail "no modem remoteproc entry under /sys/class/remoteproc"
  fi

  for rel in \
    qcom/kaanapali/oneplus/infiniti/adsp.mdt \
    qcom/kaanapali/oneplus/infiniti/cdsp.mdt \
    qcom/kaanapali/oneplus/infiniti/modem.mdt \
    qcom/kaanapali/oneplus/infiniti/ipa_fws.mdt; do
    if ! fw_found "$rel"; then
      missing="$missing $rel"
    fi
  done
  if [ -n "$missing" ]; then
    warn "modem/DSP firmware not found in firmware search path:$missing (stock-firmware service may expose them at runtime)"
  else
    pass "required modem/DSP firmware files present"
  fi

  for f in /dev/wwan* /dev/cdc-wdm* /dev/qrtr*; do
    [ -e "$f" ] || continue
    wwans="$wwans ${f##*/}"
  done
  if [ -n "$wwans" ]; then
    note "modem device nodes present:$wwans"
  fi

  if have dmailctl; then
    dstatus=$(dmailctl status 2>/dev/null || true)
    if [ -z "$dstatus" ]; then
      warn "dmailctl status returned no output (dmail not on D-Bus, not started, or access denied)"
    else
      pass "dmailctl status succeeded"
      safe=$(printf '%s\n' "$dstatus" | grep -E '^(modem:|imei [12]:|sessions:|sim [12]:|network:|usage |operator:|roaming:|signal:)' | head -n 20 | redact || true)
      if [ -n "$safe" ]; then
        note "dmail status fields (identifiers omitted):"
        printf '%s\n' "$safe" | indent
      fi
      if printf '%s\n' "$dstatus" | grep -qE '^network: .*registered'; then
        pass "dmail reports a registered network"
      else
        warn "dmail does not report a registered network (SIM missing, PIN locked or not attached)"
      fi
    fi
  elif have mmcli; then
    mm_list=$(mmcli -L 2>/dev/null || true)
    if [ -z "$mm_list" ]; then
      warn "mmcli returned no output (ModemManager may be stopped or access denied)"
    elif ! printf '%s\n' "$mm_list" | grep -qE 'Modem/[0-9]+'; then
      warn "mmcli lists no modem (ModemManager running but no modem object)"
    else
      pass "ModemManager lists at least one modem"
      idx=$(printf '%s\n' "$mm_list" | grep -oE 'Modem/[0-9]+' | head -n 1 | cut -d/ -f2)
      summary=$(mmcli -m "$idx" 2>/dev/null \
        | grep -iE '(^|[[:space:]])(state|power state|signal quality|access technologies|registration|operator name|failed reason):' \
        | head -n 12 | redact || true)
      if [ -n "$summary" ]; then
        note "modem $idx selected fields (identifiers omitted):"
        printf '%s\n' "$summary" | indent
        if printf '%s\n' "$summary" | grep -qiE '(state|registration):.*(registered|home|roaming)'; then
          pass "modem reports a registered state"
        else
          warn "modem does not report a registered state (SIM missing, PIN locked or not attached)"
        fi
      else
        warn "could not parse safe fields from mmcli summary (format differs or access denied)"
      fi
    fi
  else
    skip "dmailctl/mmcli not installed; modem userland checks limited to processes/sysfs"
  fi

  if [ -e /dev/qcom_rmtfs_mem1 ]; then
    pass "qcom_rmtfs_mem1 is present"
  else
    note "qcom_rmtfs_mem1 is not present (rmtfs memory may be absent)"
  fi
  fm=/sys/devices/platform/project-info/feature_map
  if [ -e "$fm" ]; then
    if [ -r "$fm" ] && [ "$(tr -d '\0' < "$fm" 2>/dev/null | wc -c)" -gt 0 ]; then
      pass "project-info feature_map is populated"
    else
      warn "project-info feature_map is empty (modem may start without IMEI; check oplusreserve1/service)"
    fi
  else
    note "project-info feature_map attribute not present"
  fi

  for n in dmail rmtfs tqftpserv ModemManager; do
    if proc_running "$n"; then
      procs="$procs $n"
    fi
  done
  if [ -n "$procs" ]; then
    pass "modem-related process(es) running:$procs"
  else
    warn "neither dmail nor ModemManager is running"
  fi

  mout=$(dm_lines 'remoteproc|qcom_q6v5|\bmdt\b|modem|qrtr|\bipa\b' 20)
  if [ -n "$mout" ]; then
    note "modem kernel log lines (last 12):"
    printf '%s\n' "$mout" | head -n 12 | indent
  fi
  report_dm_errors "modem/DSP errors" 'remoteproc|qcom_q6v5|\bmdt\b|modem|qrtr|\bipa\b'
}

check_audio() {
  section "8. Audio"
  local cards s snd_dev="" aout aprocs="" aout2

  if [ -r /proc/asound/cards ]; then
    cards=$(grep -E '^ *[0-9]+ \[' /proc/asound/cards 2>/dev/null || true)
    if [ -n "$cards" ]; then
      pass "ALSA sound card(s) present"
      printf '%s\n' "$cards" | head -n 10 | indent
    else
      fail "no ALSA sound cards in /proc/asound/cards"
    fi
  else
    fail "/proc/asound/cards not readable"
  fi

  if [ -d /sys/class/sound ]; then
    note "sound class entries: $(ls -1 /sys/class/sound 2>/dev/null | head -n 20 | tr '\n' ' ')"
  fi
  for s in /dev/snd/*; do
    [ -e "$s" ] || continue
    snd_dev="$snd_dev ${s##*/}"
  done
  if [ -n "$snd_dev" ]; then
    pass "ALSA device nodes present:$snd_dev"
  else
    fail "no /dev/snd device nodes"
  fi

  if have aplay; then
    aout=$(aplay -l 2>/dev/null | head -n 15 || true)
    if [ -n "$aout" ]; then
      note "aplay -l:"
      printf '%s\n' "$aout" | indent
    else
      warn "aplay -l returned no playback devices"
    fi
  else
    skip "aplay not installed; playback device listing skipped"
  fi

  for s in pipewire wireplumber pipewire-pulse pulseaudio; do
    if proc_running "$s"; then
      aprocs="$aprocs $s"
    fi
  done
  if [ -n "$aprocs" ]; then
    pass "audio server process(es) running:$aprocs"
  else
    warn "no PipeWire/PulseAudio process detected"
  fi

  aout2=$(dm_lines 'wcd939|tfa9865|q6apm|AudioReach|snd_soc|asoc|qcom-snd|soundwire|\bswr\b' 20)
  if [ -n "$aout2" ]; then
    note "audio kernel log lines (last 12):"
    printf '%s\n' "$aout2" | head -n 12 | indent
  fi
  report_dm_errors "audio errors" 'wcd939|tfa9865|q6apm|AudioReach|snd_soc|asoc|qcom-snd|soundwire|\bswr\b'
}

check_cameras() {
  section "9. Cameras"
  local v vname vdir v4l_count=0 media="" name_file sen devdir
  local matched=0 sensors="" tools="" cout

  for v in /sys/class/video4linux/video*/name; do
    [ -r "$v" ] || continue
    v4l_count=$((v4l_count + 1))
    vdir=${v%/name}
    vname=$(read_one "$v")
    note "v4l2 ${vdir##*/}: ${vname:-?}"
  done
  if [ "$v4l_count" -gt 0 ]; then
    pass "$v4l_count V4L2 video device(s) registered"
  else
    fail "no V4L2 video devices (/sys/class/video4linux is empty)"
  fi

  for v in /dev/media*; do
    [ -e "$v" ] || continue
    media="$media ${v##*/}"
  done
  if [ -n "$media" ]; then
    note "media controller device(s) present:$media"
  fi

  for name_file in /sys/bus/i2c/devices/*/name; do
    [ -r "$name_file" ] || continue
    sen=$(read_one "$name_file")
    devdir=${name_file%/name}
    case "$sen" in
      *imx906*|*ov50d40*|*s5kjn5*|*imx709*|*ak7375*|*dw9719*|*at24*)
        matched=$((matched + 1))
        sensors="$sensors ${devdir##*/}($sen)"
        ;;
    esac
  done
  if [ "$matched" -gt 0 ]; then
    pass "$matched camera sensor/VCM/EEPROM device(s) present:$sensors"
  else
    warn "no camera sensor/VCM/EEPROM I2C device names matched (unprobed or on another bus)"
  fi

  for v in cam libcamera-still libcamera-hello libcamera-cam; do
    if have "$v"; then
      tools="$tools $v"
    fi
  done
  if [ -n "$tools" ]; then
    note "libcamera tool(s) available:$tools"
  else
    warn "no libcamera capture tool found; preview/capture test must be run per userland instructions"
  fi

  cout=$(dm_lines 'imx906|ov50d40|s5kjn5|imx709|ak7375|dw9719|camss|camcc|\bcci\b' 20)
  if [ -n "$cout" ]; then
    note "camera kernel log lines (last 12):"
    printf '%s\n' "$cout" | head -n 12 | indent
  fi
  report_dm_errors "camera errors" 'imx906|ov50d40|s5kjn5|imx709|ak7375|dw9719|camss|camcc|\bcci\b'
}

check_services() {
  section "10. Services / system"
  local svc load state failed active_list="" inactive_list="" procs=""
  local core core_found="" root_info ropts

  if have systemctl && [ -d /run/systemd/system ]; then
    failed=$(systemctl --failed --no-pager --plain 2>/dev/null \
      | grep -E '\.(service|socket|timer|mount|path|scope|target)\b' || true)
    if [ -n "$failed" ]; then
      fail "systemd reports failed units"
      printf '%s\n' "$failed" | head -n 15 | indent
    else
      pass "no failed systemd units"
    fi
    for svc in phonewave phonewave-boot denial hexagonrpcd steinerd dmail hapticd callaudio zram-swap ModemManager NetworkManager bluetooth wpa_supplicant iwd pipewire wireplumber sshd; do
      load=$(systemctl show -p LoadState --value "$svc.service" 2>/dev/null || true)
      load=${load#LoadState=}
      state=$(systemctl is-active "$svc.service" 2>/dev/null || true)
      if [ "$load" = "loaded" ]; then
        if [ "$state" = "active" ]; then
          active_list="$active_list $svc"
        else
          inactive_list="$inactive_list $svc(${state:-?})"
        fi
      fi
    done
    if [ -n "$active_list" ]; then
      note "active candidate services:$active_list"
    else
      warn "none of the candidate systemd services are active"
    fi
    if [ -n "$inactive_list" ]; then
      note "loaded but inactive candidate services:$inactive_list"
    fi
  else
    note "systemd is not the active service manager; skipping systemd unit checks"
  fi

  for svc in phonewave denial hexagonrpcd steinerd hapticd dmail callaudio bluetoothd ModemManager NetworkManager wpa_supplicant iwd pipewire wireplumber sshd; do
    if proc_running "$svc"; then
      procs="$procs $svc"
    fi
  done
  if [ -n "$procs" ]; then
    pass "key service processes running:$procs"
  else
    warn "no key Phonewave/Denial processes found by name"
  fi

  for core in phonewave denial; do
    case " $active_list $procs " in
      *" $core "*) core_found="$core_found $core" ;;
    esac
  done
  if [ -n "$core_found" ]; then
    pass "core Phonewave/Denial service detected:$core_found"
  else
    fail "no core Phonewave/Denial service detected (no active unit or running process)"
  fi

  if have findmnt; then
    root_info=$(findmnt -no FSTYPE,OPTIONS / 2>/dev/null || true)
    if [ -n "$root_info" ]; then
      ropts=${root_info#* }
      note "root filesystem: $root_info"
      case ",$ropts," in
        *,rw,*) pass "root filesystem is mounted read-write" ;;
        *) fail "root filesystem options do not include rw: $ropts" ;;
      esac
    else
      fail "could not read root filesystem mount info"
    fi
  else
    note "findmnt not installed; skipping root filesystem mount check"
  fi
}

check_suspend() {
  section "11. Suspend / s2idle"
  local mem_sleep state stats_dir succ failc k v wl wc sl

  mem_sleep=$(read_one /sys/power/mem_sleep)
  if [ -n "$mem_sleep" ]; then
    note "/sys/power/mem_sleep: $mem_sleep"
    case "$mem_sleep" in
      *"[s2idle]"*) pass "s2idle is the selected suspend mode" ;;
      *) warn "s2idle is not selected by default: $mem_sleep" ;;
    esac
  else
    warn "/sys/power/mem_sleep not readable"
  fi

  state=$(read_one /sys/power/state)
  if [ -n "$state" ]; then
    note "/sys/power/state: $state"
  fi

  stats_dir=""
  if [ -d /sys/power/suspend_stats ]; then
    stats_dir=/sys/power/suspend_stats
  fi
  if [ -n "$stats_dir" ] && [ -r "$stats_dir/success" ]; then
    succ=$(read_one "$stats_dir/success")
    failc=$(read_one "$stats_dir/fail")
    note "suspend_stats: success=${succ:-?} fail=${failc:-?}"
    if is_uint "$failc" && [ "$failc" -gt 0 ]; then
      fail "suspend failures recorded (fail=$failc)"
      for k in last_failed_dev last_failed_errno last_failed_step; do
        v=$(read_one "$stats_dir/$k")
        if [ -n "$v" ] && [ "$v" != "0" ]; then
          note "$k: $v"
        fi
      done
    elif is_uint "$succ" && [ "$succ" -gt 0 ]; then
      pass "suspend has succeeded $succ time(s) since boot"
    else
      warn "no suspend cycles recorded since boot (not yet verified; exercise suspend per checklist)"
    fi
  elif [ -r /sys/kernel/debug/suspend_stats ]; then
    note "debugfs suspend_stats:"
    head -n 12 /sys/kernel/debug/suspend_stats 2>/dev/null | indent
  else
    skip "suspend_stats not readable (kernel may require root/debugfs)"
  fi

  if [ -r /sys/power/wake_lock ]; then
    wl=$(read_one /sys/power/wake_lock)
    if [ -n "$wl" ]; then
      warn "active wake locks present: ${wl:0:300}"
    else
      pass "no active wake locks listed in /sys/power/wake_lock"
    fi
  else
    skip "/sys/power/wake_lock not readable"
  fi

  wc=$(read_one /sys/power/wakeup_count)
  if [ -n "$wc" ]; then
    note "/sys/power/wakeup_count: $wc"
  fi

  sl=$(dm_lines 'PM: suspend|PM: Some devices failed|suspend entry|suspend exit|s2idle|Freezing user space|resume from' 15)
  if [ -n "$sl" ]; then
    note "suspend/resume kernel log lines (last 10):"
    printf '%s\n' "$sl" | head -n 10 | indent
  fi
  report_dm_errors "suspend/resume errors" 'PM: suspend|PM: Some devices failed|suspend entry|suspend exit|s2idle|Freezing user space|resume from'
}

usage() {
  cat <<'EOF'
Usage: bringup-check.sh [-h|--help]

Read-only post-flash diagnostic for Denial Mobile / Perpetua on OnePlus 15 (PLK110).
Prints PASS/WARN/FAIL/SKIP lines per subsystem and a summary.

Exit status:
  0   no FAIL entries (WARN/SKIP allowed)
  2   at least one FAIL entry
  64  usage error

The script never writes to the system, never modifies sysfs/procfs, never loads
modules, never restarts services and never reboots. Serial numbers, MAC
addresses, IMEI/IMSI/ICCID and similar identifiers are not queried; displayed
log lines are redacted for MAC-like and 15-digit identifier strings.

For full kernel log and debugfs checks, run as root:
  sudo bash bringup-check.sh
EOF
}

main() {
  case "${1:-}" in
    "")
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'Unknown argument: %s\n\n' "$1" >&2
      usage >&2
      exit 64
      ;;
  esac

  if [ -d /sys/firmware/devicetree/base ]; then
    DT_ROOT="/sys/firmware/devicetree/base"
  elif [ -d /proc/device-tree ]; then
    DT_ROOT="/proc/device-tree"
  else
    DT_ROOT="/sys/firmware/devicetree/base"
  fi

  init_dmesg

  printf 'Denial Mobile / Perpetua post-flash bring-up check (PLK110 / infiniti)\n'
  printf 'Read-only diagnostic; no device state is modified.\n'
  printf 'Kernel: %s (%s)\n' "$(uname -r 2>/dev/null || true)" "$(uname -m 2>/dev/null || true)"
  printf 'Time: %s\n' "$(date -u '+%Y-%m-%d %H:%M:%S UTC' 2>/dev/null || true)"
  if [ -r /etc/os-release ]; then
    printf 'OS: %s\n' "$(grep -E '^PRETTY_NAME=' /etc/os-release 2>/dev/null | head -n 1 | cut -d= -f2- | tr -d '"')"
  fi
  printf 'Kernel log: %s\n' "${DMESG_SOURCE:-unavailable}"
  printf 'Legend: [PASS] expected state, [WARN] needs review, [FAIL] regression, [SKIP] not checked\n'

  check_boot
  check_kernel
  check_drm
  check_touch
  check_sensors
  check_wireless
  check_modem
  check_audio
  check_cameras
  check_services
  check_suspend

  printf '\n=== Summary ===\n'
  printf 'PASS=%d WARN=%d FAIL=%d SKIP=%d\n' "$count_pass" "$count_warn" "$count_fail" "$count_skip"
  if [ "$count_fail" -gt 0 ]; then
    printf 'Result: FAIL - %d issue(s) need investigation before marking modules verified.\n' "$count_fail"
    exit 2
  fi
  if [ "$count_warn" -gt 0 ]; then
    printf 'Result: PASS with %d warning(s); review warnings before marking modules verified.\n' "$count_warn"
  else
    printf 'Result: PASS\n'
  fi
  exit 0
}

main "$@"
