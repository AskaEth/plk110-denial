#!/bin/sh
# Install or remove the external-SSD extroot userspace workaround files on a
# mounted Denial root filesystem. POSIX sh; never touches a running host root.
set -eu

PROG=$(basename "$0")
SRC=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

usage() {
  cat <<EOF
Usage: $PROG [OPTIONS] TARGET_ROOTFS

Copy the extroot userspace files into TARGET_ROOTFS (the mounted root of the
external-SSD Denial root filesystem) and create the systemd links/masks.

Options:
  --dry-run        Print actions without modifying TARGET_ROOTFS (no root needed)
  --uninstall      Remove the installed files and links/masks from TARGET_ROOTFS
  --standard-udev  Install the audio-codec modprobe blacklist + udev rule and
                   unmask standard systemd-udev-trigger instead of the custom
                   probe/heartbeat mode (default: custom probe)
  --chown          Set TARGET_ROOTFS itself to root:0 (uid 0 / gid 0)
  -h, --help       Show this help

TARGET_ROOTFS must be an existing directory, not '/'.
EOF
}

die() { echo "$PROG: error: $*" >&2; exit 1; }
info() { echo "$PROG: $*"; }

DRY_RUN=0
UNINSTALL=0
DO_CHOWN=0
STANDARD_UDEV=0
TARGET=

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --standard-udev) STANDARD_UDEV=1 ;;
    --chown) DO_CHOWN=1 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    -*) usage >&2; die "unknown option: $1" ;;
    *) break ;;
  esac
  shift
done

[ $# -eq 1 ] || { usage >&2; die "expected exactly one TARGET_ROOTFS argument"; }
TARGET=$1

[ -d "$TARGET" ] || die "target is not a directory: $TARGET"
abs=$(CDPATH= cd -- "$TARGET" && pwd)
[ "$abs" != "/" ] || die "refusing to modify /; pass the mounted rootfs path"

if [ "$DRY_RUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
  die "must be run as root (or use --dry-run)"
fi

# Strip trailing slashes from TARGET for clean path joins.
T="${TARGET%/}"
[ -n "$T" ] || T=/

run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] $*"
  else
    "$@"
  fi
}

# Install one file with the given mode and owner root:0.
put_file() {
  src="$1" dst="$2" mode="$3"
  run mkdir -p "$(dirname "$dst")"
  info "install $dst (mode $mode, root:0)"
  run cp "$src" "$dst"
  run chmod "$mode" "$dst"
  if [ "$DRY_RUN" -eq 0 ]; then
    chown 0:0 "$dst"
  fi
}

# Create/refresh a symlink under the target root.
put_link() {
  link="$1" dest="$2"
  run mkdir -p "$(dirname "$link")"
  info "symlink $link -> $dest"
  run rm -f "$link"
  run ln -s "$dest" "$link"
}

# Remove a path if present.
drop_path() {
  p="$1"
  if [ -e "$p" ] || [ -L "$p" ]; then
    info "remove $p"
    run rm -f "$p"
  fi
}

SYS_ETC="$T/etc/systemd/system"
SYS_USR="$T/usr/lib/systemd/system"
MODPROBE_CONF="$T/etc/modprobe.d/denial-extroot-audio-codec.conf"
UDEV_RULE="$T/etc/udev/rules.d/60-denial-extroot-audio-codec.rules"

if [ "$UNINSTALL" -eq 0 ] && [ "$STANDARD_UDEV" -eq 0 ]; then
  put_file "$SRC/usr/local/sbin/extroot-heartbeat.sh" "$T/usr/local/sbin/extroot-heartbeat.sh" 0755
  put_file "$SRC/usr/local/sbin/extroot-udev-probe.sh" "$T/usr/local/sbin/extroot-udev-probe.sh" 0755
  put_file "$SRC/usr/lib/systemd/system/extroot-heartbeat.service" "$SYS_USR/extroot-heartbeat.service" 0644

  put_link "$SYS_ETC/systemd-udev-trigger.service" /dev/null
  put_link "$SYS_ETC/sysinit.target.wants/extroot-heartbeat.service" /usr/lib/systemd/system/extroot-heartbeat.service

  drop_path "$MODPROBE_CONF"
  drop_path "$UDEV_RULE"
elif [ "$UNINSTALL" -eq 0 ]; then
  put_file "$SRC/etc/modprobe.d/denial-extroot-audio-codec.conf" "$MODPROBE_CONF" 0644
  put_file "$SRC/etc/udev/rules.d/60-denial-extroot-audio-codec.rules" "$UDEV_RULE" 0644

  drop_path "$T/usr/local/sbin/extroot-heartbeat.sh"
  drop_path "$T/usr/local/sbin/extroot-udev-probe.sh"
  drop_path "$SYS_USR/extroot-heartbeat.service"
  drop_path "$SYS_ETC/sysinit.target.wants/extroot-heartbeat.service"
  drop_path "$SYS_ETC/systemd-udev-trigger.service"
else
  drop_path "$T/usr/local/sbin/extroot-heartbeat.sh"
  drop_path "$T/usr/local/sbin/extroot-udev-probe.sh"
  drop_path "$SYS_USR/extroot-heartbeat.service"
  drop_path "$SYS_ETC/sysinit.target.wants/extroot-heartbeat.service"
  drop_path "$SYS_ETC/systemd-udev-trigger.service"
  drop_path "$MODPROBE_CONF"
  drop_path "$UDEV_RULE"
  info "removed extroot-udev files and links (systemd-udev-trigger unmasked)"
fi

# Remove stale extroot-debug-capture links/units left by earlier debug setups.
for p in "$SYS_ETC"/extroot-debug-capture.service \
         "$SYS_ETC"/*.wants/extroot-debug-capture.service \
         "$SYS_ETC"/*.requires/extroot-debug-capture.service; do
  [ -e "$p" ] || [ -L "$p" ] || continue
  case "$p" in
    *'*'*) continue ;;
  esac
  drop_path "$p"
done

# The rootfs root directory must be owned by root:0 (uid 0, gid 0).
if [ "$DRY_RUN" -eq 0 ]; then
  owner=$(ls -ldn "$T" 2>/dev/null | awk '{print $3":"$4}')
else
  owner=$(ls -ldn "$T" 2>/dev/null | awk '{print $3":"$4}')
fi
if [ "$owner" != "0:0" ]; then
  if [ "$DO_CHOWN" -eq 1 ]; then
    info "chown $T -> root:0 (was $owner)"
    run chown 0:0 "$T"
  else
    echo "$PROG: warning: $T is owned by $owner, expected root:0 (0:0); rerun with --chown to fix" >&2
  fi
fi

if [ "$DRY_RUN" -eq 0 ]; then
  info "done on $T ($([ "$UNINSTALL" -eq 1 ] && echo uninstall || echo install))"
else
  info "dry-run complete; no files were changed"
fi
