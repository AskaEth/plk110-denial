#!/usr/bin/env bash
# Reproducible build for the PLK110 (OnePlus 15) minimal slot-switch recovery
# ramdisks. Produces two Android boot header v4 kernel-less images:
#   recovery-slot-switch-dryrun.img  (write-disabled default dry-run image)
#   recovery-slot-switch-write.img   (write-enabled image)
# Each image contains one static aarch64 /init. No Android userspace, kernel
# image, vendor files, or device access is involved.
#
# Usage: build.sh [--output DIR] [--test] [--clean]
# Environment: CC_AARCH64 (default aarch64-linux-gnu-gcc),
#              CC_HOST (default cc), PYTHON (default python3).
#    Alternative musl toolchain (e.g. Termux/clang):
#              MUSL_SYSROOT=/path/to/musl-aarch64 (built with --disable-shared)
#              CLANG=${CLANG:-clang}
#              MUSL_KERNEL_INCLUDES="dir1:dir2" (optional kernel UAPI dirs)
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
CC_AARCH64=${CC_AARCH64:-aarch64-linux-gnu-gcc}
CC_HOST=${CC_HOST:-cc}
CLANG=${CLANG:-clang}
PYTHON=${PYTHON:-python3}
MUSL_SYSROOT=${MUSL_SYSROOT:-}
OUTPUT_DIR=${OUTPUT_DIR:-$PWD}
RUN_TESTS=0
CLEAN=0

EOF_USAGE=$(cat <<'USAGE'
Usage: build.sh [--output DIR] [--test] [--clean]
  --output DIR   write recovery-slot-switch-{dryrun,write}.img and
                 SHA256SUMS here (default $PWD)
  --test         also run tests/run_tests.py (host + aarch64 + both images)
  --clean        remove the temporary build directory after building
USAGE
)

while [ "$#" -gt 0 ]; do
	case "$1" in
	-h|--help)
		echo "$EOF_USAGE"
		exit 0
		;;
	--output)
		[ "$#" -ge 2 ] || { echo "build.sh: --output needs a directory" >&2; exit 2; }
		OUTPUT_DIR=$2
		shift 2
		;;
	--test)
		RUN_TESTS=1
		shift
		;;
	--clean)
		CLEAN=1
		shift
		;;
	*)
		echo "build.sh: unknown option $1" >&2
		exit 2
		;;
	esac
done

command -v "$PYTHON" >/dev/null 2>&1 ||
	{ echo "build.sh: missing $PYTHON" >&2; exit 1; }
if [ -z "$MUSL_SYSROOT" ]; then
	command -v "$CC_AARCH64" >/dev/null 2>&1 ||
		{ echo "build.sh: missing aarch64 cross compiler: $CC_AARCH64 (or set MUSL_SYSROOT with clang)" >&2; exit 1; }
else
	command -v "$CLANG" >/dev/null 2>&1 ||
		{ echo "build.sh: missing clang: $CLANG" >&2; exit 1; }
	[ -f "$MUSL_SYSROOT/lib/libc.a" ] ||
		{ echo "build.sh: $MUSL_SYSROOT/lib/libc.a missing (need static musl sysroot)" >&2; exit 1; }
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/slot-switch-build.XXXXXX")
cleanup() {
	if [ "$CLEAN" = 1 ]; then
		rm -rf "$WORK"
	fi
}
trap cleanup EXIT

# Keep Termux's LD_PRELOAD exec shim from mangling argv of static test
# binaries (it does not exist on a normal Linux build host).
run_python() {
	env -u LD_PRELOAD "$PYTHON" "$@"
}

compile_init() {
	local out=$1
	shift
	if [ -z "$MUSL_SYSROOT" ]; then
		"$CC_AARCH64" -O2 -static -s -Wall -Wextra -Wno-format-truncation \
			-Wl,--build-id=none -I "$SCRIPT_DIR/src" "$@" \
			-o "$out" "$SCRIPT_DIR/src/slot-switch.c"
	else
		local rcrt crti crtn builtins res inc_args=()
		rcrt="$MUSL_SYSROOT/lib/rcrt1.o"
		crti="$MUSL_SYSROOT/lib/crti.o"
		crtn="$MUSL_SYSROOT/lib/crtn.o"
		res=$("$CLANG" --print-resource-dir)
		builtins=$(ls "$res"/lib/linux/libclang_rt.builtins-aarch64*.a 2>/dev/null | head -n1 || true)
		if [ -z "$builtins" ]; then
			builtins=$(find "$res/lib" -name 'libclang_rt.builtins-aarch64*.a' 2>/dev/null | head -n1 || true)
		fi
		[ -f "$builtins" ] || { echo "build.sh: clang builtins for aarch64 not found" >&2; exit 1; }
		if [ -n "${MUSL_KERNEL_INCLUDES:-}" ]; then
			local IFS=':'
			for d in $MUSL_KERNEL_INCLUDES; do
				[ -d "$d" ] && inc_args+=(-idirafter "$d")
			done
		elif [ -n "${PREFIX:-}" ] && [ -d "$PREFIX/include/aarch64-linux-android" ]; then
			inc_args+=(-idirafter "$PREFIX/include/aarch64-linux-android" -idirafter "$PREFIX/include")
		elif [ -d /usr/aarch64-linux-gnu/include ]; then
			inc_args+=(-idirafter /usr/aarch64-linux-gnu/include -idirafter /usr/include)
		else
			inc_args+=(-idirafter /usr/include)
		fi
		"$CLANG" --target=aarch64-linux-musl --sysroot="$MUSL_SYSROOT" \
			-O2 -static-pie -fPIE -s -Wall -Wextra \
			-Wno-format-truncation -Wl,--build-id=none \
			-nostdlib -nostartfiles "${inc_args[@]}" \
			-I "$SCRIPT_DIR/src" "$@" -o "$out" \
			"$SCRIPT_DIR/src/slot-switch.c" \
			"$rcrt" "$crti" "$MUSL_SYSROOT/lib/libc.a" \
			"$builtins" "$crtn"
	fi
	chmod 0755 "$out"
	file "$out" | grep -q "ARM aarch64" ||
		{ echo "build.sh: init is not aarch64" >&2; exit 1; }
	if command -v readelf >/dev/null 2>&1; then
		if readelf -lW "$out" | grep -q INTERP; then
			echo "build.sh: init is not static (PT_INTERP present)" >&2
			exit 1
		fi
	fi
}

pack_initramfs() {
	local init_file=$1 gz_path=$2
	run_python - "$init_file" "$gz_path" <<'PY'
import gzip, io, sys

init_path, gz_path = sys.argv[1:3]

def newc_entry(name, mode, data=b"", ino=0):
    namesize = len(name.encode()) + 1
    fields = [ino, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, namesize, 0]
    hdr = b"070701" + b"".join(b"%08x" % f for f in fields)
    out = hdr + name.encode() + b"\0"
    out += b"\0" * ((-len(out)) & 3)
    out += data
    out += b"\0" * ((-len(data)) & 3)
    return out

entries = [
    ("dev", 0o040755, b""),
    ("proc", 0o040555, b""),
    ("sys", 0o040555, b""),
]
init_data = open(init_path, "rb").read()
entries.append(("init", 0o100755, init_data))
blob = bytearray()
for ino, (name, mode, data) in enumerate(entries, start=1):
    blob += newc_entry(name, mode, data, ino=ino)
blob += newc_entry("TRAILER!!!", 0, b"", ino=0)
with open(gz_path, "wb") as raw:
    with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0, compresslevel=9) as gz:
        gz.write(blob)
PY
}

make_image() {
	local ramdisk_path=$1 out_path=$2
	run_python - "$ramdisk_path" "$out_path" <<'PY'
import struct, sys

ramdisk_path, out_path = sys.argv[1:3]
ramdisk = open(ramdisk_path, "rb").read()
PAGE = 4096
HEADER_SIZE = 1584
# Fields match the stock PLK110 recovery image (and the TWRP image built from
# it): header v4, kernel_size=0, os_version=0xc75d263c, header_size=1584,
# empty cmdline, signature_size=0, ramdisk at page 1.
hdr = bytearray(PAGE)
hdr[0:8] = b"ANDROID!"
struct.pack_into("<I", hdr, 8, 0)             # kernel_size
struct.pack_into("<I", hdr, 12, len(ramdisk)) # ramdisk_size
struct.pack_into("<I", hdr, 16, 0xc75d263c)   # os_version / patch level
struct.pack_into("<I", hdr, 20, HEADER_SIZE)  # header_size
struct.pack_into("<I", hdr, 40, 4)            # header_version
img = bytearray(hdr)
img += ramdisk
pad = (-len(img)) % PAGE
img += b"\0" * pad
assert len(img) <= 100 * 1024 * 1024, "image exceeds 100MiB recovery partition"
open(out_path, "wb").write(img)
print("ramdisk=%d image=%d pages=%d" % (len(ramdisk), len(img), len(img) // PAGE))
PY
}

verify_image() {
	local path=$1
	run_python - "$path" <<'PY'
import gzip, hashlib, struct, sys

path = sys.argv[1]
img = open(path, "rb").read()
assert img[:8] == b"ANDROID!", "bad magic"
ksize, rsize = struct.unpack_from("<II", img, 8)
osver, hsize = struct.unpack_from("<II", img, 16)
hver = struct.unpack_from("<I", img, 40)[0]
sig = struct.unpack_from("<I", img, 1580)[0]
assert ksize == 0, ksize
assert hsize == 1584, hsize
assert hver == 4, hver
assert osver == 0xc75d263c, hex(osver)
assert sig == 0, sig
assert len(img) <= 100 * 1024 * 1024, len(img)
assert len(img) % 4096 == 0, len(img)
ram = img[4096:4096 + rsize]
cpio = gzip.decompress(ram)
assert cpio.count(b"070701") >= 5
assert b"init" in cpio
print("image verify OK: %s kernel_size=0 ramdisk=%d header_v=%d sha256=%s" %
      (path, rsize, hver, hashlib.sha256(img).hexdigest()))
PY
}

echo "==> compiling static aarch64 inits (dry-run and write-enabled)"
compile_init "$WORK/init-dryrun" -DSLOTSWITCHER_DRYRUN_IMAGE=1
compile_init "$WORK/init-write" -DSLOTSWITCHER_WRITE_IMAGE=1

echo "==> packing deterministic gzip initramfs (newc)"
pack_initramfs "$WORK/init-dryrun" "$WORK/ramdisk-dryrun.gz"
pack_initramfs "$WORK/init-write" "$WORK/ramdisk-write.gz"

echo "==> building v4 kernel-less recovery images"
make_image "$WORK/ramdisk-dryrun.gz" "$WORK/recovery-slot-switch-dryrun.img"
make_image "$WORK/ramdisk-write.gz" "$WORK/recovery-slot-switch-write.img"

echo "==> verifying image headers and ramdisks"
verify_image "$WORK/recovery-slot-switch-dryrun.img"
verify_image "$WORK/recovery-slot-switch-write.img"

mkdir -p "$OUTPUT_DIR"
cp -f "$WORK/recovery-slot-switch-dryrun.img" \
	"$OUTPUT_DIR/recovery-slot-switch-dryrun.img"
cp -f "$WORK/recovery-slot-switch-write.img" \
	"$OUTPUT_DIR/recovery-slot-switch-write.img"
(
	cd "$OUTPUT_DIR"
	sha256sum recovery-slot-switch-dryrun.img \
		recovery-slot-switch-write.img > SHA256SUMS
	ls -l recovery-slot-switch-dryrun.img recovery-slot-switch-write.img
	cat SHA256SUMS
)

if [ "$RUN_TESTS" = 1 ]; then
	echo "==> building host test binary and running offline tests"
	"$CC_HOST" -O2 -Wall -Wextra -Wno-format-truncation \
		-DSLOTSWITCHER_WRITE_IMAGE=1 \
		-I "$SCRIPT_DIR/src" -o "$WORK/slot-switch-host" \
		"$SCRIPT_DIR/src/slot-switch.c"
	TEST_ARGS=(--host "$WORK/slot-switch-host"
		--arm64 "$WORK/init-write"
		--image "$OUTPUT_DIR/recovery-slot-switch-write.img"
		--qemu "${QEMU:-qemu-aarch64-static}")
	TEST_HELP=$(run_python "$SCRIPT_DIR/tests/run_tests.py" --help 2>&1 || true)
	if printf '%s\n' "$TEST_HELP" | grep -q -- '--dryrun-binary'; then
		TEST_ARGS+=(--dryrun-binary "$WORK/init-dryrun")
	fi
	if printf '%s\n' "$TEST_HELP" | grep -q -- '--dryrun-image'; then
		TEST_ARGS+=(--dryrun-image "$OUTPUT_DIR/recovery-slot-switch-dryrun.img")
	fi
	run_python "$SCRIPT_DIR/tests/run_tests.py" "${TEST_ARGS[@]}"
fi
echo "done: $OUTPUT_DIR/recovery-slot-switch-{dryrun,write}.img"
