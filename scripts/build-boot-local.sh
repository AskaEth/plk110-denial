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
# Hardware profiles (--hw-profile / HW_PROFILES) are an optional second build
# dimension: each profile is a <name>.conf file under PROFILE_DIR that may
# override private per-hardware inputs (DEVICE, VAULT_DIR, STOCK_BOOT, ...).
# With HW_PROFILES unset the script keeps the original single-device flow.
#
# All local paths come from environment variables (see docs/BUILDING.md):
#   WORKDIR, DEVICE, VARIANT(S), KERNEL_SRC, BUILD_DIR, DEBUG_BUILD_DIR,
#   DEBUG_CONFIG, EXTRA_CONFIG, VARIANT_SUFFIX, PHONEWAVE_DIR, VAULT_DIR, STOCK_BOOT,
#   STOCK_BOOT_SHA256, OUTPUT_DIR, FIRMWARE_TAIL_DIR, STOCK_FIRMWARE_SHA256,
#   TAIL_DIR, BOOT_TAIL, ANDROID_GKI, TOOLCHAIN_PATH, TOOLS_PATH, BUILD_KERNEL,
#   JOBS, ARCH, LLVM, PROFILE_DIR, HW_PROFILES
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: build-boot-local.sh [--build-kernel] [--variant LIST] [--hw-profile LIST] [--extra-config FILE] [--variant-suffix SUFFIX] [--output DIR] [OUTPUT_DIR]

Build Denial Mobile boot images for OnePlus 15 (PLK110 / infiniti) from a
linux-perpetua build tree and a private vault. By default two variants are
built and written to OUTPUT_DIR:

  boot-daily.img   normal configuration (daily use)
  boot-debug.img   daily configuration + scripts/infiniti-debug.config

Hardware profiles (optional) build the same variants for one or more hardware
targets. With no profile selected the original single-device flow and output
layout are unchanged.

Options:
  --build-kernel      Run devices/config and `make Image modules` for the
                      selected variant(s) before packaging (same as BUILD_KERNEL=1).
  --variant LIST      Comma/space-separated variants: daily, debug, or both
                      (default: "daily debug").
  --hw-profile LIST   Comma/space-separated hardware profile names; each loads
                      $PROFILE_DIR/<name>.conf (same as HW_PROFILES). One profile
                      keeps the single-device output layout; multiple profiles
                      write $OUTPUT_DIR/<profile>/<variant>/ and top-level
                      boot-<variant>-<profile>.img.
  --extra-config FILE Merge an optional kernel config fragment on top of the
                      variant configuration (same as EXTRA_CONFIG). Used for
                      variants such as scripts/infiniti-external-root.config;
                      build them with separate BUILD_DIR/DEBUG_BUILD_DIR and
                      OUTPUT_DIR so the normal daily/debug artifacts stay
                      untouched.
  --variant-suffix SUFFIX
                      Append SUFFIX to each selected variant label for output
                      names, per-variant directories and manifest variant, e.g.
                      `--variant debug --variant-suffix -extroot` writes
                      boot-debug-extroot.img and debug-extroot/ (same as
                      VARIANT_SUFFIX). Useful with --extra-config.
  --output DIR        Write release output to DIR (same as OUTPUT_DIR or the
                      single positional OUTPUT_DIR).
  -h, --help          Show this help.

Environment variables and defaults (WORKDIR defaults to the current directory):
  DEVICE                  infiniti
  VARIANTS                "daily debug"
  KERNEL_SRC              $WORKDIR/linux-perpetua
  BUILD_DIR               $WORKDIR/build-$DEVICE
  DEBUG_BUILD_DIR         $WORKDIR/build-$DEVICE-debug
  DEBUG_CONFIG            $SCRIPT_DIR/infiniti-debug.config
  EXTRA_CONFIG            unset (optional kernel config fragment merged for
                          every selected variant)
  VARIANT_SUFFIX          unset (optional suffix appended to variant output
                          names/directories/manifest variant)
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
  PROFILE_DIR             $SCRIPT_DIR/../profiles
  HW_PROFILES             unset (comma/space-separated profile names)
  HW_DESC                 unset (human-readable hardware description, from profile)
EOF
}

die() {
	echo "build-boot-local: $*" >&2
	exit 1
}

info() {
	echo "==> $*"
}

normalize_path() {
	local path=$1 dir base
	case "$path" in
	/*)
		printf '%s' "$path"
		;;
	*)
		dir=$(dirname -- "$path")
		base=$(basename -- "$path")
		if [ -d "$dir" ]; then
			printf '%s/%s' "$(CDPATH= cd -- "$dir" && pwd)" "$base"
		else
			printf '%s/%s' "$PWD" "$path"
		fi
		;;
	esac
}

die_ctx() {
	if [ -n "${PROFILE_NAME:-}" ]; then
		die "hardware profile '$PROFILE_NAME': $*"
	fi
	die "$*"
}

info_ctx() {
	if [ -n "${PROFILE_NAME:-}" ]; then
		info "[$PROFILE_NAME] $*"
		return
	fi
	info "$*"
}

build_kernel=${BUILD_KERNEL:-0}
output_override=
variants_arg=${VARIANTS:-"daily debug"}
hw_profiles_arg=
extra_config_override=
variant_suffix_override=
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
	--hw-profile)
		[ "$#" -ge 2 ] || die "--hw-profile requires a list"
		hw_profiles_arg="${hw_profiles_arg:+$hw_profiles_arg }$2"
		shift 2
		;;
	--extra-config)
		[ "$#" -ge 2 ] || die "--extra-config requires a file"
		extra_config_override=$2
		shift 2
		;;
	--variant-suffix)
		[ "$#" -ge 2 ] || die "--variant-suffix requires a suffix"
		variant_suffix_override=$2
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

if [ -z "$hw_profiles_arg" ]; then
	hw_profiles_arg=${HW_PROFILES:-}
fi
EXTRA_CONFIG=${extra_config_override:-${EXTRA_CONFIG:-}}
if [ -n "$EXTRA_CONFIG" ]; then
	EXTRA_CONFIG=$(normalize_path "$EXTRA_CONFIG")
fi
VARIANT_SUFFIX=${variant_suffix_override:-${VARIANT_SUFFIX:-}}
case "$VARIANT_SUFFIX" in
*[!A-Za-z0-9._-]*)
	die "invalid VARIANT_SUFFIX '$VARIANT_SUFFIX' (use letters, digits, '.', '_', '-')"
	;;
esac

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
WORKDIR=${WORKDIR:-$PWD}
KERNEL_SRC=${KERNEL_SRC:-$WORKDIR/linux-perpetua}
PROFILE_DIR=${PROFILE_DIR:-$SCRIPT_DIR/../profiles}
ARCH=${ARCH:-arm64}
LLVM=${LLVM:-1}
JOBS=${JOBS:-$(nproc 2>/dev/null || echo 1)}

# Variables a hardware profile may override, in precedence order:
# explicit caller environment (--output for OUTPUT_DIR) > profile > script defaults.
OVERRIDABLE_VARS=(
	DEVICE
	BUILD_DIR
	DEBUG_BUILD_DIR
	DEBUG_CONFIG
	VAULT_DIR
	STOCK_BOOT
	STOCK_BOOT_SHA256
	FIRMWARE_TAIL_DIR
	STOCK_FIRMWARE_SHA256
	TAIL_DIR
	PHONEWAVE_DIR
	HW_DESC
)
CALLER_TRACKED_VARS=("${OVERRIDABLE_VARS[@]}" BOOT_TAIL ANDROID_GKI)
declare -A CALLER_VALUES=()
for _v in "${CALLER_TRACKED_VARS[@]}"; do
	if [ -n "${!_v:-}" ]; then
		CALLER_VALUES[$_v]=${!_v}
	fi
done
unset _v

PROFILE_STATE_VARS=(
	"${OVERRIDABLE_VARS[@]}"
	BOOT_TAIL
	ANDROID_GKI
)
PROFILE_NAME=

apply_derived_defaults() {
	DEVICE=${DEVICE:-infiniti}
	PHONEWAVE_DIR=${PHONEWAVE_DIR:-$WORKDIR/phonewave}
	VAULT_DIR=${VAULT_DIR:-$WORKDIR/vault/$DEVICE}
	BUILD_DIR=${BUILD_DIR:-$WORKDIR/build-$DEVICE}
	DEBUG_BUILD_DIR=${DEBUG_BUILD_DIR:-$WORKDIR/build-$DEVICE-debug}
	DEBUG_CONFIG=$(normalize_path "${DEBUG_CONFIG:-$SCRIPT_DIR/infiniti-debug.config}")
	STOCK_BOOT=${STOCK_BOOT:-$VAULT_DIR/stock/boot.img}
	FIRMWARE_TAIL_DIR=${FIRMWARE_TAIL_DIR:-$VAULT_DIR/firmware/tail}
	STOCK_FIRMWARE_SHA256=${STOCK_FIRMWARE_SHA256:-$VAULT_DIR/stock-firmware.sha256}
	TAIL_DIR=${TAIL_DIR:-$PHONEWAVE_DIR/devices/$DEVICE/boot/tail}
	BOOT_TAIL=${BOOT_TAIL:-$PHONEWAVE_DIR/image/boot-tail}
	ANDROID_GKI=${ANDROID_GKI:-$KERNEL_SRC/devices/boot/android-gki}
}

apply_caller_values() {
	local v
	for v in "${OVERRIDABLE_VARS[@]}"; do
		if [ -n "${CALLER_VALUES[$v]+x}" ]; then
			printf -v "$v" '%s' "${CALLER_VALUES[$v]}"
		fi
	done
	if [ -n "${CALLER_VALUES[BOOT_TAIL]+x}" ]; then
		BOOT_TAIL=${CALLER_VALUES[BOOT_TAIL]}
	else
		unset BOOT_TAIL 2>/dev/null || true
	fi
	if [ -n "${CALLER_VALUES[ANDROID_GKI]+x}" ]; then
		ANDROID_GKI=${CALLER_VALUES[ANDROID_GKI]}
	else
		unset ANDROID_GKI 2>/dev/null || true
	fi
}

load_profile_config() {
	local name=$1 file="$PROFILE_DIR/$1.conf"
	[ -f "$file" ] || die "hardware profile not found: $file (create $name.conf in PROFILE_DIR=$PROFILE_DIR)"
	[ -r "$file" ] || die "hardware profile not readable: $file"

	local v
	for v in "${OVERRIDABLE_VARS[@]}"; do
		if [ -n "${CALLER_VALUES[$v]+x}" ]; then
			printf -v "$v" '%s' "${CALLER_VALUES[$v]}"
		else
			unset "$v" 2>/dev/null || true
		fi
	done
	apply_caller_values

	# Snapshot state a profile must not be able to change.
	local _saved_path=$PATH _saved_pwd=$PWD
	local _saved_output_override=$output_override _saved_variants_arg=$variants_arg
	local _saved_extra_config=${EXTRA_CONFIG:-}
	local _saved_variant_suffix=${VARIANT_SUFFIX:-}
	local _saved_build_kernel=$build_kernel
	local _saved_profile_dir=$PROFILE_DIR _saved_workdir=$WORKDIR
	local _saved_kernel_src=$KERNEL_SRC _saved_arch=$ARCH _saved_llvm=$LLVM _saved_jobs=$JOBS
	local _saved_script_dir=$SCRIPT_DIR
	local _had_output=${OUTPUT_DIR+x} _saved_output=${OUTPUT_DIR-}
	local -a _saved_variants=(${variants[@]+"${variants[@]}"})
	local -a _saved_hw_profiles=(${hw_profiles[@]+"${hw_profiles[@]}"})
	local -a _saved_built_boots=(${built_boots[@]+"${built_boots[@]}"})

	set +u
	if ! source "$file"; then
		set -euo pipefail
		die "failed to load hardware profile: $file"
	fi
	set -euo pipefail

	PATH=$_saved_path
	cd "$_saved_pwd" 2>/dev/null || true
	output_override=$_saved_output_override
	variants_arg=$_saved_variants_arg
	EXTRA_CONFIG=$_saved_extra_config
	VARIANT_SUFFIX=$_saved_variant_suffix
	build_kernel=$_saved_build_kernel
	PROFILE_DIR=$_saved_profile_dir
	WORKDIR=$_saved_workdir
	KERNEL_SRC=$_saved_kernel_src
	ARCH=$_saved_arch
	LLVM=$_saved_llvm
	JOBS=$_saved_jobs
	SCRIPT_DIR=$_saved_script_dir
	variants=(${_saved_variants[@]+"${_saved_variants[@]}"})
	hw_profiles=(${_saved_hw_profiles[@]+"${_saved_hw_profiles[@]}"})
	built_boots=(${_saved_built_boots[@]+"${_saved_built_boots[@]}"})
	if [ -n "$_had_output" ]; then
		OUTPUT_DIR=$_saved_output
	else
		unset OUTPUT_DIR 2>/dev/null || true
	fi

	# Caller environment wins over profile defaults; re-derive dependent paths.
	apply_caller_values
	apply_derived_defaults
	HW_DESC=${HW_DESC:-}
}

store_profile_state() {
	local idx=$1 v val
	for v in "${PROFILE_STATE_VARS[@]}"; do
		val=${!v-}
		printf -v "P${idx}_${v}" '%s' "$val"
	done
}

restore_profile_state() {
	local idx=$1 v name
	for v in "${PROFILE_STATE_VARS[@]}"; do
		name="P${idx}_${v}"
		printf -v "$v" '%s' "${!name-}"
	done
}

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

# Parse hardware profiles: empty list keeps the original single-device flow.
hw_profiles=()
for word in ${hw_profiles_arg//,/ }; do
	[[ "$word" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
		die "invalid hardware profile name '$word' (use letters, digits, '.', '_', '-', starting with a letter or digit)"
	for existing in ${hw_profiles[@]+"${hw_profiles[@]}"}; do
		[ "$existing" = "$word" ] && die "duplicate hardware profile in list: '$word'"
	done
	hw_profiles+=("$word")
done

if [ "${#hw_profiles[@]}" -eq 0 ]; then
	profile_mode=legacy
elif [ "${#hw_profiles[@]}" -eq 1 ]; then
	profile_mode=single
else
	profile_mode=multi
fi

if [ -n "${TOOLCHAIN_PATH:-}" ]; then
	PATH=$TOOLCHAIN_PATH:$PATH
fi
if [ -n "${TOOLS_PATH:-}" ]; then
	PATH=$TOOLS_PATH:$PATH
fi
export PATH

validate_output_dir() {
	case "$OUTPUT_DIR" in
	/|"")
		die "refusing to use OUTPUT_DIR=$OUTPUT_DIR"
		;;
	esac
}

validate_inputs() {
	if [[ " ${variants[*]} " == *" debug "* ]] && [ ! -f "$DEBUG_CONFIG" ]; then
		die_ctx "debug variant selected but DEBUG_CONFIG not found: $DEBUG_CONFIG"
	fi
	if [ -n "${EXTRA_CONFIG:-}" ]; then
		[ -f "$EXTRA_CONFIG" ] || die_ctx "EXTRA_CONFIG fragment not found: $EXTRA_CONFIG"
		[ -r "$EXTRA_CONFIG" ] || die_ctx "EXTRA_CONFIG fragment not readable: $EXTRA_CONFIG"
	fi

	[ -d "$KERNEL_SRC" ] || die_ctx "kernel source not found: $KERNEL_SRC"
	[ -d "$PHONEWAVE_DIR" ] || die_ctx "phonewave checkout not found: $PHONEWAVE_DIR"
	[ -d "$TAIL_DIR" ] || die_ctx "device boot-tail dir not found: $TAIL_DIR"
	[ -x "$BOOT_TAIL" ] || die_ctx "boot-tail helper not executable: $BOOT_TAIL"
	[ -x "$ANDROID_GKI" ] || die_ctx "android-gki helper not executable: $ANDROID_GKI"
	[ -f "$STOCK_BOOT" ] || die_ctx "stock boot template not found: $STOCK_BOOT"
	[ -d "$FIRMWARE_TAIL_DIR" ] || die_ctx "private firmware tail dir not found: $FIRMWARE_TAIL_DIR"
	[ -f "$FIRMWARE_TAIL_DIR/SHA256SUMS" ] || die_ctx "firmware checksum list not found: $FIRMWARE_TAIL_DIR/SHA256SUMS"

	for tool in make python3 sha256sum avbtool unpack_bootimg mkfs.erofs; do
		command -v "$tool" >/dev/null 2>&1 || die_ctx "required tool not found in PATH: $tool (set TOOLCHAIN_PATH/TOOLS_PATH or install it)"
	done

	if [ "$build_kernel" = 1 ]; then
		for tool in clang ld.lld; do
			command -v "$tool" >/dev/null 2>&1 || die_ctx "kernel build tool not found in PATH: $tool"
		done
	fi

	if [ -n "${STOCK_BOOT_SHA256:-}" ]; then
		info_ctx "Verifying stock boot template SHA-256"
		printf '%s  %s\n' "$STOCK_BOOT_SHA256" "$STOCK_BOOT" | sha256sum -c --quiet - ||
			die_ctx "stock boot template does not match STOCK_BOOT_SHA256"
	fi

	info_ctx "Verifying private firmware tail checksums"
	(
		cd "$FIRMWARE_TAIL_DIR"
		# Do not verify SHA256SUMS against itself if it carries a self entry.
		awk '$2 != "SHA256SUMS" && $2 != "./SHA256SUMS"' SHA256SUMS | sha256sum -c --quiet -
	) || die_ctx "firmware tail checksum verification failed"
}

declare -A BUILT_KERNEL_KEYS=()
built_boots=()
built_out_dirs=()
built_labels=()

build_variant() {
	local variant=$1
	local build_dir=$2
	local variant_label="$variant${VARIANT_SUFFIX:-}"
	local build_label=$variant_label
	local out
	if [ "$profile_mode" = multi ]; then
		build_label="$PROFILE_NAME/$variant_label"
		out="$OUTPUT_DIR/$PROFILE_NAME/$variant_label"
	else
		out="$OUTPUT_DIR/$variant_label"
	fi
	local top_boot_name="boot-$variant_label.img"
	if [ "$profile_mode" = multi ]; then
		top_boot_name="boot-$variant_label-$PROFILE_NAME.img"
	fi

	if [ "$build_kernel" = 1 ]; then
		local kernel_key="$variant|$DEVICE|$build_dir"
		if [ "$variant" = debug ]; then
			kernel_key="$kernel_key|$DEBUG_CONFIG"
		fi
		if [ -n "${EXTRA_CONFIG:-}" ]; then
			kernel_key="$kernel_key|$EXTRA_CONFIG"
		fi
		if [ -n "${BUILT_KERNEL_KEYS[$kernel_key]+x}" ]; then
			info "Skipping kernel build ($build_label): already built $variant for $DEVICE in $build_dir"
		else
			info "Configuring kernel ($build_label) in $build_dir"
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
			if [ -n "${EXTRA_CONFIG:-}" ]; then
				info "Merging extra kernel config fragment: $EXTRA_CONFIG"
				(
					cd "$KERNEL_SRC"
					ARCH="$ARCH" LLVM="$LLVM" scripts/kconfig/merge_config.sh -Q \
						-O "$build_dir" "$build_dir/.config" "$EXTRA_CONFIG" \
						> "$build_dir/extra-config.log"
				) || die "failed to merge extra config fragment (see $build_dir/extra-config.log)"
				make -s -C "$KERNEL_SRC" ARCH="$ARCH" LLVM="$LLVM" O="$build_dir" olddefconfig
			fi
			info "Building kernel Image and modules ($build_label, -j$JOBS)"
			make -C "$KERNEL_SRC" -j"$JOBS" ARCH="$ARCH" LLVM="$LLVM" O="$build_dir" Image modules
			BUILT_KERNEL_KEYS[$kernel_key]=1
		fi
	fi

	[ -d "$build_dir" ] || die "kernel build dir not found for $build_label: $build_dir"
	for f in "arch/$ARCH/boot/Image" .config System.map include/config/kernel.release; do
		[ -f "$build_dir/$f" ] || die "missing build artifact ($build_label): $build_dir/$f (build the kernel first or use --build-kernel)"
	done

	local release
	release=$(cat "$build_dir/include/config/kernel.release")
	[ -n "$release" ] || die "empty kernel release from $build_dir/include/config/kernel.release"
	info "Kernel release: $release ($DEVICE/$build_label)"

	rm -rf "$out/artifacts" "$out/modules-root" "$out/evidence"
	mkdir -p "$out/artifacts" "$out/modules-root" "$out/evidence"

	cp -f "$build_dir/arch/$ARCH/boot/Image" "$out/artifacts/Image"
	cp -f "$build_dir/.config" "$out/artifacts/kernel.config"
	cp -f "$build_dir/System.map" "$out/artifacts/System.map"
	if [ -f "$build_dir/Module.symvers" ]; then
		cp -f "$build_dir/Module.symvers" "$out/artifacts/Module.symvers"
	fi

	if [ "$profile_mode" = legacy ]; then
		python3 - "$out/manifest.json" "$release" "$DEVICE" "$variant_label" "${EXTRA_CONFIG:-}" <<'PY'
import json
import sys

manifest = {"release": sys.argv[2], "device": sys.argv[3], "variant": sys.argv[4]}
if sys.argv[5]:
    manifest["extra_config"] = sys.argv[5]
with open(sys.argv[1], "w") as f:
    json.dump(manifest, f)
PY
	else
		python3 - "$out/manifest.json" "$release" "$DEVICE" "$variant_label" "$PROFILE_NAME" "${HW_DESC:-}" "${EXTRA_CONFIG:-}" <<'PY'
import json
import sys

manifest = {
    "release": sys.argv[2],
    "device": sys.argv[3],
    "variant": sys.argv[4],
    "hardware_profile": sys.argv[5],
    "hw_description": sys.argv[6],
}
if sys.argv[7]:
    manifest["extra_config"] = sys.argv[7]
with open(sys.argv[1], "w") as f:
    json.dump(manifest, f)
PY
	fi

	info "Installing stripped modules ($build_label, INSTALL_MOD_STRIP=1)"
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

	info "Packing boot tail ($build_label, erofs)"
	"$BOOT_TAIL" "$out" "$stage/device" "$out/tail.erofs"
	[ -s "$out/tail.erofs" ] || die "boot-tail produced an empty image"
	rm -rf "$stage"

	local boot_name="boot-$variant_label.img"
	info "Packing GKI boot image ($build_label) from stock template"
	"$ANDROID_GKI" boot "$STOCK_BOOT" "$out/artifacts/Image" "$out/$boot_name" \
		"$out/evidence" --tail "$out/tail.erofs"
	[ -f "$out/$boot_name" ] || die "$boot_name was not created"

	info "Running static verification ($build_label)"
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
		die "unpacked kernel differs from artifacts/Image ($build_label)"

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
	cp -f "$out/$boot_name" "$OUTPUT_DIR/$top_boot_name"
	built_boots+=("$top_boot_name")
	built_out_dirs+=("$out")
	built_labels+=("$build_label")

	info "Done: $build_label"
	ls -lh "$out/$boot_name" "$out/tail.erofs"
}

if [ "$profile_mode" = legacy ]; then
	apply_derived_defaults
	HW_DESC=
	OUTPUT_DIR=${output_override:-${OUTPUT_DIR:-$WORKDIR/releases/local-$DEVICE}}
	validate_output_dir
	validate_inputs
	for variant in "${variants[@]}"; do
		if [ "$variant" = daily ]; then
			build_variant daily "$BUILD_DIR"
		else
			build_variant debug "$DEBUG_BUILD_DIR"
		fi
	done
else
	first_device=
	for i in "${!hw_profiles[@]}"; do
		PROFILE_NAME=${hw_profiles[$i]}
		load_profile_config "$PROFILE_NAME"
		if [ "$i" -eq 0 ]; then
			first_device=$DEVICE
		fi
		validate_inputs
		store_profile_state "$i"
	done
	OUTPUT_DIR=${output_override:-${OUTPUT_DIR:-$WORKDIR/releases/local-${first_device:-infiniti}}}
	validate_output_dir

	for i in "${!hw_profiles[@]}"; do
		PROFILE_NAME=${hw_profiles[$i]}
		restore_profile_state "$i"
		HW_DESC=${HW_DESC:-}
		for variant in "${variants[@]}"; do
			if [ "$variant" = daily ]; then
				build_variant daily "$BUILD_DIR"
			else
				build_variant debug "$DEBUG_BUILD_DIR"
			fi
		done
	done
fi

(
	cd "$OUTPUT_DIR"
	{
		for boot in "${built_boots[@]}"; do
			sha256sum "$boot"
		done
	} > SHA256SUMS
)

info "Summary"
for i in "${!built_boots[@]}"; do
	echo "${built_labels[$i]}: $OUTPUT_DIR/${built_boots[$i]}"
	echo "  artifacts: ${built_out_dirs[$i]}"
done
echo "checksums: $OUTPUT_DIR/SHA256SUMS"
