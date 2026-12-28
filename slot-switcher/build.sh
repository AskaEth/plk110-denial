#!/usr/bin/env bash
# Reproducible build for the PLK110 (OnePlus 15) minimal slot-switch recovery
# ramdisk. Produces recovery-slot-switch.img: Android boot header v4 with
# kernel_size=0 and a gzip-compressed initramfs containing one static aarch64
# /init binary. No Android userspace, kernel image, vendor files, or device
# access is involved.
#
# Usage: build.sh [--output DIR] [--test] [--clean]
# Environment: CC_AARCH64 (default aarch64-linux-gnu-gcc),
#              CC_HOST (default cc), PYTHON (default python3).
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
CC_AARCH64=${CC_AARCH64:-aarch64-linux-gnu-gcc}
CC_HOST=${CC_HOST:-cc}
PYTHON=${PYTHON:-python3}
OUTPUT_DIR=${OUTPUT_DIR:-$PWD}
RUN_TESTS=0
CLEAN=0

EOF_USAGE=$(cat <<'EOF'
Usage: build.sh [--output DIR] [--test] [--clean]
  --output DIR   write recovery-slot-switch.img and SHA256SUMS here (default $PWD)
  --test         also run tests/run_tests.py (host + qemu-aarch64 + image)
  --clean        remove the temporary build directory after building
EOF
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

command -v "$CC_AARCH64" >/dev/null 2>&1 ||
	{ echo "build.sh: missing aarch64 cross compiler: $CC_AARCH64" >&2; exit 1; }
command -v "$PYTHON" >/dev/null 2>&1 ||
	{ echo "build.sh: missing $PYTHON" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/slot-switch-build.XXXXXX")
cleanup() {
	if [ "$CLEAN" = 1 ]; then
		rm -rf "$WORK"
	fi
}
trap cleanup EXIT

mkdir -p "$WORK/rootfs/dev" "$WORK/rootfs/proc" "$WORK/rootfs/sys"

echo "==> compiling static aarch64 init"
"$CC_AARCH64" -O2 -static -s -Wall -Wextra -Wno-format-truncation \
	-Wl,--build-id=none \
	-I "$SCRIPT_DIR/src" -o "$WORK/rootfs/init" "$SCRIPT_DIR/src/slot-switch.c"
chmod 0755 "$WORK/rootfs/init"
file "$WORK/rootfs/init" | grep -q "ARM aarch64" ||
	{ echo "build.sh: init is not aarch64" >&2; exit 1; }
if command -v readelf >/dev/null 2>&1; then
	if readelf -lW "$WORK/rootfs/init" | grep -q INTERP; then
		echo "build.sh: init is not static (PT_INTERP present)" >&2
		exit 1
	fi
fi

echo "==> packing deterministic gzip initramfs (newc)"
"$PYTHON" - "$WORK/rootfs" "$WORK/rootfs.cpio" "$WORK/ramdisk.gz" <<'PY'
import gzip, os, sys

root, cpio_path, gz_path = sys.argv[1:4]

def newc_entry(name, mode, data=b"", ino=0):
    # mode already includes the file type bits (0o040000 dir, 0o100000 file)
    namesize = len(name.encode()) + 1
    fields = [
        ino, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, namesize, 0,
    ]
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
init_data = open(os.path.join(root, "init"), "rb").read()
entries.append(("init", 0o100755, init_data))
blob = bytearray()
for ino, (name, mode, data) in enumerate(entries, start=1):
    blob += newc_entry(name, mode, data, ino=ino)
blob += newc_entry("TRAILER!!!", 0, b"", ino=0)
open(cpio_path, "wb").write(blob)
with open(cpio_path, "rb") as src, open(gz_path, "wb") as raw:
    with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0, compresslevel=9) as gz:
        gz.write(src.read())
PY

echo "==> building v4 kernel-less recovery image"
"$PYTHON" - "$WORK/ramdisk.gz" "$WORK/recovery-slot-switch.img" <<'PY'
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
# cmdline (1536 bytes at 44) and signature_size (at 1580) stay zero
img = bytearray(hdr)
img += ramdisk
pad = (-len(img)) % PAGE
img += b"\0" * pad
assert len(img) <= 100 * 1024 * 1024, "image exceeds 100MiB recovery partition"
open(out_path, "wb").write(img)
print("ramdisk=%d image=%d pages=%d" % (len(ramdisk), len(img), len(img) // PAGE))
PY

echo "==> verifying image header and ramdisk"
"$PYTHON" - "$WORK/recovery-slot-switch.img" <<'PY'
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
print("image verify OK: kernel_size=0 ramdisk=%d header_v=%d sha256=%s" %
      (rsize, hver, hashlib.sha256(img).hexdigest()))
PY

mkdir -p "$OUTPUT_DIR"
cp -f "$WORK/recovery-slot-switch.img" "$OUTPUT_DIR/recovery-slot-switch.img"
(
	cd "$OUTPUT_DIR"
	sha256sum recovery-slot-switch.img > SHA256SUMS
	ls -l recovery-slot-switch.img
	cat SHA256SUMS
)

if [ "$RUN_TESTS" = 1 ]; then
	echo "==> building host test binary and running offline tests"
	"$CC_HOST" -O2 -Wall -Wextra -Wno-format-truncation \
		-I "$SCRIPT_DIR/src" -o "$WORK/slot-switch-host" \
		"$SCRIPT_DIR/src/slot-switch.c"
	"$PYTHON" "$SCRIPT_DIR/tests/run_tests.py" \
		--host "$WORK/slot-switch-host" \
		--arm64 "$WORK/rootfs/init" \
		--image "$OUTPUT_DIR/recovery-slot-switch.img"
fi
echo "done: $OUTPUT_DIR/recovery-slot-switch.img"
