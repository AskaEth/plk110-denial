#!/usr/bin/env bash
# Repack an existing init_boot.img with scripts/initramfs-init-extroot, the
# early userspace variant for the external USB root experiment. The template's
# ramdisk binaries, header version/AVB salt and properties are preserved;
# only the /init script is replaced. Never talks to the device.
#
# Usage: build-init-boot-extroot.sh --template INIT_BOOT.img --output OUT.img
#                                   [--init FILE] [--android-gki PATH]
#                                   [--evidence DIR] [--template-sha256 HEX]
#
# Defaults:
#   INIT         $SCRIPT_DIR/initramfs-init-extroot
#   ANDROID_GKI  $ANDROID_GKI, else $KERNEL_SRC/devices/boot/android-gki
#
# Needs unpack_bootimg and avbtool in PATH (TOOLS_PATH), lz4, cpio, python3.
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: build-init-boot-extroot.sh --template INIT_BOOT.img --output OUT.img
                                  [--init FILE] [--android-gki PATH]
                                  [--evidence DIR] [--template-sha256 HEX]

Repack the template init_boot.img (e.g. the official Denial init_boot.img)
with scripts/initramfs-init-extroot as /init, keeping every other ramdisk
file and the template header/AVB properties. Does not access a device.
EOF
}

die() {
	echo "build-init-boot-extroot: $*" >&2
	exit 1
}

info() {
	echo "==> $*"
}

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
template=${INIT_BOOT_TEMPLATE:-}
output=
init_file=$SCRIPT_DIR/initramfs-init-extroot
android_gki=${ANDROID_GKI:-}
evidence=
template_sha256=${TEMPLATE_SHA256:-}
while [ "$#" -gt 0 ]; do
	case "$1" in
	--template)
		[ "$#" -ge 2 ] || die "--template requires a file"
		template=$2
		shift 2
		;;
	--output)
		[ "$#" -ge 2 ] || die "--output requires a file"
		output=$2
		shift 2
		;;
	--init)
		[ "$#" -ge 2 ] || die "--init requires a file"
		init_file=$2
		shift 2
		;;
	--android-gki)
		[ "$#" -ge 2 ] || die "--android-gki requires a file"
		android_gki=$2
		shift 2
		;;
	--evidence)
		[ "$#" -ge 2 ] || die "--evidence requires a directory"
		evidence=$2
		shift 2
		;;
	--template-sha256)
		[ "$#" -ge 2 ] || die "--template-sha256 requires a value"
		template_sha256=$2
		shift 2
		;;
	-h|--help)
		usage
		exit 0
		;;
	*)
		die "unknown option: $1 (try --help)"
		;;
	esac
done

[ -n "$template" ] || die "--template INIT_BOOT.img is required"
[ -n "$output" ] || die "--output OUT.img is required"
[ -f "$template" ] && [ -r "$template" ] || die "template not found or unreadable: $template"
[ -f "$init_file" ] && [ -r "$init_file" ] || die "init script not found or unreadable: $init_file"
if [ -z "$android_gki" ] && [ -n "${KERNEL_SRC:-}" ]; then
	android_gki=$KERNEL_SRC/devices/boot/android-gki
fi
[ -n "$android_gki" ] && [ -x "$android_gki" ] ||
	die "android-gki not found or not executable: ${android_gki:-unset} (set ANDROID_GKI or --android-gki)"
for tool in unpack_bootimg avbtool lz4 cpio python3; do
	command -v "$tool" >/dev/null 2>&1 || die "required tool not found in PATH: $tool (set TOOLS_PATH)"
done

if [ -n "$template_sha256" ]; then
	actual=$(sha256sum "$template" | cut -d' ' -f1)
	[ "$actual" = "$template_sha256" ] ||
		die "template SHA-256 mismatch: got $actual, expected $template_sha256"
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/init-boot-extroot.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/unpacked" "$work/orig-root"

info "Unpacking template init_boot: $template"
unpack_bootimg --boot_img "$template" --out "$work/unpacked" > "$work/template-header.txt"
[ -s "$work/unpacked/ramdisk" ] || die "template has no ramdisk: $template"
lz4 -dc "$work/unpacked/ramdisk" > "$work/ramdisk.cpio"
(cd "$work/orig-root" && cpio -idm --quiet < "$work/ramdisk.cpio")
cp -a "$work/orig-root" "$work/root"
[ -f "$work/root/init" ] || die "template ramdisk has no /init"

orig_init_sha=$(sha256sum "$work/orig-root/init" | cut -d' ' -f1)
patched_init_sha=$(sha256sum "$init_file" | cut -d' ' -f1)
install -m 755 "$init_file" "$work/root/init"
# Normalize ramdisk entry timestamps so the repacked image is reproducible.
find "$work/root" -exec touch -h -d @0 {} +

info "Packing patched ramdisk"
(cd "$work/root" && find . | LC_ALL=C sort |
	cpio -o -H newc -R 0:0 --reproducible --quiet) > "$work/ramdisk.cpio"
lz4 -q -l -12 --favor-decSpeed "$work/ramdisk.cpio" "$work/ramdisk.cpio.lz4"

extra=()
if [ -n "$evidence" ]; then
	mkdir -p "$evidence"
	extra=("$evidence")
fi
info "Writing init_boot image with android-gki"
"$android_gki" init_boot "$template" "$work/ramdisk.cpio.lz4" "$work/init_boot.img" "${extra[@]}"

info "Verifying packed image"
avbtool verify_image --image "$work/init_boot.img" > "$work/verify.txt"
mkdir -p "$work/verify-unpacked" "$work/verify-root"
unpack_bootimg --boot_img "$work/init_boot.img" --out "$work/verify-unpacked" > "$work/verify-header.txt"
cmp -s "$work/verify-unpacked/ramdisk" "$work/ramdisk.cpio.lz4" ||
	die "unpacked ramdisk differs from the packed ramdisk"
lz4 -dc "$work/verify-unpacked/ramdisk" > "$work/verify.cpio"
(cd "$work/verify-root" && cpio -idm --quiet < "$work/verify.cpio")
cmp -s "$work/verify-root/init" "$init_file" ||
	die "packed /init differs from $init_file"
cmp -s "$work/verify-root/init" "$work/orig-root/init" &&
	die "packed /init is unchanged from the template"

changed=$(cd "$work/orig-root" && find . | LC_ALL=C sort | while read -r f; do
	[ -f "$f" ] || continue
	cmp -s "$f" "$work/root/$f" || printf '%s\n' "$f"
done)
[ "$changed" = "./init" ] || die "unexpected changed ramdisk files: ${changed:-none}"

mkdir -p "$(dirname -- "$output")"
install -m 644 "$work/init_boot.img" "$output"
out_sha=$(sha256sum "$output" | cut -d' ' -f1)
tpl_sha=$(sha256sum "$template" | cut -d' ' -f1)

if [ -n "$evidence" ]; then
	cp -f "$work/verify.txt" "$evidence/init_boot-verify.txt"
	cp -f "$work/verify-header.txt" "$evidence/init_boot-header.txt"
	cp -f "$work/template-header.txt" "$evidence/template-header.txt"
	cp -f "$work/ramdisk.cpio.lz4" "$evidence/init-boot-ramdisk.lz4"
	{
		echo "template: $template"
		echo "template_sha256: $tpl_sha"
		echo "template_init_sha256: $orig_init_sha"
		echo "init_source: $init_file"
		echo "init_sha256: $patched_init_sha"
		echo "output: $output"
		echo "output_sha256: $out_sha"
		echo "output_size: $(stat -c %s "$output")"
		echo "changed_ramdisk_files: $changed"
	} > "$evidence/init-boot-extroot.txt"
	out_abs=$(cd "$(dirname -- "$output")" && pwd)/$(basename -- "$output")
	ev_abs=$(cd "$evidence" && pwd)
	rel=$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$out_abs" "$ev_abs")
	printf '%s  %s\n' "$out_sha" "$rel" > "$evidence/SHA256SUMS"
fi

printf '%s  %s\n' "$out_sha" "$output"
