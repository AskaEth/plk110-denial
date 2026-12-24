#!/usr/bin/env bash
# Build a Denial Mobile boot.img for OnePlus 15 (PLK110 / infiniti).
#
# Packages an already-built linux-perpetua Image, stripped kernel modules, the
# device boot-tail files and the private firmware overrides into an Android GKI
# boot image, using the phone's own stock boot.img as header/AVB template, then
# verifies the result statically. This script never talks to the device.
#
# All local paths come from environment variables (see docs/BUILDING.md):
#   WORKDIR, DEVICE, KERNEL_SRC, BUILD_DIR, PHONEWAVE_DIR, VAULT_DIR,
#   STOCK_BOOT, STOCK_BOOT_SHA256, OUTPUT_DIR, FIRMWARE_TAIL_DIR,
#   STOCK_FIRMWARE_SHA256, TAIL_DIR, BOOT_TAIL, ANDROID_GKI,
#   TOOLCHAIN_PATH, TOOLS_PATH, BUILD_KERNEL, ARCH, LLVM
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: build-boot-local.sh [--build-kernel] [--output DIR] [OUTPUT_DIR]

Build a Denial Mobile boot.img for OnePlus 15 (PLK110 / infiniti) from a
linux-perpetua build tree and a private vault. See docs/BUILDING.md for the
full prerequisite list and vault layout.

Options:
  --build-kernel    Run devices/config and `make Image modules` in BUILD_DIR
                    before packaging (same as BUILD_KERNEL=1).
  --output DIR      Write release output to DIR (same as OUTPUT_DIR or the
                    single positional OUTPUT_DIR).
  -h, --help        Show this help.

Environment variables and defaults (WORKDIR defaults to the current directory):
  DEVICE                  infiniti
  KERNEL_SRC              $WORKDIR/linux-perpetua
  BUILD_DIR               $WORKDIR/build-$DEVICE
  PHONEWAVE_DIR           $WORKDIR/phonewave
  VAULT_DIR               $WORKDIR/vault/$DEVICE
  STOCK_BOOT              $VAULT_DIR/stock/boot.img
  STOCK_BOOT_SHA256       unset (optional expected SHA-256 of STOCK_BOOT)
  OUTPUT_DIR              $WORKDIR/releases/local-$DEVICE
  FIRMWARE_TAIL_DIR       $VAULT_DIR/firmware/tail
  STOCK_FIRMWARE_SHA256   $VAULT_DIR/stock-firmware.sha256
  TAIL_DIR                $PHONEWAVE_DIR/devices/$DEVICE/boot/tail
  BOOT_TAIL               $PHONEWAVE_DIR/image/boot-tail
  ANDROID_GKI             $KERNEL_SRC/devices/boot/android-gki
  TOOLCHAIN_PATH          unset (colon-separated dirs prepended to PATH)
  TOOLS_PATH              unset (colon-separated dirs prepended to PATH)
  BUILD_KERNEL            0 (set to 1 to configure and build the kernel)
  ARCH                    arm64
  LLVM                    1
EOF
}

die() {
	echo "build-boot-local: $*" >&2
	exit 1
}

info() {
	echo "==> $*"
}

build_kernel=${BUILD_KERNEL:-0}
output_override=
while [ "$#" -gt 0 ]; do
	case "$1" in
	-h|--help)
		usage
		exit 0
		;;
	--build-kernel)
		build_kernel=1
		shift
		;;
	--output)
		[ "$#" -ge 2 ] || die "--output requires a directory"
		output_override=$2
		shift 2
		;;
	-*)
		die "unknown option: $1 (try --help)"
		;;
	*)
		[ -z "$output_override" ] || die "unexpected argument: $1"
		output_override=$1
		shift
		;;
	esac
done

WORKDIR=${WORKDIR:-$PWD}
DEVICE=${DEVICE:-infiniti}
KERNEL_SRC=${KERNEL_SRC:-$WORKDIR/linux-perpetua}
BUILD_DIR=${BUILD_DIR:-$WORKDIR/build-$DEVICE}
PHONEWAVE_DIR=${PHONEWAVE_DIR:-$WORKDIR/phonewave}
VAULT_DIR=${VAULT_DIR:-$WORKDIR/vault/$DEVICE}
STOCK_BOOT=${STOCK_BOOT:-$VAULT_DIR/stock/boot.img}
OUTPUT_DIR=${output_override:-${OUTPUT_DIR:-$WORKDIR/releases/local-$DEVICE}}
FIRMWARE_TAIL_DIR=${FIRMWARE_TAIL_DIR:-$VAULT_DIR/firmware/tail}
STOCK_FIRMWARE_SHA256=${STOCK_FIRMWARE_SHA256:-$VAULT_DIR/stock-firmware.sha256}
TAIL_DIR=${TAIL_DIR:-$PHONEWAVE_DIR/devices/$DEVICE/boot/tail}
BOOT_TAIL=${BOOT_TAIL:-$PHONEWAVE_DIR/image/boot-tail}
ANDROID_GKI=${ANDROID_GKI:-$KERNEL_SRC/devices/boot/android-gki}
ARCH=${ARCH:-arm64}
LLVM=${LLVM:-1}

if [ -n "${TOOLCHAIN_PATH:-}" ]; then
	PATH=$TOOLCHAIN_PATH:$PATH
fi
if [ -n "${TOOLS_PATH:-}" ]; then
	PATH=$TOOLS_PATH:$PATH
fi
export PATH

case "$OUTPUT_DIR" in
/|"")
	die "refusing to use OUTPUT_DIR=$OUTPUT_DIR"
	;;
esac

[ -d "$KERNEL_SRC" ] || die "kernel source not found: $KERNEL_SRC"
[ -d "$BUILD_DIR" ] || die "kernel build dir not found: $BUILD_DIR"
[ -d "$PHONEWAVE_DIR" ] || die "phonewave checkout not found: $PHONEWAVE_DIR"
[ -d "$TAIL_DIR" ] || die "device boot-tail dir not found: $TAIL_DIR"
[ -x "$BOOT_TAIL" ] || die "boot-tail helper not executable: $BOOT_TAIL"
[ -x "$ANDROID_GKI" ] || die "android-gki helper not executable: $ANDROID_GKI"
[ -f "$STOCK_BOOT" ] || die "stock boot template not found: $STOCK_BOOT"
[ -d "$FIRMWARE_TAIL_DIR" ] || die "private firmware tail dir not found: $FIRMWARE_TAIL_DIR"
[ -f "$FIRMWARE_TAIL_DIR/SHA256SUMS" ] || die "firmware checksum list not found: $FIRMWARE_TAIL_DIR/SHA256SUMS"

for tool in make python3 sha256sum avbtool unpack_bootimg mkfs.erofs; do
	command -v "$tool" >/dev/null 2>&1 || die "required tool not found in PATH: $tool (set TOOLCHAIN_PATH/TOOLS_PATH or install it)"
done

if [ "$build_kernel" = 1 ]; then
	for tool in clang ld.lld; do
		command -v "$tool" >/dev/null 2>&1 || die "kernel build tool not found in PATH: $tool"
	done
fi

if [ -n "${STOCK_BOOT_SHA256:-}" ]; then
	info "Verifying stock boot template SHA-256"
	printf '%s  %s\n' "$STOCK_BOOT_SHA256" "$STOCK_BOOT" | sha256sum -c --quiet - ||
		die "stock boot template does not match STOCK_BOOT_SHA256"
fi

info "Verifying private firmware tail checksums"
(
	cd "$FIRMWARE_TAIL_DIR"
	# Do not verify SHA256SUMS against itself if it carries a self entry.
	awk '$2 != "SHA256SUMS" && $2 != "./SHA256SUMS"' SHA256SUMS | sha256sum -c --quiet -
) || die "firmware tail checksum verification failed"

if [ "$build_kernel" = 1 ]; then
	info "Configuring kernel for $DEVICE in $BUILD_DIR"
	(
		cd "$KERNEL_SRC"
		ARCH="$ARCH" LLVM="$LLVM" devices/config "$DEVICE" "$BUILD_DIR"
	)
	info "Building kernel Image and modules"
	make -C "$KERNEL_SRC" ARCH="$ARCH" LLVM="$LLVM" O="$BUILD_DIR" Image modules
fi

for f in "arch/$ARCH/boot/Image" .config System.map include/config/kernel.release; do
	[ -f "$BUILD_DIR/$f" ] || die "missing build artifact: $BUILD_DIR/$f (build the kernel first or use --build-kernel)"
done

release=$(cat "$BUILD_DIR/include/config/kernel.release")
[ -n "$release" ] || die "empty kernel release from $BUILD_DIR/include/config/kernel.release"
info "Kernel release: $release ($DEVICE)"

rm -rf "$OUTPUT_DIR/artifacts" "$OUTPUT_DIR/modules-root" "$OUTPUT_DIR/evidence"
mkdir -p "$OUTPUT_DIR/artifacts" "$OUTPUT_DIR/modules-root" "$OUTPUT_DIR/evidence"

cp -f "$BUILD_DIR/arch/$ARCH/boot/Image" "$OUTPUT_DIR/artifacts/Image"
cp -f "$BUILD_DIR/.config" "$OUTPUT_DIR/artifacts/kernel.config"
cp -f "$BUILD_DIR/System.map" "$OUTPUT_DIR/artifacts/System.map"
if [ -f "$BUILD_DIR/Module.symvers" ]; then
	cp -f "$BUILD_DIR/Module.symvers" "$OUTPUT_DIR/artifacts/Module.symvers"
fi

python3 - "$OUTPUT_DIR/manifest.json" "$release" "$DEVICE" <<'PY'
import json
import sys

with open(sys.argv[1], "w") as f:
    json.dump({"release": sys.argv[2], "device": sys.argv[3]}, f)
PY

info "Installing stripped modules (INSTALL_MOD_STRIP=1)"
make -s -C "$KERNEL_SRC" ARCH="$ARCH" LLVM="$LLVM" O="$BUILD_DIR" \
	INSTALL_MOD_PATH="$OUTPUT_DIR/modules-root" INSTALL_MOD_STRIP=1 modules_install
[ -d "$OUTPUT_DIR/modules-root/lib/modules/$release" ] ||
	die "modules_install did not create $OUTPUT_DIR/modules-root/lib/modules/$release"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/device/firmware"
cp -a "$TAIL_DIR/." "$stage/device/"
cp -a "$FIRMWARE_TAIL_DIR/." "$stage/device/firmware/"
rm -f "$stage/device/firmware/SHA256SUMS"
if [ -f "$STOCK_FIRMWARE_SHA256" ]; then
	cp -f "$STOCK_FIRMWARE_SHA256" "$stage/device/stock-firmware.sha256"
fi

info "Packing boot tail (erofs)"
"$BOOT_TAIL" "$OUTPUT_DIR" "$stage/device" "$OUTPUT_DIR/tail.erofs"
[ -s "$OUTPUT_DIR/tail.erofs" ] || die "boot-tail produced an empty image"

info "Packing GKI boot image from stock template"
"$ANDROID_GKI" boot "$STOCK_BOOT" "$OUTPUT_DIR/artifacts/Image" "$OUTPUT_DIR/boot.img" \
	"$OUTPUT_DIR/evidence" --tail "$OUTPUT_DIR/tail.erofs"
[ -f "$OUTPUT_DIR/boot.img" ] || die "boot.img was not created"

info "Running static verification"
stock_size=$(stat -c %s "$STOCK_BOOT")
boot_size=$(stat -c %s "$OUTPUT_DIR/boot.img")
[ "$stock_size" = "$boot_size" ] ||
	die "boot.img size ($boot_size) differs from stock template partition size ($stock_size)"

avbtool verify_image --image "$OUTPUT_DIR/boot.img" > "$OUTPUT_DIR/evidence/boot.img-verify.txt"
rm -rf "$OUTPUT_DIR/evidence/verify-unpacked"
unpack_bootimg --boot_img "$OUTPUT_DIR/boot.img" --out "$OUTPUT_DIR/evidence/verify-unpacked" \
	> "$OUTPUT_DIR/evidence/verify-header.txt"
cmp -s "$OUTPUT_DIR/evidence/verify-unpacked/kernel" "$OUTPUT_DIR/artifacts/Image" ||
	die "unpacked kernel differs from artifacts/Image"

python3 - "$OUTPUT_DIR/boot.img" "$OUTPUT_DIR/tail.erofs" <<'PY'
import struct
import sys

PAGE = 4096
image = open(sys.argv[1], "rb").read()
tail = open(sys.argv[2], "rb").read()
kernel_size, ramdisk_size = struct.unpack_from("<II", image, 8)
align = lambda size: (size + PAGE - 1) & ~(PAGE - 1)
start = PAGE + align(kernel_size) + align(ramdisk_size)
if len(tail) % PAGE:
    raise SystemExit("tail.erofs is not a whole number of pages")
if image[start:start + len(tail)] != tail:
    raise SystemExit("tail.erofs not found at the expected offset in boot.img")
print(f"tail.erofs verified: {len(tail)} bytes at offset {start}")
PY

(
	cd "$OUTPUT_DIR"
	sha256sum artifacts/Image artifacts/kernel.config tail.erofs boot.img > SHA256SUMS
)

info "Done"
ls -lh "$OUTPUT_DIR/boot.img" "$OUTPUT_DIR/tail.erofs"
echo "boot.img:  $OUTPUT_DIR/boot.img"
echo "tail:      $OUTPUT_DIR/tail.erofs"
echo "evidence:  $OUTPUT_DIR/evidence"
echo "checksums: $OUTPUT_DIR/SHA256SUMS"
