#!/usr/bin/env bash
# Repack an existing init_boot.img with scripts/initramfs-init-extroot, the
# early userspace variant for the external USB root experiment. The template's
# ramdisk binaries, header version/AVB salt and properties are preserved;
# /init is replaced and the static /early-kmsg-reader helper is added. Never
# talks to the device.
#
# Usage: build-init-boot-extroot.sh --template INIT_BOOT.img --output OUT.img
#                                   [--init FILE] [--android-gki PATH]
#                                   [--evidence DIR] [--template-sha256 HEX]
#                                   [--helper FILE] [--helper-cc CMD]
#
# Defaults:
#   INIT         $SCRIPT_DIR/initramfs-init-extroot
#   ANDROID_GKI  $ANDROID_GKI, else $KERNEL_SRC/devices/boot/android-gki
#   HELPER       compiled from the source embedded below with HELPER_CC,
#                else clang --target=aarch64-linux-gnu, else
#                aarch64-linux-gnu-gcc
#
# Needs unpack_bootimg and avbtool in PATH (TOOLS_PATH), lz4, cpio, python3,
# and an aarch64 cross compiler unless --helper supplies a prebuilt static
# executable.
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: build-init-boot-extroot.sh --template INIT_BOOT.img --output OUT.img
                                  [--init FILE] [--android-gki PATH]
                                  [--evidence DIR] [--template-sha256 HEX]
                                  [--helper FILE] [--helper-cc CMD]

Repack the template init_boot.img (e.g. the official Denial init_boot.img)
with scripts/initramfs-init-extroot as /init and a static aarch64
/early-kmsg-reader (built from the embedded source, or --helper FILE),
keeping every other ramdisk file and the template header/AVB properties.
Does not access a device.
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
helper_file=
helper_cc=${HELPER_CC:-}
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
	--helper)
		[ "$#" -ge 2 ] || die "--helper requires a file"
		helper_file=$2
		shift 2
		;;
	--helper-cc)
		[ "$#" -ge 2 ] || die "--helper-cc requires a command"
		helper_cc=$2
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
if [ -n "$helper_file" ]; then
	[ -f "$helper_file" ] && [ -r "$helper_file" ] || die "helper not found or unreadable: $helper_file"
fi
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
[ ! -e "$work/orig-root/early-kmsg-reader" ] ||
	die "template ramdisk already has /early-kmsg-reader"
install -m 755 "$init_file" "$work/root/init"

# The early-kmsg reader: follows /dev/kmsg and appends every record to the
# log fd 9 inherited from init. Freestanding (raw syscalls, no libc), so it
# survives switch_root with no dependency on the old or new root binaries.
helper_src=$work/early-kmsg-reader.c
cat > "$helper_src" <<'HELPER_SOURCE'
/* early-kmsg-reader: follow /dev/kmsg and append each record to fd 9.
 * Static, freestanding (raw syscalls, no libc), so it survives switch_root
 * with no dependency on old or new root binaries. */
typedef unsigned long u64;
typedef long i64;

#if defined(__aarch64__)
#define SYS_read 63
#define SYS_write 64
#define SYS_openat 56
#define SYS_nanosleep 101
#define SYS_getpid 172
static i64 sys4(i64 n, i64 a, i64 b, i64 c, i64 d)
{
	register i64 x0 __asm__("x0") = a;
	register i64 x1 __asm__("x1") = b;
	register i64 x2 __asm__("x2") = c;
	register i64 x3 __asm__("x3") = d;
	register i64 x8 __asm__("x8") = n;
	__asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x3), "r"(x8) : "memory");
	return x0;
}
static i64 sys3(i64 n, i64 a, i64 b, i64 c) { return sys4(n, a, b, c, 0); }
static i64 sys2(i64 n, i64 a, i64 b) { return sys4(n, a, b, 0, 0); }
static i64 sys1(i64 n, i64 a) { return sys4(n, a, 0, 0, 0); }
__asm__(".global _start\n_start:\n ldr x0, [sp]\n add x1, sp, #8\n bl cmain\n mov x0, x0\n mov x8, #93\n svc #0\n");
#elif defined(__x86_64__)
#define SYS_read 0
#define SYS_write 1
#define SYS_nanosleep 35
#define SYS_getpid 39
#define SYS_openat 257
static i64 sys4(i64 n, i64 a, i64 b, i64 c, i64 d)
{
	i64 ret;
	register i64 r10 __asm__("r10") = d;
	__asm__ volatile("syscall" : "=a"(ret) : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10) : "rcx", "r11", "memory");
	return ret;
}
static i64 sys3(i64 n, i64 a, i64 b, i64 c) { return sys4(n, a, b, c, 0); }
static i64 sys2(i64 n, i64 a, i64 b) { return sys4(n, a, b, 0, 0); }
static i64 sys1(i64 n, i64 a) { return sys4(n, a, 0, 0, 0); }
__asm__(".global _start\n_start:\n xor %rbp, %rbp\n mov (%rsp), %rdi\n lea 8(%rsp), %rsi\n call cmain\n mov %eax, %edi\n mov $60, %eax\n syscall\n");
#else
#error "unsupported architecture"
#endif

#define AT_FDCWD (-100)
#define O_RDONLY 0
#define EBADF 9
#define EAGAIN 11
#define EINTR 4
#define EINVAL 22
#define EPIPE 32

static void delay(i64 ms)
{
	u64 ts[2];
	ts[0] = ms / 1000;
	ts[1] = (u64)(ms % 1000) * 1000000UL;
	sys2(SYS_nanosleep, (i64)ts, 0);
}

static char *append_str(char *p, const char *s)
{
	while (*s)
		*p++ = *s++;
	return p;
}

static char *append_num(char *p, long v)
{
	char tmp[24];
	int n = 0;
	if (v < 0) {
		*p++ = '-';
		v = -v;
	}
	do {
		tmp[n++] = (char)('0' + v % 10);
		v /= 10;
	} while (v);
	while (n)
		*p++ = tmp[--n];
	return p;
}

static void write_all(int fd, const char *buf, unsigned long len)
{
	unsigned long off = 0;
	int fails = 0;
	while (off < len) {
		i64 r = sys3(SYS_write, fd, (i64)(buf + off), (i64)(len - off));
		if (r > 0) {
			off += (unsigned long)r;
			fails = 0;
		} else if (r == -EINTR) {
			continue;
		} else if (r == -EAGAIN || r == -EPIPE) {
			if (++fails > 100)
				return;
			delay(10);
		} else if (r == -EBADF) {
			return;
		} else {
			/* ENOSPC / EROFS while shutting down: back off, keep trying. */
			if (++fails > 600)
				return;
			delay(100);
		}
	}
}

__attribute__((used)) int cmain(long argc, char **argv)
{
	const char *kmsg = "/dev/kmsg";
	static char buf[16384];
	static char small[4096];
	int fd, logfd = 9, fails = 0;
	i64 pid;

	/* argv[1] overrides the kmsg path for offline tests. */
	if (argc > 1 && argv[argc - 1] && argv[argc - 1][0])
		kmsg = argv[argc - 1];

	/* Fail loudly (exit) if the log fd was not handed over. */
	if (sys3(SYS_write, logfd, (i64)"", 0) == -EBADF)
		return 1;

	fd = -1;
	for (int i = 0; i < 50; i++) {
		fd = (int)sys4(SYS_openat, AT_FDCWD, (i64)kmsg, O_RDONLY, 0);
		if (fd >= 0)
			break;
		delay(100);
	}
	if (fd < 0)
		return 1;

	pid = sys1(SYS_getpid, 0);
	{
		char *p = small;
		p = append_str(p, "=== phone-init: early-kmsg reader following (pid ");
		p = append_num(p, (long)pid);
		p = append_str(p, ") ===\n");
		write_all(logfd, small, (unsigned long)(p - small));
	}

	for (;;) {
		i64 r = sys3(SYS_read, fd, (i64)buf, (i64)sizeof(buf));
		if (r > 0) {
			write_all(logfd, buf, (unsigned long)r);
			fails = 0;
		} else if (r == -EINTR) {
			continue;
		} else if (r == -EPIPE) {
			/* Ring buffer overrun: next read continues. */
			continue;
		} else if (r == -EINVAL) {
			/* Should not happen with a 16 KiB buffer; back off. */
			delay(100);
		} else if (r == -EAGAIN) {
			delay(20);
		} else if (r == 0) {
			delay(20);
		} else {
			/* Device gone or transient error: retry, but don't spin. */
			if (++fails > 600)
				return 1;
			delay(100);
		}
	}
}
HELPER_SOURCE

validate_helper() {
	python3 - "$1" <<'PY'
import struct, sys
b = open(sys.argv[1], "rb").read()
if len(b) < 64 or b[:4] != b"\x7fELF" or b[4] != 2 or b[5] != 1:
    sys.exit("helper is not a little-endian ELF64 binary")
etype, emachine = struct.unpack_from("<HH", b, 16)
if emachine != 183:
    sys.exit("helper is not aarch64 (e_machine=%d)" % emachine)
if etype not in (2, 3):
    sys.exit("helper has unexpected e_type %d" % etype)
phoff = struct.unpack_from("<Q", b, 32)[0]
phentsize, phnum = struct.unpack_from("<HH", b, 54)
for i in range(phnum):
    off = phoff + i * phentsize
    if struct.unpack_from("<I", b, off)[0] == 3:
        sys.exit("helper has a PT_INTERP dynamic loader")
print("helper ok: %s aarch64, %d bytes" % ("static-pie" if etype == 3 else "static-exec", len(b)))
PY
}

if [ -n "$helper_file" ]; then
	info "Using prebuilt early-kmsg-reader: $helper_file"
	install -m 755 "$helper_file" "$work/early-kmsg-reader"
else
	if [ -z "$helper_cc" ]; then
		if command -v clang >/dev/null 2>&1; then
			helper_cc="clang --target=aarch64-linux-gnu"
		elif command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
			helper_cc=aarch64-linux-gnu-gcc
		else
			die "no aarch64 cross compiler found (set HELPER_CC or pass --helper FILE)"
		fi
	fi
	info "Compiling static aarch64 early-kmsg-reader ($helper_cc)"
	case " $helper_cc " in
	*clang*)
		$helper_cc -nostdlib -fPIE -ffreestanding -fno-builtin \
			-fno-stack-protector -fno-asynchronous-unwind-tables -Os \
			-Wl,--build-id=none -Wl,-e,_start -Wl,-pie \
			-Wl,--no-dynamic-linker -Wl,-s \
			-o "$work/early-kmsg-reader" "$helper_src"
		;;
	*)
		$helper_cc -nostdlib -fPIE -ffreestanding -fno-builtin \
			-fno-stack-protector -fno-asynchronous-unwind-tables -Os \
			-Wl,--build-id=none -Wl,-e,_start -Wl,--no-dynamic-linker \
			-static-pie -s \
			-o "$work/early-kmsg-reader" "$helper_src"
		;;
	esac
fi
validate_helper "$work/early-kmsg-reader" ||
	die "early-kmsg-reader failed ELF validation"
helper_sha=$(sha256sum "$work/early-kmsg-reader" | cut -d' ' -f1)
install -m 755 "$work/early-kmsg-reader" "$work/root/early-kmsg-reader"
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
cmp -s "$work/verify-root/early-kmsg-reader" "$work/early-kmsg-reader" ||
	die "packed /early-kmsg-reader differs from the built helper"

changed=$(cd "$work/orig-root" && find . | LC_ALL=C sort | while read -r f; do
	[ -f "$f" ] || continue
	cmp -s "$f" "$work/root/$f" || printf '%s\n' "$f"
done)
[ "$changed" = "./init" ] || die "unexpected changed ramdisk files: ${changed:-none}"
added=$(cd "$work/root" && find . | LC_ALL=C sort | while read -r f; do
	[ -f "$f" ] || continue
	[ -e "$work/orig-root/$f" ] || printf '%s\n' "$f"
done)
[ "$added" = "./early-kmsg-reader" ] ||
	die "unexpected added ramdisk files: ${added:-none}"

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
		echo "helper_source: embedded early-kmsg-reader.c"
		echo "helper_sha256: $helper_sha"
		echo "helper_size: $(stat -c %s "$work/early-kmsg-reader")"
		echo "output: $output"
		echo "output_sha256: $out_sha"
		echo "output_size: $(stat -c %s "$output")"
		echo "changed_ramdisk_files: $(printf '%s\n' "$changed" | tr '\n' ' ' | sed 's/ *$//')"
		echo "added_ramdisk_files: $(printf '%s\n' "$added" | tr '\n' ' ' | sed 's/ *$//')"
	} > "$evidence/init-boot-extroot.txt"
	out_abs=$(cd "$(dirname -- "$output")" && pwd)/$(basename -- "$output")
	ev_abs=$(cd "$evidence" && pwd)
	rel=$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$out_abs" "$ev_abs")
	printf '%s  %s\n' "$out_sha" "$rel" > "$evidence/SHA256SUMS"
fi

printf '%s  %s\n' "$out_sha" "$output"
