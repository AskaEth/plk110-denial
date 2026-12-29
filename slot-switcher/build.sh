#!/usr/bin/env bash
# Reproducible build for the PLK110 (OnePlus 15) minimal slot-switch recovery
# ramdisks. Produces two Android boot header v4 kernel-less recovery images,
# each padded to the 104857600-byte recovery partition and sealed with an AVB
# hash footer (Algorithm NONE, partition_name recovery) matching the working
# stock/TWRP recovery and boot/init_boot convention:
#   recovery-slot-switch-dryrun.img  (write-disabled default dry-run image)
#   recovery-slot-switch-write.img   (write-enabled image)
# Each image contains one static aarch64 /init plus static /dev/console,
# /dev/kmsg and /dev/null nodes so very early diagnostics (before devtmpfs is
# mounted) reach the console and kernel log. The ramdisk is a deterministic
# newc cpio compressed as LZ4 legacy (magic 02214c18): the bootloader places
# the vendor_boot vendor ramdisk (also LZ4 legacy) immediately before the
# generic/recovery ramdisk, and the kernel's unlz4 initramfs decoder expects
# every concatenated stream to use the legacy LZ4 format; a gzip second
# stream stops decoding with "Decoding failed" and leaves no /init.
# No Android userspace, kernel image, vendor files, or device access is
# involved.
#
# Usage: build.sh [--output DIR] [--test] [--clean]
# Environment: CC_AARCH64 (default aarch64-linux-gnu-gcc),
#              CC_HOST (default cc), PYTHON (default python3),
#              LZ4 (default lz4), AVBTOOL (default avbtool; or add its
#              directory to TOOLS_PATH).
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
LZ4=${LZ4:-lz4}
AVBTOOL=${AVBTOOL:-avbtool}
PARTITION_SIZE=104857600
AVB_PARTITION_NAME=${AVB_PARTITION_NAME:-recovery}
AVB_SALT=${AVB_SALT:-fc8367a4b16f408b23dd92ad145d63e003716add628c13b14148fe1093d51908}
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

if [ -n "${TOOLS_PATH:-}" ]; then
	old_ifs=$IFS
	IFS=:
	for d in $TOOLS_PATH; do
		[ -d "$d" ] && PATH="$d:$PATH"
	done
	IFS=$old_ifs
	export PATH
fi

command -v "$PYTHON" >/dev/null 2>&1 ||
	{ echo "build.sh: missing $PYTHON" >&2; exit 1; }
command -v "$LZ4" >/dev/null 2>&1 ||
	{ echo "build.sh: missing lz4: $LZ4 (needed for LZ4 legacy ramdisk compression)" >&2; exit 1; }
command -v "$AVBTOOL" >/dev/null 2>&1 ||
	{ echo "build.sh: missing avbtool: $AVBTOOL (set AVBTOOL or TOOLS_PATH)" >&2; exit 1; }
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
	local init_file=$1 cpio_path=$2 lz4_path=$3
	run_python - "$init_file" "$cpio_path" <<'PY'
import sys

init_path, cpio_path = sys.argv[1:3]

def newc_entry(name, mode, data=b"", ino=0, rdevmajor=0, rdevminor=0):
    namesize = len(name.encode()) + 1
    fields = [ino, mode, 0, 0, 1, 0, len(data), 0, 0,
              rdevmajor, rdevminor, namesize, 0]
    hdr = b"070701" + b"".join(b"%08x" % f for f in fields)
    out = hdr + name.encode() + b"\0"
    out += b"\0" * ((-len(out)) & 3)
    out += data
    out += b"\0" * ((-len(data)) & 3)
    return out

entries = [
    ("dev", 0o040755, b"", 0, 0),
    ("dev/console", 0o020600, b"", 5, 1),
    ("dev/kmsg", 0o020600, b"", 1, 11),
    ("dev/null", 0o020666, b"", 1, 3),
    ("proc", 0o040555, b"", 0, 0),
    ("sys", 0o040555, b"", 0, 0),
]
init_data = open(init_path, "rb").read()
entries.append(("init", 0o100755, init_data, 0, 0))
blob = bytearray()
for ino, (name, mode, data, rdevmajor, rdevminor) in enumerate(entries,
                                                               start=1):
    blob += newc_entry(name, mode, data, ino=ino,
                       rdevmajor=rdevmajor, rdevminor=rdevminor)
blob += newc_entry("TRAILER!!!", 0, b"", ino=0)
with open(cpio_path, "wb") as out:
    out.write(blob)
PY
	# LZ4 legacy frame (-l) matches the kernel initramfs unlz4 magic
	# 0x184c2102 and the vendor_boot vendor_ramdisk streaming format;
	# modern LZ4 frames (04224d18) and gzip are not accepted as a second
	# stream after vendor_ramdisk00.
	"$LZ4" -q -l -12 --favor-decSpeed "$cpio_path" "$lz4_path"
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
assert len(img) <= 100 * 1024 * 1024 - 65536, "image too large for AVB footer"
open(out_path, "wb").write(img)
print("ramdisk=%d raw_image=%d pages=%d" % (len(ramdisk), len(img), len(img) // PAGE))
PY
	"$AVBTOOL" add_hash_footer \
		--image "$out_path" \
		--partition_size "$PARTITION_SIZE" \
		--partition_name "$AVB_PARTITION_NAME" \
		--hash_algorithm sha256 \
		--salt "$AVB_SALT" \
		--algorithm NONE >/dev/null
	[ "$(stat -c %s "$out_path")" = "$PARTITION_SIZE" ] ||
		{ echo "build.sh: $out_path size mismatch after AVB footer" >&2; exit 1; }
}

verify_image() {
	local path=$1
	run_python - "$path" "$AVB_PARTITION_NAME" "$LZ4" <<'PY'
import hashlib, struct, subprocess, sys

path, expected_name, lz4_cmd = sys.argv[1:4]
PARTITION_SIZE = 104857600
PAGE = 4096
LZ4_LEGACY_MAGIC = b"\x02\x21\x4c\x18"
img = open(path, "rb").read()
assert len(img) == PARTITION_SIZE, (len(img), PARTITION_SIZE)
assert len(img) % PAGE == 0, len(img)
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
raw_size = PAGE + ((rsize + PAGE - 1) // PAGE) * PAGE
assert raw_size <= PARTITION_SIZE - 65536, raw_size
ram = img[PAGE:PAGE + rsize]
assert ram[:4] == LZ4_LEGACY_MAGIC, (
    "ramdisk is not LZ4 legacy: first4=%s" % ram[:4].hex())
proc = subprocess.run([lz4_cmd, "-dc"], input=ram, capture_output=True)
assert proc.returncode == 0, (
    "lz4 legacy decode failed rc=%d: %s"
    % (proc.returncode, proc.stderr.decode(errors="replace")))
cpio = proc.stdout

def parse_newc(data):
    entries = {}
    i = 0
    while i + 110 <= len(data):
        assert data[i:i + 6] == b"070701", ("bad cpio magic at", i)
        fields = [int(data[i + 6 + 8 * k:i + 6 + 8 * (k + 1)], 16)
                  for k in range(13)]
        mode = fields[1]
        size = fields[6]
        rdevmajor = fields[9]
        rdevminor = fields[10]
        namesize = fields[11]
        name_start = i + 110
        name = data[name_start:name_start + namesize - 1].decode()
        data_start = (name_start + namesize + 3) & ~3
        payload = data[data_start:data_start + size]
        entries[name] = (mode, payload, rdevmajor, rdevminor)
        if name == "TRAILER!!!":
            break
        i = (data_start + size + 3) & ~3
    return entries

files = parse_newc(cpio)
for d in ("dev", "proc", "sys"):
    assert d in files, "missing cpio directory %s" % d
    assert (files[d][0] & 0o170000) == 0o040000, (d, oct(files[d][0]))
for node, rmaj, rmin in (("dev/console", 5, 1), ("dev/kmsg", 1, 11),
                         ("dev/null", 1, 3)):
    assert node in files, "missing cpio device node %s" % node
    mode, payload, major, minor = files[node]
    assert (mode & 0o170000) == 0o020000, (node, oct(mode))
    assert (major, minor) == (rmaj, rmin), (node, major, minor)
    assert payload == b"", node
assert "init" in files, "missing cpio init"
imode, init_data, _, _ = files["init"]
assert (imode & 0o777) == 0o755, oct(imode)
assert init_data[:4] == b"\x7fELF" and init_data[4] == 2 and init_data[5] == 1, \
    "init is not a 64-bit little-endian ELF"
assert struct.unpack_from("<H", init_data, 18)[0] == 183, \
    "init is not an aarch64 ELF"

magic, fver_major, fver_minor, orig_size, vbmeta_offset, vbmeta_size = \
    struct.unpack_from(">4s2L3Q", img, PARTITION_SIZE - 64)
assert magic == b"AVBf", magic
assert (fver_major, fver_minor) == (1, 0), (fver_major, fver_minor)
assert orig_size == raw_size, (orig_size, raw_size)
assert orig_size % PAGE == 0, orig_size
assert vbmeta_offset == orig_size, (vbmeta_offset, orig_size)
assert vbmeta_size > 0, vbmeta_size
assert vbmeta_offset + vbmeta_size <= PARTITION_SIZE - 64

vh = img[vbmeta_offset:vbmeta_offset + 256]
assert vh[:4] == b"AVB0", vh[:4]
req_major, req_minor, auth_size, aux_size, alg_type = \
    struct.unpack_from(">2L2QL", vh, 4)
assert alg_type == 0, "vbmeta algorithm not NONE: %d" % alg_type
hash_off, hash_size, sig_off, sig_size, pk_off, pk_size, pkm_off, pkm_size = \
    struct.unpack_from(">8Q", vh, 32)
desc_off, desc_size = struct.unpack_from(">2Q", vh, 96)
rollback_index = struct.unpack_from(">Q", vh, 112)[0]
flags, rollback_index_location = struct.unpack_from(">2L", vh, 120)
assert auth_size == 0, auth_size
assert hash_size == 0 and sig_size == 0, (hash_size, sig_size)
assert pk_size == 0, pk_size
assert vbmeta_offset + 256 + aux_size <= PARTITION_SIZE - 64
desc_abs = vbmeta_offset + 256 + auth_size + desc_off
desc_end = desc_abs + desc_size
assert desc_end <= vbmeta_offset + 256 + auth_size + aux_size
p = desc_abs
hash_descs = 0
while p < desc_end:
    assert p + 16 <= desc_end
    tag, nbytes = struct.unpack_from(">QQ", img, p)
    assert nbytes >= 8 and p + 16 + nbytes <= desc_end
    if tag == 2:
        dsize, = struct.unpack_from(">Q", img, p + 16)
        halg = img[p + 24:p + 56].rstrip(b"\0").decode("ascii")
        plen, slen, dlen, dflags = struct.unpack_from(">4L", img, p + 56)
        assert halg == "sha256", halg
        assert dlen == 32, dlen
        body = p + 132
        name = img[body:body + plen].decode("utf-8")
        salt = img[body + plen:body + plen + slen]
        digest = img[body + plen + slen:body + plen + slen + dlen]
        assert dsize == orig_size, (dsize, orig_size)
        assert name == expected_name, (name, expected_name)
        assert dflags == 0, dflags
        assert slen == 32, slen
        calc = hashlib.sha256(salt + img[:dsize]).digest()
        assert calc == digest, "AVB hash digest mismatch"
        hash_descs += 1
    p += 16 + nbytes
assert p == desc_end, (p, desc_end)
assert hash_descs == 1, hash_descs
print("image verify OK: %s size=%d kernel_size=0 ramdisk=%d raw=%d header_v=%d ramdisk_format=lz4-legacy first4=%s avb_footer=1 vbmeta_offset=%d vbmeta_size=%d alg=NONE partition=%s salt=%s sha256=%s" %
      (path, len(img), rsize, raw_size, hver, ram[:4].hex(),
       vbmeta_offset, vbmeta_size, expected_name, salt.hex(),
       hashlib.sha256(img).hexdigest()))
PY
	# avbtool verify_image looks for <partition_name>.img next to the image.
	local avbdir="$WORK/avb-verify"
	mkdir -p "$avbdir"
	ln -sfn "$(cd "$(dirname -- "$path")" && pwd)/$(basename -- "$path")" \
		"$avbdir/$AVB_PARTITION_NAME.img"
	local vout
	if ! vout=$("$AVBTOOL" verify_image --image "$avbdir/$AVB_PARTITION_NAME.img" 2>&1); then
		printf '%s\n' "$vout" >&2
		echo "build.sh: avbtool verify_image failed for $path" >&2
		exit 1
	fi
	printf '%s\n' "$vout"
	printf '%s\n' "$vout" | grep -q "Successfully verified footer and NONE vbmeta struct" ||
		{ echo "build.sh: avbtool did not verify NONE vbmeta footer for $path" >&2; exit 1; }
	printf '%s\n' "$vout" | grep -q "Successfully verified sha256 hash" ||
		{ echo "build.sh: avbtool did not verify sha256 hash for $path" >&2; exit 1; }
}

echo "==> compiling static aarch64 inits (dry-run and write-enabled)"
compile_init "$WORK/init-dryrun" -DSLOTSWITCHER_DRYRUN_IMAGE=1
compile_init "$WORK/init-write" -DSLOTSWITCHER_WRITE_IMAGE=1

echo "==> packing deterministic newc initramfs compressed as LZ4 legacy"
pack_initramfs "$WORK/init-dryrun" "$WORK/ramdisk-dryrun.cpio" "$WORK/ramdisk-dryrun.lz4"
pack_initramfs "$WORK/init-write" "$WORK/ramdisk-write.cpio" "$WORK/ramdisk-write.lz4"

echo "==> building 100MiB v4 kernel-less recovery images with AVB NONE footer"
make_image "$WORK/ramdisk-dryrun.lz4" "$WORK/recovery-slot-switch-dryrun.img"
make_image "$WORK/ramdisk-write.lz4" "$WORK/recovery-slot-switch-write.img"

echo "==> verifying image headers, ramdisks, AVB footer and vbmeta"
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
		--avbtool "$AVBTOOL"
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
