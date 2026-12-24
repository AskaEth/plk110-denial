#!/usr/bin/env bash
# Build Denial Mobile boot images (daily + debug) for OnePlus 15 (PLK110 / infiniti).
#
# Packages an already-built linux-perpetua Image, stripped kernel modules, the
# device boot-tail files and the private firmware overrides into Android GKI
# boot images, using the phone's own stock boot.img as header/AVB template, then
# verifies each result statically. This script never talks to the device.
#
# By default it builds BOTH variants:
#   daily  normal configuration, output boot-daily.img
#   debug  daily configuration + scripts/infiniti-debug.config, output boot-debug.img
#
# All local paths come from environment variables (see docs/BUILDING.md):
#   WORKDIR, DEVICE, VARIANT(S), KERNEL_SRC, BUILD_DIR, DEBUG_BUILD_DIR,
#   DEBUG_CONFIG, PHONEWAVE_DIR, VAULT_DIR, STOCK_BOOT, STOCK_BOOT_SHA256,
#   OUTPUT_DIR, FIRMWARE_TAIL_DIR, STOCK_FIRMWARE_SHA256, TAIL_DIR, BOOT_TAIL,
#   ANDROID_GKI, TOOLCHAIN_PATH, TOOLS_PATH, BUILD_KERNEL, JOBS, ARCH, LLVM
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: build-boot-local.sh [--build-kernel] [--variant LIST] [--output DIR] [OUTPUT_DIR]

Build Denial Mobile boot images for OnePlus 15 (PLK110 / infiniti) from a
linux-perpetua build tree and a private vault. By default two variants are
built and written to OUTPUT_DIR:

  boot-daily.img   normal configuration (daily use)
  boot-debug.img   daily configuration + scripts/infiniti-debug.config

Options:
  --build-kernel    Run devices/config and `make Image modules` for the
                    selected variant(s) before packaging (same as BUILD_KERNEL=1).
  --variant LIST    Comma/space-separated variants: daily, debug, or both
                    (default: "daily debug").
  --output DIR      Write release output to DIR (same as OUTPUT_DIR or the
                    single positional OUTPUT_DIR).
  -h, --help        Show this help.

Environment variables and defaults (WORKDIR defaults to the current directory):
  DEVICE                  infiniti
  VARIANTS                "daily debug"
  KERNEL_SRC              $WORKDIR/linux-perpetua
  BUILD_DIR               $WORKDIR/build-$DEVICE
  DEBUG_BUILD_DIR         $WORKDIR/build-$DEVICE-debug
  DEBUG_CONFIG            $SCRIPT_DIR/infiniti-debug.config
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
  BUILD_KERNEL            0 (set to 1 to configure and build kernel(s))
  JOBS                    nproc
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
variants_arg=${VARIANTS:-"daily debug"}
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
	--variant)
		[ "$#" -ge 2 ] || die "--variant requires a list"
		variants_arg=$2
		shift 2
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

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
WORKDIR=${WORKDIR:-$PWD}
DEVICE=${DEVICE:-infiniti}
KERNEL_SRC=${KERNEL_SRC:-$WORKDIR/linux-perpetua}
BUILD_DIR=${BUILD_DIR:-$WORKDIR/build-$DEVICE}
DEBUG_BUILD_DIR=${DEBUG_BUILD_DIR:-$WORKDIR/build-$DEVICE-debug}
DEBUG_CONFIG=${DEBUG_CONFIG:-$SCRIPT_DIR/infiniti-debug.config}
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
JOBS=${JOBS:-$(nproc 2>/dev/null || echo 1)}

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

# Parse variants: accepts comma and/or whitespace separated list.
variants=()
for word in ${variants_arg//,/ }; do
	case "$word" in
	daily|debug)
		variants+=("$word")
		;;
	both)
		variants+=("daily" "debug")
		;;
	*)
		die "unknown variant '$word' (expected daily, debug, or both)"
		;;
	esac
done
[ "${#variants[@]}" -gt 0 ] || die "no variants selected"
if [[ " ${variants[*]} " == *" debug "* ]] && [ ! -f "$DEBUG_CONFIG" ]; then
	die "debug variant selected but DEBUG_CONFIG not found: $DEBUG_CONFIG"
fi

[ -d "$KERNEL_SRC" ] || die "kernel source not found: $KERNEL_SRC"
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

build_variant() {
	local variant=$1
	local build_dir=$2
	local out="$OUTPUT_DIR/$variant"

	if [ "$build_kernel" = 1 ]; then
		info "Configuring kernel ($variant) in $build_dir"
		(
			cd "$KERNEL_SRC"
			ARCH="$ARCH" LLVM="$LLVM" devices/config "$DEVICE" "$build_dir"
		)
		if [ "$variant" = debug ]; then
			info "Merging debug kernel config fragment: $DEBUG_CONFIG"
			(
				cd "$KERNEL_SRC"
				ARCH="$ARCH" LLVM="$LLVM" scripts/kconfig/merge_config.sh -Q \
					-O "$build_dir" "$build_dir/.config" "$DEBUG_CONFIG" \
					> "$build_dir/debug-config.log"
			) || die "failed to merge debug config fragment (see $build_dir/debug-config.log)"
			make -s -C "$KERNEL_SRC" ARCH="$ARCH" LLVM="$LLVM" O="$build_dir" olddefconfig
		fi
		info "Building kernel Image and modules ($variant, -j$JOBS)"
		make -C "$KERNEL_SRC" -j"$JOBS" ARCH="$ARCH" LLVM="$LLVM" O="$build_dir" Image modules
	fi

	[ -d "$build_dir" ] || die "kernel build dir not found for $variant: $build_dir"
	for f in "arch/$ARCH/boot/Image" .config System.map include/config/kernel.release; do
		[ -f "$build_dir/$f" ] || die "missing build artifact ($variant): $build_dir/$f (build the kernel first or use --build-kernel)"
	done

	local release
	release=$(cat "$build_dir/include/config/kernel.release")
	[ -n "$release" ] || die "empty kernel release from $build_dir/include/config/kernel.release"
	info "Kernel release: $release ($DEVICE/$variant)"

	rm -rf "$out/artifacts" "$out/modules-root" "$out/evidence"
	mkdir -p "$out/artifacts" "$out/modules-root" "$out/evidence"

	cp -f "$build_dir/arch/$ARCH/boot/Image" "$out/artifacts/Image"
	cp -f "$build_dir/.config" "$out/artifacts/kernel.config"
	cp -f "$build_dir/System.map" "$out/artifacts/System.map"
	if [ -f "$build_dir/Module.symvers" ]; then
		cp -f "$build_dir/Module.symvers" "$out/artifacts/Module.symvers"
	fi

	python3 - "$out/manifest.json" "$release" "$DEVICE" "$variant" <<'PY'
import json
import sys

with open(sys.argv[1], "w") as f:
    json.dump({"release": sys.argv[2], "device": sys.argv[3], "variant": sys.argv[4]}, f)
PY

	info "Installing stripped modules ($variant, INSTALL_MOD_STRIP=1)"
	make -s -C "$KERNEL_SRC" ARCH="$ARCH" LLVM="$LLVM" O="$build_dir" \
		INSTALL_MOD_PATH="$out/modules-root" INSTALL_MOD_STRIP=1 modules_install
	[ -d "$out/modules-root/lib/modules/$release" ] ||
		die "modules_install did not create $out/modules-root/lib/modules/$release"

	local stage
	stage=$(mktemp -d)
	mkdir -p "$stage/device/firmware"
	cp -a "$TAIL_DIR/." "$stage/device/"
	cp -a "$FIRMWARE_TAIL_DIR/." "$stage/device/firmware/"
	rm -f "$stage/device/firmware/SHA256SUMS"
	if [ -f "$STOCK_FIRMWARE_SHA256" ]; then
		cp -f "$STOCK_FIRMWARE_SHA256" "$stage/device/stock-firmware.sha256"
	fi

	info "Packing boot tail ($variant, erofs)"
	"$BOOT_TAIL" "$out" "$stage/device" "$out/tail.erofs"
	[ -s "$out/tail.erofs" ] || die "boot-tail produced an empty image"
	rm -rf "$stage"

	local boot_name="boot-$variant.img"
	info "Packing GKI boot image ($variant) from stock template"
	"$ANDROID_GKI" boot "$STOCK_BOOT" "$out/artifacts/Image" "$out/$boot_name" \
		"$out/evidence" --tail "$out/tail.erofs"
	[ -f "$out/$boot_name" ] || die "$boot_name was not created"

	info "Running static verification ($variant)"
	local stock_size boot_size
	stock_size=$(stat -c %s "$STOCK_BOOT")
	boot_size=$(stat -c %s "$out/$boot_name")
	[ "$stock_size" = "$boot_size" ] ||
		die "$boot_name size ($boot_size) differs from stock template partition size ($stock_size)"

	# avbtool verify_image looks for <partition_name>.img next to the image.
	ln -sf "$boot_name" "$out/boot.img"
	avbtool verify_image --image "$out/boot.img" > "$out/evidence/boot.img-verify.txt"
	rm -f "$out/boot.img"
	rm -rf "$out/evidence/verify-unpacked"
	unpack_bootimg --boot_img "$out/$boot_name" --out "$out/evidence/verify-unpacked" \
		> "$out/evidence/verify-header.txt"
	cmp -s "$out/evidence/verify-unpacked/kernel" "$out/artifacts/Image" ||
		die "unpacked kernel differs from artifacts/Image ($variant)"

	python3 - "$out/$boot_name" "$out/tail.erofs" <<'PY'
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
		cd "$out"
		sha256sum artifacts/Image artifacts/kernel.config tail.erofs "$boot_name" > SHA256SUMS
	)
	cp -f "$out/$boot_name" "$OUTPUT_DIR/$boot_name"

	info "Done: $variant"
	ls -lh "$out/$boot_name" "$out/tail.erofs"
}

for variant in "${variants[@]}"; do
	if [ "$variant" = daily ]; then
		build_variant daily "$BUILD_DIR"
	else
		build_variant debug "$DEBUG_BUILD_DIR"
	fi
done

(
	cd "$OUTPUT_DIR"
	{
		for variant in "${variants[@]}"; do
			sha256sum "boot-$variant.img"
		done
	} > SHA256SUMS
)

info "Summary"
for variant in "${variants[@]}"; do
	echo "$variant: $OUTPUT_DIR/boot-$variant.img"
	echo "  artifacts: $OUTPUT_DIR/$variant"
done
echo "checksums: $OUTPUT_DIR/SHA256SUMS"
