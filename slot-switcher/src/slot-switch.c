/*
 * PLK110 (OnePlus 15) minimal A/B slot-switch recovery init.
 *
 * Runs from a kernel-less recovery ramdisk combined with the active slot's
 * boot kernel (Denial Linux or Android GKI). It detects the running slot,
 * validates the Qualcomm GPT slot metadata, waits a short countdown, switches
 * the active slot A<->B exactly the way the vendor boot control HAL does
 * (GPT attribute byte at entry offset 54, type GUID swap, primary+backup GPT
 * CRCs, UFS BOOT_LU_EN query attribute), verifies the write, and reboots.
 *
 * Only depends on the Linux kernel: static binary, raw syscalls/ioctls, no
 * Android userspace, no display/touch requirement. Console output goes to
 * /dev/console, tty0, serial ttys and /dev/kmsg; a best-effort framebuffer
 * text renderer draws to /dev/fb0 when available. Every log line is also
 * appended (with fsync + read-back) to /var/log/slot-switcher.log on the
 * external SSD ext4 partition named "denial" (PARTNAME=denial) when present,
 * forcing the USB role switch to host and waiting up to 10s for it, so
 * black-screen failures remain diagnosable across reboots.
 *
 * The default build is write-enabled and supports --dry-run; the dedicated
 * dry-run image is compiled with -DSLOTSWITCHER_DRYRUN_IMAGE=1: it never
 * writes GPT/UFS state and never reboots.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <endian.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <limits.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <linux/bsg.h>
#include <linux/fb.h>
#include <linux/reboot.h>
#include <scsi/scsi_bsg_ufs.h>
#include <scsi/sg.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/utsname.h>

#include "font8x8.h"

#ifndef SG_IO
#define SG_IO 0x2285
#endif

#ifndef BLKSSZGET
#define BLKSSZGET 0x1268
#endif
#ifndef BLKGETSIZE64
#define BLKGETSIZE64 0x80081272
#endif

#define ARRAY_SIZE(x) (sizeof(x) / sizeof((x)[0]))

/* GPT */
#define GPT_SIG "EFI PART"
#define GPT_ENTRY_ATTR_OFF 48
#define GPT_ENTRY_NAME_OFF 56
#define GPT_ENTRY_NAME_LEN 72
#define GPT_HEADER_CRC_OFF 16
#define GPT_ENTRY_LBA_OFF 72
#define GPT_ENTRY_COUNT_OFF 80
#define GPT_ENTRY_SIZE_OFF 84
#define GPT_ENTRY_CRC_OFF 88
#define AB_FLAG_OFFSET 54 /* bits 48..55 of the GPT entry attribute field */

/* Qualcomm A/B slot byte bits (from vendor gpt-utils.h and HAL disassembly) */
#define AB_ATTR_ACTIVE 0x04
#define AB_ATTR_SUCCESSFUL 0x40
#define AB_ATTR_UNBOOTABLE 0x80
#define AB_SLOT_ACTIVE_VAL 0x3F /* pri 3, active, retry 7, not successful */
#define AB_SLOT_FRESH_BITS 0x3F

/* The 84 partition prefixes in the PLK110 vendor boot HAL (AB_PTN_LIST). */
static const char *const ab_ptn_list[] = {
	"xbl", "xbl_config", "multiimgoem", "multiimgqti", "tme_fw",
	"tme_seq_patch", "tme_cfg", "xbl_ac_config", "sbl1", "rpm", "tz",
	"aboot", "abl", "hyp", "lksecapp", "keymaster", "cmnlib", "cmnlib32",
	"cmnlib64", "pmic", "apdp", "devcfg", "hosd", "keystore", "msadp",
	"mdtp", "mdtpsecapp", "dsp", "aop", "qupfw", "vbmeta", "dtbo",
	"imagefv", "ImageFv", "vm-bootsys", "shrm", "cpucp", "uefi",
	"aop_config", "uefisecapp", "featenabler", "vendor_boot", "recovery",
	"qweslicstore", "xbl_ramdump", "init_boot", "cpucp_dtb", "pvmfw",
	"spuservice", "soccp_debug", "soccp_dcd", "pdp", "pdp_cdb", "dcp",
	"secretkeeper", "soccp", "tz_ac_config", "tz_qti_config",
	"hyp_ac_config", "ipafw", "fsg", "vbmeta_system", "prov", "spss",
	"storsec", "logo", "mdm1m9kefs3", "nvdef", "oem", "storesec",
	"systeminfo", "hidden", "cda", "dto", "aes", "laf", "splash",
	"bootlocker", "boot", "system", "vendor", "odm", "modem", "bluetooth",
};
_Static_assert(ARRAY_SIZE(ab_ptn_list) == 84, "AB_PTN_LIST changed");

/* Partitions skipped for UFS by set_active_boot_slot; the boot LUN query
 * selects the xbl chain instead. Note the list has "tme_cfg"; PLK110's GPT
 * partition is "tme_config", so it is intentionally not touched, matching
 * the vendor HAL. */
static const char *const ufs_boot_lun_ptns[] = {
	"xbl", "xbl_config", "xbl_ac_config", "tme_cfg", "tme_fw",
	"tme_seq_patch", "multiimgoem", "multiimgqti",
};

/* UFS query constants (include/ufs/ufs.h, qbootctl ufs-bsg.h) */
#define UTP_UPIU_QUERY_REQ 0x16
#define QUERY_REQ_FUNC_STD_READ 0x01
#define QUERY_REQ_FUNC_STD_WRITE 0x81
#define QUERY_REQ_OP_READ_ATTR 0x3
#define QUERY_REQ_OP_WRITE_ATTR 0x4
#define QUERY_ATTR_IDN_BOOT_LU_EN 0x00

#ifndef SLOTSWITCHER_DRYRUN_IMAGE
#define SLOTSWITCHER_DRYRUN_IMAGE 0
#endif
#ifndef SLOTSWITCHER_WRITE_IMAGE
#define SLOTSWITCHER_WRITE_IMAGE 0
#endif

#define BOOT_LUN_A_ID 1
#define BOOT_LUN_B_ID 2

#define MAX_DISKS 16
#define MAX_PARTS 512
#define MAX_PAIRS 128
#define MAX_SCREEN_LINES 128

/* ------------------------------------------------------------------ */
/* Options and sysroot */
static char g_root[PATH_MAX];
static int g_delay = 5;
static int g_target_opt = 0; /* 0=toggle, 'a', 'b' */
static bool g_dry_run = SLOTSWITCHER_DRYRUN_IMAGE ? true : false;
static bool g_dryrun_locked = SLOTSWITCHER_DRYRUN_IMAGE ? true : false;
static bool g_no_reboot;
static bool g_no_fb;
static bool g_no_boot_lun;
static bool g_simulate_readback_fail;
static bool g_force;
static int g_log_wait = 10;
static int g_simulate_boot_lun_fail = 0; /* 1=target only, 2=all */
static bool g_simulate_boot_lun_readback_fail;
static bool g_boot_lun_sim_failed_once;
static char g_boot_lun_file[PATH_MAX];
static char g_persist_log_file[PATH_MAX];

static void path_at(const char *rel, char *buf, size_t n)
{
	snprintf(buf, n, "%s%s", g_root, rel);
}

/* ------------------------------------------------------------------ */
/* Logging + best-effort framebuffer console */
static int log_fds[16];
static int log_nfds;
static int kmsg_fd = -1;
static int pmsg_fd = -1;

/* Persistent log file on the external Denial ext4 partition. */
static int persist_fd = -1;
static bool persist_mounted;
static bool persist_write_failed;
static char persist_mount_dir[PATH_MAX];

/* Lines logged before the SSD log is open are buffered with their boottime
 * timestamps and flushed once the file is opened, so early /init progress is
 * preserved even if the run stops before or while waiting for the SSD. */
#define PERSIST_BACKLOG_MAX 128
#define PERSIST_LINE_MAX 512
struct persist_backlog_line {
	char ts[32];
	char text[PERSIST_LINE_MAX];
};
static struct persist_backlog_line persist_backlog[PERSIST_BACKLOG_MAX];
static int persist_backlog_n;
static bool persist_backlog_dropped;

static void persist_write_line(const char *line);
static void log_line(const char *fmt, ...);
static int read_text_file(const char *rel, char *buf, size_t n);

static char screen_lines[MAX_SCREEN_LINES][192];
static int screen_n;
static int screen_start;

struct fb_state {
	int fd;
	uint8_t *mem;
	size_t len;
	uint32_t xres, yres, line_length;
	uint32_t bpp;
	uint32_t scale;
	uint32_t cols, rows;
	uint32_t drawn_rows;
	uint32_t fg, bg;
};

static struct fb_state fb;
static bool fb_active;

static int add_fd_unique(int fd)
{
	struct stat st;
	if (fd < 0)
		return -1;
	if (fstat(fd, &st) == 0) {
		for (int i = 0; i < log_nfds; i++) {
			struct stat other;
			if (fstat(log_fds[i], &other) == 0 &&
			    other.st_rdev == st.st_rdev &&
			    other.st_ino == st.st_ino &&
			    other.st_dev == st.st_dev) {
				return -1;
			}
		}
	}
	if (log_nfds < (int)ARRAY_SIZE(log_fds)) {
		log_fds[log_nfds++] = fd;
		return 0;
	}
	return -1;
}

static void fb_clear_screen(void)
{
	if (!fb_active || !fb.mem)
		return;
	if (fb.bpp == 32) {
		uint32_t *p = (uint32_t *)fb.mem;
		size_t n = (size_t)fb.line_length * fb.yres / 4;
		for (size_t i = 0; i < n; i++)
			p[i] = fb.bg;
	} else if (fb.bpp == 16) {
		uint16_t *p = (uint16_t *)fb.mem;
		size_t n = (size_t)fb.line_length * fb.yres / 2;
		for (size_t i = 0; i < n; i++)
			p[i] = (uint16_t)fb.bg;
	} else {
		memset(fb.mem, 0, fb.len);
	}
	fb.drawn_rows = 0;
}

static inline void fb_pixel(uint32_t x, uint32_t y, uint32_t color)
{
	if (x >= fb.xres || y >= fb.yres)
		return;
	uint8_t *row = fb.mem + (size_t)y * fb.line_length;
	if (fb.bpp == 32) {
		((uint32_t *)row)[x] = color;
	} else if (fb.bpp == 16) {
		((uint16_t *)row)[x] = (uint16_t)color;
	} else if (fb.bpp == 24) {
		row[x * 3 + 0] = color & 0xff;
		row[x * 3 + 1] = (color >> 8) & 0xff;
		row[x * 3 + 2] = (color >> 16) & 0xff;
	}
}

static void fb_draw_text_row(uint32_t row, const char *text)
{
	if (!fb_active || row >= fb.rows)
		return;
	uint32_t cell_w = 8 * fb.scale;
	uint32_t cell_h = 8 * fb.scale + 2;
	uint32_t px = 0, py = row * cell_h;
	for (const char *s = text; *s && px < fb.cols; s++, px++) {
		unsigned char ch = (unsigned char)*s;
		if (ch < 0x20 || ch > 0x7e)
			ch = '?';
		const unsigned char *glyph = font8x8[ch - 0x20];
		for (int gy = 0; gy < 8; gy++) {
			unsigned bits = glyph[gy];
			for (int gx = 0; gx < 8; gx++) {
				if (!(bits & (0x80u >> gx)))
					continue;
				for (uint32_t dy = 0; dy < fb.scale; dy++)
					for (uint32_t dx = 0; dx < fb.scale; dx++)
						fb_pixel(px * cell_w + gx * fb.scale + dx,
							 py + gy * fb.scale + dy,
							 fb.fg);
			}
		}
	}
}

static void fb_redraw_visible(void)
{
	if (!fb_active)
		return;
	/* Wrap each log line to the screen width, then show the last rows. */
	static char wrapped[256][128];
	int nw = 0;
	uint32_t cols = fb.cols ? fb.cols : 1;
	for (int i = 0; i < screen_n && nw < (int)ARRAY_SIZE(wrapped); i++) {
		const char *s = screen_lines[i];
		size_t len = strlen(s);
		if (len == 0) {
			wrapped[nw++][0] = '\0';
			continue;
		}
		for (size_t off = 0; off < len && nw < (int)ARRAY_SIZE(wrapped);
		     off += cols) {
			size_t chunk = len - off;
			if (chunk > cols)
				chunk = cols;
			if (chunk >= sizeof(wrapped[0]))
				chunk = sizeof(wrapped[0]) - 1;
			memcpy(wrapped[nw], s + off, chunk);
			wrapped[nw][chunk] = '\0';
			nw++;
		}
	}
	int rows = (int)fb.rows;
	int first = nw > rows ? nw - rows : 0;
	fb_clear_screen();
	for (int i = first; i < nw; i++)
		fb_draw_text_row((uint32_t)(i - first), wrapped[i]);
	fb.drawn_rows = (uint32_t)(nw - first);
}

static int fb_init(void)
{
	if (g_no_fb) {
		log_line("fb0: disabled (slotswitcher.nofb/--no-fb)");
		return -1;
	}
	char path[PATH_MAX];
	path_at("/dev/fb0", path, sizeof(path));
	fb.fd = open(path, O_RDWR | O_CLOEXEC);
	if (fb.fd < 0) {
		log_line("fb0: open %s failed: %s (screen output unavailable)",
			 path, strerror(errno));
		return -1;
	}
	struct fb_fix_screeninfo fix;
	struct fb_var_screeninfo var;
	memset(&fix, 0, sizeof(fix));
	memset(&var, 0, sizeof(var));
	if (ioctl(fb.fd, FBIOGET_FSCREENINFO, &fix) < 0 ||
	    ioctl(fb.fd, FBIOGET_VSCREENINFO, &var) < 0) {
		int e = errno;
		close(fb.fd);
		fb.fd = -1;
		log_line("fb0: FBIOGET_FSCREENINFO/VSCREENINFO failed: %s",
			 strerror(e));
		return -1;
	}
	if (var.bits_per_pixel != 32 && var.bits_per_pixel != 16 &&
	    var.bits_per_pixel != 24) {
		log_line("fb0: unsupported bpp %u", var.bits_per_pixel);
		close(fb.fd);
		fb.fd = -1;
		return -1;
	}
	size_t len = fix.smem_len;
	if (len == 0)
		len = (size_t)fix.line_length * var.yres;
	if (len == 0 || fix.line_length == 0) {
		close(fb.fd);
		fb.fd = -1;
		log_line("fb0: zero framebuffer geometry");
		return -1;
	}
	void *mem = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_SHARED, fb.fd, 0);
	if (mem == MAP_FAILED) {
		int e = errno;
		close(fb.fd);
		fb.fd = -1;
		log_line("fb0: mmap %zu bytes failed: %s", len, strerror(e));
		return -1;
	}
	fb.mem = mem;
	fb.len = len;
	fb.xres = var.xres;
	fb.yres = var.yres;
	fb.line_length = fix.line_length;
	fb.bpp = var.bits_per_pixel;
	fb.scale = fb.xres / (8 * 56);
	if (fb.scale < 1)
		fb.scale = 1;
	if (fb.scale > 4)
		fb.scale = 4;
	fb.cols = fb.xres / (8 * fb.scale);
	if (fb.cols > 126)
		fb.cols = 126;
	fb.rows = fb.yres / (8 * fb.scale + 2);
	if (fb.rows > 120)
		fb.rows = 120;
	fb.fg = (fb.bpp == 16) ? 0xffff : 0x00ffffff;
	fb.bg = 0;
	fb_active = true;
	fb_clear_screen();
	fb_redraw_visible();
	log_line("fb0: %ux%u bpp=%u line=%u smem=%zu active",
		 fb.xres, fb.yres, fb.bpp, fb.line_length, fb.len);
	return 0;
}

static void open_kmsg_early(void)
{
	if (kmsg_fd >= 0)
		return;
	int fd = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
	if (fd < 0) {
		/* The initramfs ships static /dev/kmsg; create it if missing. */
		(void)mkdir("/dev", 0755);
		if (mknod("/dev/kmsg", S_IFCHR | 0600, makedev(1, 11)) == 0 ||
		    errno == EEXIST)
			fd = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
	}
	if (fd >= 0)
		kmsg_fd = fd;
}

static void log_open_early(bool init_invocation)
{
	add_fd_unique(1);
	add_fd_unique(2);
	if (!init_invocation)
		return;
	int fd = open("/dev/console",
		      O_WRONLY | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0) {
		(void)mkdir("/dev", 0755);
		if (mknod("/dev/console", S_IFCHR | 0600, makedev(5, 1)) == 0 ||
		    errno == EEXIST)
			fd = open("/dev/console",
				  O_WRONLY | O_NOCTTY | O_NONBLOCK |
					  O_CLOEXEC);
	}
	if (fd >= 0 && add_fd_unique(fd) != 0)
		close(fd);
	open_kmsg_early();
}

static void log_open_files(void)
{
	char path[PATH_MAX];
	add_fd_unique(1);
	add_fd_unique(2);
	static const char *const paths[] = {
		"/dev/console", "/dev/tty0", "/dev/tty1", "/dev/ttyMSM0",
		"/dev/ttyS0", "/dev/ttyGS0",
	};
	for (size_t i = 0; i < ARRAY_SIZE(paths); i++) {
		path_at(paths[i], path, sizeof(path));
		int fd = open(path, O_WRONLY | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
		if (fd >= 0 && add_fd_unique(fd) != 0)
			close(fd);
	}
	path_at("/dev/kmsg", path, sizeof(path));
	int kfd = open(path, O_WRONLY | O_CLOEXEC);
	if (kfd >= 0) {
		if (kmsg_fd >= 0)
			close(kfd);
		else
			kmsg_fd = kfd;
	}
	if (pmsg_fd < 0) {
		path_at("/dev/pmsg0", path, sizeof(path));
		int pfd = open(path, O_WRONLY | O_CLOEXEC);
		if (pfd >= 0)
			pmsg_fd = pfd;
	}
}

static void log_line(const char *fmt, ...)
{
	char buf[512];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	size_t n = strlen(buf);
	while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r'))
		buf[--n] = '\0';

	for (int i = 0; i < log_nfds; i++) {
		char out[600];
		int len = snprintf(out, sizeof(out), "%s\n", buf);
		if (len > 0) {
			ssize_t wr = write(log_fds[i], out, (size_t)len);
			(void)wr;
		}
	}
	if (kmsg_fd >= 0) {
		char out[600];
		int len = snprintf(out, sizeof(out), "<6>slot-switch: %s\n", buf);
		if (len > 0) {
			ssize_t wr = write(kmsg_fd, out, (size_t)len);
			(void)wr;
		}
	}
	if (pmsg_fd >= 0) {
		char out[600];
		int len = snprintf(out, sizeof(out), "slot-switch: %s\n", buf);
		if (len > 0) {
			ssize_t wr = write(pmsg_fd, out, (size_t)len);
			(void)wr;
		}
	}
	persist_write_line(buf);

	if (screen_n < MAX_SCREEN_LINES) {
		snprintf(screen_lines[screen_n], sizeof(screen_lines[0]), "%s",
			 buf);
		screen_n++;
	} else {
		memmove(screen_lines[0], screen_lines[1],
			(sizeof(screen_lines[0]) * (MAX_SCREEN_LINES - 1)));
		snprintf(screen_lines[MAX_SCREEN_LINES - 1],
			 sizeof(screen_lines[0]), "%s", buf);
		screen_start++;
	}
	if (fb_active)
		fb_redraw_visible();
	(void)screen_start;
}

/* ------------------------------------------------------------------ */
/* Small helpers */
static void sleep_seconds(int sec)
{
	struct timespec ts = { .tv_sec = sec, .tv_nsec = 0 };
	while (nanosleep(&ts, &ts) < 0 && errno == EINTR)
		;
}

/* ------------------------------------------------------------------ */
/* Persistent logging on the external SSD "denial" ext4 partition */
static void format_boottime(char *out, size_t n)
{
	struct timespec ts = { 0, 0 };
	(void)clock_gettime(CLOCK_BOOTTIME, &ts);
	snprintf(out, n, "[%ld.%03ld]", (long)ts.tv_sec,
		 (long)(ts.tv_nsec / 1000000));
}

static bool persist_emit(const char *ts, const char *line)
{
	char out[768];
	int n = snprintf(out, sizeof(out), "%s %s\n", ts, line);
	if (n < 0)
		return false;
	if ((size_t)n >= sizeof(out)) {
		n = (int)sizeof(out) - 1;
		out[n - 1] = '\n';
	}
	off_t off = lseek(persist_fd, 0, SEEK_END);
	if (off < 0)
		return false;
	size_t done = 0;
	while (done < (size_t)n) {
		ssize_t wr = write(persist_fd, out + done, (size_t)n - done);
		if (wr < 0) {
			if (errno == EINTR)
				continue;
			return false;
		}
		if (wr == 0)
			return false;
		done += (size_t)wr;
	}
	if (fsync(persist_fd) != 0)
		return false;
	char rb[768];
	ssize_t rd = pread(persist_fd, rb, (size_t)n, off);
	if (rd != n || memcmp(rb, out, (size_t)n) != 0)
		return false;
	return true;
}

static void persist_backlog_push(const char *ts, const char *line)
{
	if (persist_backlog_n >= PERSIST_BACKLOG_MAX) {
		memmove(&persist_backlog[0], &persist_backlog[1],
			sizeof(persist_backlog[0]) *
				(PERSIST_BACKLOG_MAX - 1));
		persist_backlog_n = PERSIST_BACKLOG_MAX - 1;
		persist_backlog_dropped = true;
	}
	snprintf(persist_backlog[persist_backlog_n].ts,
		 sizeof(persist_backlog[0].ts), "%s", ts);
	snprintf(persist_backlog[persist_backlog_n].text,
		 sizeof(persist_backlog[0].text), "%s", line);
	persist_backlog_n++;
}

static void persist_flush_backlog(void)
{
	if (persist_fd < 0)
		return;
	if (persist_backlog_dropped) {
		char ts[32];
		format_boottime(ts, sizeof(ts));
		if (!persist_emit(ts, "(earlier early-log lines dropped)"))
			persist_write_failed = true;
		persist_backlog_dropped = false;
	}
	int n = persist_backlog_n;
	persist_backlog_n = 0;
	for (int i = 0; i < n; i++) {
		if (!persist_emit(persist_backlog[i].ts,
				  persist_backlog[i].text)) {
			persist_write_failed = true;
			break;
		}
	}
}

static void persist_write_line(const char *line)
{
	if (persist_write_failed)
		return;
	char ts[32];
	format_boottime(ts, sizeof(ts));
	if (persist_fd < 0) {
		persist_backlog_push(ts, line);
		return;
	}
	if (persist_backlog_n > 0 || persist_backlog_dropped) {
		persist_flush_backlog();
		if (persist_write_failed)
			return;
	}
	if (!persist_emit(ts, line))
		persist_write_failed = true;
}

/* Find a block partition whose sysfs uevent contains PARTNAME=denial.
 * Stream every /sys/class/block entry (PLK110 has 166+ block devices) and
 * deterministically pick the lexicographically smallest matching entry name
 * if more than one partition is named "denial". */
static bool persist_find_denial(char *devname, size_t devlen,
				char *uevent_path, size_t ueventlen)
{
	char dirpath[PATH_MAX];
	path_at("/sys/class/block", dirpath, sizeof(dirpath));
	DIR *dir = opendir(dirpath);
	if (!dir)
		return false;
	bool found = false;
	char best_name[256] = "";
	char best_dev[64] = "";
	char best_uevent[PATH_MAX] = "";
	struct dirent *de;
	while ((de = readdir(dir)) != NULL) {
		if (de->d_name[0] == '.')
			continue;
		char upath[PATH_MAX];
		snprintf(upath, sizeof(upath), "%s/%s/uevent", dirpath,
			 de->d_name);
		int fd = open(upath, O_RDONLY | O_CLOEXEC);
		if (fd < 0)
			continue;
		char buf[1024];
		ssize_t r = read(fd, buf, sizeof(buf) - 1);
		close(fd);
		if (r <= 0)
			continue;
		buf[r] = '\0';
		char found_dev[64] = "";
		bool match = false;
		char *line = buf;
		while (line && *line) {
			char *nl = strchr(line, '\n');
			if (nl)
				*nl = '\0';
			if (strcmp(line, "PARTNAME=denial") == 0)
				match = true;
			else if (strncmp(line, "DEVNAME=", 8) == 0)
				snprintf(found_dev, sizeof(found_dev), "%s",
					 line + 8);
			if (!nl)
				break;
			line = nl + 1;
		}
		if (!match)
			continue;
		if (found && strcmp(de->d_name, best_name) >= 0)
			continue;
		found = true;
		snprintf(best_name, sizeof(best_name), "%s", de->d_name);
		if (found_dev[0] == '\0')
			snprintf(found_dev, sizeof(found_dev), "%s", de->d_name);
		snprintf(best_dev, sizeof(best_dev), "%s", found_dev);
		snprintf(best_uevent, sizeof(best_uevent), "%s", upath);
	}
	closedir(dir);
	if (!found)
		return false;
	snprintf(devname, devlen, "%s", best_dev);
	snprintf(uevent_path, ueventlen, "%s", best_uevent);
	return true;
}

static int count_dir_entries(const char *rel)
{
	char dirpath[PATH_MAX];
	path_at(rel, dirpath, sizeof(dirpath));
	DIR *dir = opendir(dirpath);
	if (!dir)
		return -1;
	int n = 0;
	struct dirent *de;
	while ((de = readdir(dir)) != NULL) {
		if (de->d_name[0] != '.')
			n++;
	}
	closedir(dir);
	return n;
}

/* Best-effort: force every kernel USB role switch to host so the external
 * SSD enumerates before we look for PARTNAME=denial. */
static void persist_force_usb_host(void)
{
	char dirpath[PATH_MAX];
	path_at("/sys/class/usb_role", dirpath, sizeof(dirpath));
	DIR *dir = opendir(dirpath);
	if (!dir) {
		log_line("persistent log: no /sys/class/usb_role entries; host force skipped");
		return;
	}
	int roles = 0;
	struct dirent *de;
	while ((de = readdir(dir)) != NULL) {
		if (de->d_name[0] == '.')
			continue;
		roles++;
		char rel[PATH_MAX];
		snprintf(rel, sizeof(rel), "/sys/class/usb_role/%s/role",
			 de->d_name);
		char cur[64] = "";
		if (read_text_file(rel, cur, sizeof(cur)) != 0)
			continue;
		size_t cl = strlen(cur);
		while (cl > 0 && (cur[cl - 1] == '\n' || cur[cl - 1] == '\r'))
			cur[--cl] = '\0';
		if (strcmp(cur, "host") == 0) {
			log_line("persistent log: usb_role %s already host",
				 de->d_name);
			continue;
		}
		char rpath[PATH_MAX];
		snprintf(rpath, sizeof(rpath), "%s/%s/role", dirpath,
			 de->d_name);
		int fd = open(rpath, O_WRONLY | O_TRUNC | O_CLOEXEC);
		if (fd < 0) {
			log_line("persistent log: cannot open usb_role %s: %s; best-effort",
				 rpath, strerror(errno));
			continue;
		}
		ssize_t wr = write(fd, "host\n", 5);
		int saved = errno;
		close(fd);
		if (wr != 5)
			log_line("persistent log: forcing usb_role %s %s -> host failed: %s",
				 de->d_name, cur[0] ? cur : "?",
				 strerror(saved));
		else
			log_line("persistent log: forced usb_role %s %s -> host",
				 de->d_name, cur[0] ? cur : "?");
	}
	closedir(dir);
	if (roles == 0)
		log_line("persistent log: usb_role directory empty");
}

static void persist_init(void)
{
	log_line("stage: persistent log init (logwait=%d s)", g_log_wait);
	persist_force_usb_host();
	if (g_persist_log_file[0] != '\0') {
		int fd = open(g_persist_log_file,
			      O_RDWR | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
		if (fd < 0) {
			log_line("persistent log: cannot open %s: %s; console-only",
				 g_persist_log_file, strerror(errno));
			return;
		}
		persist_fd = fd;
		off_t end = lseek(fd, 0, SEEK_END);
		log_line("persistent log: appending %s (offset=%lld)",
			 g_persist_log_file, (long long)(end > 0 ? end : 0));
		return;
	}
	char devname[64] = "";
	char uevent[PATH_MAX] = "";
	bool found = persist_find_denial(devname, sizeof(devname), uevent,
					 sizeof(uevent));
	if (!found && g_root[0] == '\0' && g_log_wait > 0) {
		for (int s = g_log_wait; s > 0 && !found; s--) {
			log_line("persistent log: waiting for PARTNAME=denial (%d s)",
				 s);
			sleep_seconds(1);
			found = persist_find_denial(devname, sizeof(devname),
						    uevent, sizeof(uevent));
		}
	}
	if (!found) {
		log_line("persistent log: no PARTNAME=denial partition found; console-only (block_devices=%d usb_devices=%d usb_roles=%d)",
			 count_dir_entries("/sys/class/block"),
			 count_dir_entries("/sys/bus/usb/devices"),
			 count_dir_entries("/sys/class/usb_role"));
		return;
	}
	log_line("persistent log: found PARTNAME=denial on /dev/%s (%s)", devname,
		 uevent);
	char devpath[PATH_MAX];
	snprintf(devpath, sizeof(devpath), "%s/dev/%s", g_root, devname);
	char mountdir[PATH_MAX];
	if (g_root[0] != '\0') {
		/* Test sysroot mode: never call mount(2); use <root>/mnt/denial. */
		snprintf(mountdir, sizeof(mountdir), "%s/mnt/denial", g_root);
		struct stat st;
		if (stat(mountdir, &st) != 0 || !S_ISDIR(st.st_mode)) {
			log_line("persistent log: test mountpoint %s missing; console-only",
				 mountdir);
			return;
		}
	} else {
		snprintf(mountdir, sizeof(mountdir), "/mnt/denial");
		mkdir("/mnt", 0755);
		mkdir(mountdir, 0755);
		if (access(devpath, F_OK) != 0) {
			log_line("persistent log: block device %s missing; console-only",
				 devpath);
			return;
		}
		if (mount(devpath, mountdir, "ext4", 0, "") != 0) {
			log_line("persistent log: mount %s on %s failed: %s; console-only",
				 devpath, mountdir, strerror(errno));
			return;
		}
		persist_mounted = true;
		snprintf(persist_mount_dir, sizeof(persist_mount_dir), "%s",
			 mountdir);
	}
	char sub[PATH_MAX];
	snprintf(sub, sizeof(sub), "%s/var", mountdir);
	mkdir(sub, 0755);
	snprintf(sub, sizeof(sub), "%s/var/log", mountdir);
	mkdir(sub, 0755);
	char logpath[PATH_MAX];
	snprintf(logpath, sizeof(logpath), "%s/var/log/slot-switcher.log",
		 mountdir);
	int fd = open(logpath, O_RDWR | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
	if (fd < 0) {
		log_line("persistent log: cannot open %s: %s; console-only", logpath,
			 strerror(errno));
		if (persist_mounted) {
			umount(persist_mount_dir);
			persist_mounted = false;
		}
		return;
	}
	persist_fd = fd;
	off_t end = lseek(fd, 0, SEEK_END);
	log_line("persistent log: appending %s (offset=%lld)", logpath,
		 (long long)(end > 0 ? end : 0));
}

static void persist_shutdown(void)
{
	if (persist_fd >= 0) {
		fsync(persist_fd);
		close(persist_fd);
		persist_fd = -1;
	}
	if (persist_write_failed)
		log_line("WARNING: persistent log write/readback failed; later lines are console-only");
	persist_write_failed = false;
	if (persist_mounted) {
		sync();
		if (umount(persist_mount_dir) != 0)
			log_line("WARNING: umount %s failed: %s", persist_mount_dir,
				 strerror(errno));
		else
			log_line("persistent log unmounted cleanly");
		persist_mounted = false;
	}
}

static uint32_t get_le32(const void *p)
{
	const uint8_t *b = p;
	return (uint32_t)b[0] | ((uint32_t)b[1] << 8) |
	       ((uint32_t)b[2] << 16) | ((uint32_t)b[3] << 24);
}

static uint64_t get_le64(const void *p)
{
	const uint8_t *b = p;
	return (uint64_t)get_le32(b) | ((uint64_t)get_le32(b + 4) << 32);
}

static void put_le32(void *p, uint32_t v)
{
	uint8_t *b = p;
	b[0] = v & 0xff;
	b[1] = (v >> 8) & 0xff;
	b[2] = (v >> 16) & 0xff;
	b[3] = (v >> 24) & 0xff;
}

static uint32_t crc32_le(uint32_t crc, const void *buf, size_t len)
{
	static uint32_t table[256];
	static bool table_ready;
	if (!table_ready) {
		for (uint32_t i = 0; i < 256; i++) {
			uint32_t c = i;
			for (int k = 0; k < 8; k++)
				c = (c & 1) ? (0xedb88320u ^ (c >> 1))
					    : (c >> 1);
			table[i] = c;
		}
		table_ready = true;
	}
	crc = ~crc;
	const uint8_t *p = buf;
	while (len--)
		crc = table[(crc ^ *p++) & 0xff] ^ (crc >> 8);
	return ~crc;
}

static int pread_all(int fd, void *buf, size_t len, uint64_t off)
{
	uint8_t *p = buf;
	while (len > 0) {
		ssize_t r = pread(fd, p, len, (off_t)off);
		if (r < 0) {
			if (errno == EINTR)
				continue;
			return -1;
		}
		if (r == 0)
			return -1;
		p += (size_t)r;
		off += (uint64_t)r;
		len -= (size_t)r;
	}
	return 0;
}

static int pwrite_all(int fd, const void *buf, size_t len, uint64_t off)
{
	const uint8_t *p = buf;
	while (len > 0) {
		ssize_t r = pwrite(fd, p, len, (off_t)off);
		if (r < 0) {
			if (errno == EINTR)
				continue;
			return -1;
		}
		if (r == 0)
			return -1;
		p += (size_t)r;
		off += (uint64_t)r;
		len -= (size_t)r;
	}
	return 0;
}

static int read_text_file(const char *rel, char *buf, size_t n)
{
	char path[PATH_MAX];
	path_at(rel, path, sizeof(path));
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	ssize_t r = read(fd, buf, n - 1);
	close(fd);
	if (r < 0)
		return -1;
	buf[r] = '\0';
	return 0;
}

/* ------------------------------------------------------------------ */
/* GPT structures */
struct part {
	int disk;
	int entry_idx;
	char name[GPT_ENTRY_NAME_LEN / 2 + 1];
	uint8_t type[16];
	uint64_t attr;
	uint64_t first_lba;
	uint64_t last_lba;
};

struct disk {
	char dev[16];
	char path[PATH_MAX];
	int fd;
	uint32_t sector;
	uint64_t total_sectors;
	uint32_t entry_count;
	uint32_t entry_size;
	uint64_t entry_bytes;
	uint64_t main_ent_lba;
	uint64_t bak_ent_lba;
	uint64_t alt_lba;
	uint32_t main_hdr_size;
	uint32_t bak_hdr_size;
	uint8_t *main_hdr;
	uint8_t *bak_hdr;
	uint8_t *main_ent;
	uint8_t *bak_ent;
	uint8_t *orig_main_hdr;
	uint8_t *orig_bak_hdr;
	uint8_t *orig_main_ent;
	uint8_t *orig_bak_ent;
	uint32_t old_main_ent_crc;
	uint32_t old_bak_ent_crc;
	uint32_t old_main_hdr_crc;
	uint32_t old_bak_hdr_crc;
	bool modified;
	int pairs_changed;
};

static struct disk disks[MAX_DISKS];
static int ndisks;
static struct part parts[MAX_PARTS];
static int nparts;

static inline uint8_t slot_byte_of(uint64_t attr)
{
	return (uint8_t)((attr >> 48) & 0xff);
}

static inline void set_slot_byte(uint64_t *attr, uint8_t v)
{
	*attr = (*attr & ~(0xffULL << 48)) | ((uint64_t)v << 48);
}

static int parse_gpt_header(const uint8_t *hdr, uint32_t sector, char *err,
			    size_t errlen, uint32_t *header_size_out)
{
	if (memcmp(hdr, GPT_SIG, 8) != 0) {
		snprintf(err, errlen, "missing EFI PART signature");
		return -1;
	}
	uint32_t hsize = get_le32(hdr + 12);
	if (hsize < 92 || hsize > sector) {
		snprintf(err, errlen, "bad header_size %u", hsize);
		return -1;
	}
	uint32_t stored = get_le32(hdr + GPT_HEADER_CRC_OFF);
	uint8_t tmp[4096];
	if (hsize > sizeof(tmp)) {
		snprintf(err, errlen, "header_size too large");
		return -1;
	}
	memcpy(tmp, hdr, hsize);
	memset(tmp + GPT_HEADER_CRC_OFF, 0, 4);
	uint32_t calc = crc32_le(0, tmp, hsize);
	if (calc != stored) {
		snprintf(err, errlen, "header CRC mismatch (stored 0x%08x calc 0x%08x)",
			 stored, calc);
		return -1;
	}
	*header_size_out = hsize;
	return 0;
}

static int parse_gpt_entries(struct disk *d, const uint8_t *ent, bool backup,
			     uint32_t expect_crc, char *err, size_t errlen)
{
	(void)backup;
	uint32_t crc = crc32_le(0, ent, d->entry_bytes);
	if (crc != expect_crc) {
		snprintf(err, errlen, "entries CRC mismatch (stored 0x%08x calc 0x%08x)",
			 expect_crc, crc);
		return -1;
	}
	return 0;
}

static int load_disk_from_fd(struct disk *d, char *err, size_t errlen)
{
	uint8_t probe[8192];
	memset(probe, 0, sizeof(probe));
	bool have_probe = pread_all(d->fd, probe, sizeof(probe), 0) == 0;
	bool mbr_sig = have_probe && probe[510] == 0x55 && probe[511] == 0xaa;
	uint32_t sector = 0;
	if (ioctl(d->fd, BLKSSZGET, &sector) != 0 || sector == 0) {
		/* Regular file (test fixtures): probe 512/4096. */
		if (have_probe) {
			if (memcmp(probe + 512, GPT_SIG, 8) == 0)
				sector = 512;
			else if (memcmp(probe + 4096, GPT_SIG, 8) == 0)
				sector = 4096;
		}
	}
	if (sector == 0) {
		if (mbr_sig) {
			snprintf(err, errlen,
				 "protective MBR present but GPT magic missing/corrupt");
			return -1;
		}
		/* Not a GPT disk; skip silently. */
		return 1;
	}
	if (sector != 512 && sector != 4096) {
		snprintf(err, errlen, "unsupported sector size %u", sector);
		return -1;
	}
	d->sector = sector;

	uint64_t size64 = 0;
	if (ioctl(d->fd, BLKGETSIZE64, &size64) != 0 || size64 == 0) {
		struct stat st;
		if (fstat(d->fd, &st) == 0 && st.st_size > 0)
			size64 = (uint64_t)st.st_size;
		else {
			off_t end = lseek(d->fd, 0, SEEK_END);
			if (end > 0)
				size64 = (uint64_t)end;
		}
	}
	if (size64 < (uint64_t)sector * 6) {
		snprintf(err, errlen, "disk too small");
		return -1;
	}
	d->total_sectors = size64 / sector;

	d->main_hdr = calloc(1, sector);
	d->bak_hdr = calloc(1, sector);
	if (!d->main_hdr || !d->bak_hdr) {
		snprintf(err, errlen, "out of memory");
		return -1;
	}
	if (pread_all(d->fd, d->main_hdr, sector, sector) != 0) {
		snprintf(err, errlen, "cannot read primary GPT header");
		return -1;
	}
	if (memcmp(d->main_hdr, GPT_SIG, 8) != 0) {
		if (mbr_sig) {
			snprintf(err, errlen,
				 "protective MBR present but primary GPT magic missing/corrupt");
			return -1;
		}
		return 1;
	}
	if (parse_gpt_header(d->main_hdr, sector, err, errlen,
			     &d->main_hdr_size) != 0)
		return -1;
	uint64_t my_lba = get_le64(d->main_hdr + 24);
	uint64_t alt_lba = get_le64(d->main_hdr + 32);
	if (my_lba != 1) {
		snprintf(err, errlen, "primary header my_lba=%" PRIu64, my_lba);
		return -1;
	}
	if (alt_lba == 0 || alt_lba >= d->total_sectors ||
	    alt_lba != d->total_sectors - 1) {
		snprintf(err, errlen,
			 "alternate_lba=%" PRIu64 " is not last sector %" PRIu64,
			 alt_lba, d->total_sectors - 1);
		return -1;
	}
	d->alt_lba = alt_lba;
	if (pread_all(d->fd, d->bak_hdr, sector, alt_lba * sector) != 0) {
		snprintf(err, errlen, "cannot read backup GPT header");
		return -1;
	}
	if (parse_gpt_header(d->bak_hdr, sector, err, errlen,
			     &d->bak_hdr_size) != 0)
		return -1;
	uint64_t bak_my = get_le64(d->bak_hdr + 24);
	uint64_t bak_alt = get_le64(d->bak_hdr + 32);
	if (bak_my != alt_lba || bak_alt != 1) {
		snprintf(err, errlen,
			 "backup header links wrong (my=%" PRIu64 " alt=%" PRIu64 ")",
			 bak_my, bak_alt);
		return -1;
	}
	if (memcmp(d->main_hdr + 56, d->bak_hdr + 56, 16) != 0) {
		snprintf(err, errlen, "disk GUID differs between GPT copies");
		return -1;
	}
	uint32_t count = get_le32(d->main_hdr + GPT_ENTRY_COUNT_OFF);
	uint32_t esize = get_le32(d->main_hdr + GPT_ENTRY_SIZE_OFF);
	uint32_t bcount = get_le32(d->bak_hdr + GPT_ENTRY_COUNT_OFF);
	uint32_t besize = get_le32(d->bak_hdr + GPT_ENTRY_SIZE_OFF);
	if (count != bcount || esize != besize || count == 0 ||
	    esize < GPT_ENTRY_NAME_OFF + GPT_ENTRY_NAME_LEN ||
	    esize > 4096 || count > 4096) {
		snprintf(err, errlen, "unsupported GPT entry geometry");
		return -1;
	}
	d->entry_count = count;
	d->entry_size = esize;
	d->entry_bytes = (uint64_t)count * esize;
	if (d->entry_bytes > 16u * 1024 * 1024) {
		snprintf(err, errlen, "GPT entry array too large");
		return -1;
	}
	uint64_t entries_sectors =
		(d->entry_bytes + sector - 1) / sector;
	d->main_ent_lba = get_le64(d->main_hdr + GPT_ENTRY_LBA_OFF);
	d->bak_ent_lba = get_le64(d->bak_hdr + GPT_ENTRY_LBA_OFF);
	/* Real PLK110 LUNs with 32 entries have a 1-sector backup entry array
	 * at alt_lba - 4, leaving 3 zero padding sectors before the backup
	 * header (sda/sdb/sdc/sdd/sdf); sde (128 entries) uses all 4 sectors.
	 * Accept any non-overlapping backup entry array before alt_lba. */
	if (d->main_ent_lba < 2 ||
	    d->main_ent_lba + entries_sectors > alt_lba ||
	    d->bak_ent_lba < 2 ||
	    d->bak_ent_lba + entries_sectors > alt_lba ||
	    d->main_ent_lba + entries_sectors > d->bak_ent_lba) {
		snprintf(err, errlen, "GPT entry array outside usable area");
		return -1;
	}
	d->main_ent = calloc(1, d->entry_bytes);
	d->bak_ent = calloc(1, d->entry_bytes);
	if (!d->main_ent || !d->bak_ent) {
		snprintf(err, errlen, "out of memory");
		return -1;
	}
	if (pread_all(d->fd, d->main_ent, d->entry_bytes,
		      d->main_ent_lba * sector) != 0 ||
	    pread_all(d->fd, d->bak_ent, d->entry_bytes,
		      d->bak_ent_lba * sector) != 0) {
		snprintf(err, errlen, "cannot read GPT partition entries");
		return -1;
	}
	d->old_main_ent_crc = get_le32(d->main_hdr + GPT_ENTRY_CRC_OFF);
	d->old_bak_ent_crc = get_le32(d->bak_hdr + GPT_ENTRY_CRC_OFF);
	d->old_main_hdr_crc = get_le32(d->main_hdr + GPT_HEADER_CRC_OFF);
	d->old_bak_hdr_crc = get_le32(d->bak_hdr + GPT_HEADER_CRC_OFF);
	if (parse_gpt_entries(d, d->main_ent, false, d->old_main_ent_crc, err,
			      errlen) != 0)
		return -1;
	if (parse_gpt_entries(d, d->bak_ent, true, d->old_bak_ent_crc, err,
			      errlen) != 0)
		return -1;
	if (memcmp(d->main_ent, d->bak_ent, d->entry_bytes) != 0) {
		snprintf(err, errlen,
			 "primary and backup GPT entry arrays differ; refusing");
		return -1;
	}

	/* Keep pristine copies for rollback-on-error in RAM. */
	d->orig_main_hdr = malloc(sector);
	d->orig_bak_hdr = malloc(sector);
	d->orig_main_ent = malloc(d->entry_bytes);
	d->orig_bak_ent = malloc(d->entry_bytes);
	if (!d->orig_main_hdr || !d->orig_bak_hdr || !d->orig_main_ent ||
	    !d->orig_bak_ent) {
		snprintf(err, errlen, "out of memory");
		return -1;
	}
	memcpy(d->orig_main_hdr, d->main_hdr, sector);
	memcpy(d->orig_bak_hdr, d->bak_hdr, sector);
	memcpy(d->orig_main_ent, d->main_ent, d->entry_bytes);
	memcpy(d->orig_bak_ent, d->bak_ent, d->entry_bytes);

	/* Extract named partitions into the global table. */
	for (uint32_t i = 0; i < count; i++) {
		const uint8_t *e = d->main_ent + (size_t)i * esize;
		bool empty = true;
		for (int k = 0; k < 16; k++)
			if (e[k] != 0) {
				empty = false;
				break;
			}
		if (empty)
			continue;
		if (nparts >= MAX_PARTS) {
			snprintf(err, errlen, "too many partitions");
			return -1;
		}
		struct part *p = &parts[nparts];
		memset(p, 0, sizeof(*p));
		p->disk = ndisks;
		p->entry_idx = (int)i;
		memcpy(p->type, e, 16);
		p->attr = get_le64(e + GPT_ENTRY_ATTR_OFF);
		p->first_lba = get_le64(e + 32);
		p->last_lba = get_le64(e + 40);
		int o = 0;
		for (int k = 0; k < GPT_ENTRY_NAME_LEN / 2; k++) {
			uint8_t lo = e[GPT_ENTRY_NAME_OFF + 2 * k];
			uint8_t hi = e[GPT_ENTRY_NAME_OFF + 2 * k + 1];
			if (lo == 0 && hi == 0)
				break;
			if (hi != 0 || lo < 0x20 || lo > 0x7e) {
				/* Keep non-ASCII out of the lookup table. */
				p->name[o++] = '?';
			} else {
				p->name[o++] = (char)lo;
			}
			if (o >= (int)sizeof(p->name) - 1)
				break;
		}
		p->name[o] = '\0';
		/* Partition names are not globally unique on UFS (for example
		 * last_parti exists on several LUNs); slot pairs must be unique
		 * and find_part() reports ambiguity. */
		nparts++;
	}
	return 0;
}

static int load_disk(const char *dev, char *err, size_t errlen)
{
	if (ndisks >= MAX_DISKS) {
		snprintf(err, errlen, "too many disks");
		return -1;
	}
	struct disk *d = &disks[ndisks];
	memset(d, 0, sizeof(*d));
	d->fd = -1;
	snprintf(d->dev, sizeof(d->dev), "%s", dev);
	char path[PATH_MAX];
	path_at("/dev/", path, sizeof(path));
	size_t len = strlen(path);
	snprintf(path + len, sizeof(path) - len, "%s", dev);
	snprintf(d->path, sizeof(d->path), "%s", path);
	/* Read-only during scan/validation/backup; reopen O_RDWR only for
	 * the disks actually being committed. */
	d->fd = open(d->path, O_RDONLY | O_CLOEXEC);
	if (d->fd < 0) {
		snprintf(err, errlen, "%s: open %s: %s", dev, d->path,
			 strerror(errno));
		return -1;
	}
	int rc = load_disk_from_fd(d, err, errlen);
	if (rc != 0) {
		close(d->fd);
		d->fd = -1;
		return rc;
	}
	ndisks++;
	return 0;
}

static int scan_disks(void)
{
	char dirpath[PATH_MAX];
	path_at("/dev", dirpath, sizeof(dirpath));
	DIR *dir = opendir(dirpath);
	if (!dir) {
		log_line("ERROR: cannot open %s: %s", dirpath, strerror(errno));
		return -1;
	}
	char names[MAX_DISKS][16];
	int n = 0;
	struct dirent *de;
	while ((de = readdir(dir)) != NULL) {
		const char *nm = de->d_name;
		if (strlen(nm) != 3 || nm[0] != 's' || nm[1] != 'd' ||
		    nm[2] < 'a' || nm[2] > 'z')
			continue;
		if (n < MAX_DISKS)
			snprintf(names[n++], sizeof(names[0]), "%s", nm);
	}
	closedir(dir);
	/* Simple insertion sort for deterministic order. */
	for (int i = 1; i < n; i++) {
		char tmp[16];
		snprintf(tmp, sizeof(tmp), "%s", names[i]);
		int j = i - 1;
		while (j >= 0 && strcmp(names[j], tmp) > 0) {
			snprintf(names[j + 1], sizeof(names[0]), "%s",
				 names[j]);
			j--;
		}
		snprintf(names[j + 1], sizeof(names[0]), "%s", tmp);
	}
	for (int i = 0; i < n; i++) {
		char err[256];
		int rc = load_disk(names[i], err, sizeof(err));
		if (rc == 1) {
			log_line("%s: no GPT (skipped)", names[i]);
			continue;
		}
		if (rc < 0) {
			log_line("ERROR: %s: %s", names[i], err);
			return -1;
		}
	}
	if (ndisks == 0) {
		log_line("ERROR: no GPT disks found under %s", dirpath);
		return -1;
	}
	return 0;
}

/* Returns the unique index, -1 if absent, or -2 if the name exists on more
 * than one disk (ambiguous). */
static int find_part(const char *name)
{
	int found = -1;
	for (int i = 0; i < nparts; i++) {
		if (strcmp(parts[i].name, name) != 0)
			continue;
		if (found >= 0)
			return -2;
		found = i;
	}
	return found;
}

static int gpt_active_slot(char *slot)
{
	int ia = find_part("boot_a");
	int ib = find_part("boot_b");
	if (ia == -2 || ib == -2) {
		log_line("ERROR: boot_a/boot_b is ambiguous across GPT disks");
		return -1;
	}
	if (ia < 0 || ib < 0) {
		log_line("ERROR: boot_a/boot_b not found in GPT");
		return -1;
	}
	if (parts[ia].disk != parts[ib].disk) {
		log_line("ERROR: boot_a and boot_b are on different disks");
		return -1;
	}
	bool aa = (slot_byte_of(parts[ia].attr) & AB_ATTR_ACTIVE) != 0;
	bool ab = (slot_byte_of(parts[ib].attr) & AB_ATTR_ACTIVE) != 0;
	if (aa == ab) {
		log_line("ERROR: boot_a/boot_b active bits inconsistent (a=%d b=%d)",
			 aa, ab);
		return -1;
	}
	*slot = aa ? 'a' : 'b';
	return 0;
}

/* ------------------------------------------------------------------ */
/* Slot detection from /proc/bootconfig and /proc/cmdline */
static int parse_slot_text(const char *text, char *slot)
{
	static const char key[] = "androidboot.slot_suffix";
	const char *p = text;
	while ((p = strstr(p, key)) != NULL) {
		if (p != text) {
			char prev = p[-1];
			if (prev != ' ' && prev != '\t' && prev != '\n' &&
			    prev != '\r' && prev != '"' && prev != '=') {
				p += strlen(key);
				continue;
			}
		}
		const char *q = p + strlen(key);
		while (*q == ' ' || *q == '\t')
			q++;
		if (*q != '=') {
			p += strlen(key);
			continue;
		}
		q++;
		while (*q == ' ' || *q == '\t')
			q++;
		if (*q == '"')
			q++;
		if (*q == '_')
			q++;
		char c = *q;
		if (c != 'a' && c != 'b') {
			p = q;
			continue;
		}
		char after = q[1];
		if (after != '\0' && after != '"' && after != ' ' &&
		    after != '\t' && after != '\n' && after != '\r') {
			p = q;
			continue;
		}
		*slot = c;
		return 1;
	}
	return 0;
}

static int detect_booted_slot(char *slot, char *source, size_t sourcelen)
{
	char buf[65536];
	char slot_bc = 0, slot_cmd = 0;
	if (read_text_file("/proc/bootconfig", buf, sizeof(buf)) == 0)
		(void)parse_slot_text(buf, &slot_bc);
	if (read_text_file("/proc/cmdline", buf, sizeof(buf)) == 0)
		(void)parse_slot_text(buf, &slot_cmd);
	if (slot_bc && slot_cmd && slot_bc != slot_cmd) {
		log_line("ERROR: bootconfig slot %c != cmdline slot %c",
			 slot_bc, slot_cmd);
		return -1;
	}
	char s = slot_bc ? slot_bc : slot_cmd;
	if (s) {
		snprintf(source, sourcelen, "%s",
			 slot_bc ? (slot_cmd ? "/proc/bootconfig+cmdline"
					     : "/proc/bootconfig")
				 : "/proc/cmdline");
		*slot = s;
		return 0;
	}
	return 1; /* not found; caller can fall back to GPT */
}

static int cmdline_value(const char *key, char *out, size_t outlen)
{
	char buf[8192];
	if (read_text_file("/proc/cmdline", buf, sizeof(buf)) != 0)
		return -1;
	size_t klen = strlen(key);
	char *p = buf;
	while (*p) {
		while (*p == ' ' || *p == '\t' || *p == '\n')
			p++;
		char *end = p;
		while (*end && *end != ' ' && *end != '\t' && *end != '\n')
			end++;
		if ((size_t)(end - p) > klen && strncmp(p, key, klen) == 0 &&
		    p[klen] == '=') {
			size_t vlen = (size_t)(end - p) - klen - 1;
			if (vlen >= outlen)
				vlen = outlen - 1;
			memcpy(out, p + klen + 1, vlen);
			out[vlen] = '\0';
			return 0;
		}
		if (!*end)
			break;
		p = end + 1;
	}
	return -1;
}

/* ------------------------------------------------------------------ */
/* Slot switching plan */
struct pair_change {
	char base[32];
	char active;
	char target;
	uint64_t old_slot_byte_active;
	uint64_t old_slot_byte_inactive;
	uint64_t new_slot_byte_target;
	uint64_t new_slot_byte_other;
	int disk;
};

static struct pair_change pair_changes[MAX_PAIRS];
static int npair_changes;

static bool is_ufs_excluded(const char *base)
{
	for (size_t i = 0; i < ARRAY_SIZE(ufs_boot_lun_ptns); i++)
		if (strcmp(base, ufs_boot_lun_ptns[i]) == 0)
			return true;
	return false;
}

static void entry_apply(uint8_t *entry, const uint8_t guid[16],
			uint8_t new_slot_byte)
{
	memcpy(entry, guid, 16);
	entry[AB_FLAG_OFFSET] = new_slot_byte;
}

static int validate_target_partition(char target, const char *kind,
				     bool kernel_boot, uint64_t expected_size)
{
	char name[32];
	snprintf(name, sizeof(name), "%s_%c", kind, target);
	int pi = find_part(name);
	if (pi == -2) {
		log_line("ERROR: %s is ambiguous across GPT disks", name);
		return -1;
	}
	if (pi < 0) {
		log_line("ERROR: %s not found in GPT", name);
		return -1;
	}
	struct part *p = &parts[pi];
	struct disk *d = &disks[p->disk];
	if (p->first_lba > p->last_lba || p->last_lba >= d->total_sectors) {
		log_line("ERROR: %s has invalid LBA range", name);
		return -1;
	}
	uint64_t bytes = (p->last_lba - p->first_lba + 1) * d->sector;
	if (bytes != expected_size) {
		log_line("ERROR: %s size %" PRIu64 " != expected %" PRIu64
			 "; refusing", name, bytes, expected_size);
		return -1;
	}
	uint8_t hdr[1584];
	if (pread_all(d->fd, hdr, sizeof(hdr),
		      p->first_lba * d->sector) != 0) {
		log_line("ERROR: cannot read %s header", name);
		return -1;
	}
	if (memcmp(hdr, "ANDROID!", 8) != 0) {
		log_line("ERROR: %s has no ANDROID! magic; refusing", name);
		return -1;
	}
	uint32_t ksize = get_le32(hdr + 8);
	uint32_t rsize = get_le32(hdr + 12);
	uint32_t hsize = get_le32(hdr + 20);
	uint32_t hver = get_le32(hdr + 40);
	if (hsize != 1584 || hver != 4) {
		log_line("ERROR: %s unsupported boot header v%u hsize=%u; refusing",
			 name, hver, hsize);
		return -1;
	}
	if (kernel_boot) {
		if (ksize == 0) {
			log_line("ERROR: %s kernel_size=0; refusing", name);
			return -1;
		}
		if ((uint64_t)4096 + ksize > bytes ||
		    (uint64_t)4096 + ksize + rsize > bytes) {
			log_line("ERROR: %s kernel/ramdisk sizes exceed partition; refusing",
				 name);
			return -1;
		}
	} else {
		if (ksize != 0 || rsize == 0 || (uint64_t)4096 + rsize > bytes) {
			log_line("ERROR: %s invalid init_boot header (kernel=%u ramdisk=%u); refusing",
				 name, ksize, rsize);
			return -1;
		}
	}
	uint8_t sb = slot_byte_of(p->attr);
	if (kernel_boot && (sb & AB_ATTR_UNBOOTABLE) && !g_force) {
		log_line("ERROR: %s is marked unbootable; refusing (force to override)",
			 name);
		return -1;
	}
	log_line("target %s: size=%" PRIu64 " ANDROID! v4 kernel=%u ramdisk=%u slotbyte=0x%02x",
		 name, bytes, ksize, rsize, sb);
	return 0;
}

static int build_switch_plan(char current_slot, char target_slot)
{
	npair_changes = 0;
	bool boot_changed = false;
	for (size_t i = 0; i < ARRAY_SIZE(ab_ptn_list); i++) {
		const char *base = ab_ptn_list[i];
		if (is_ufs_excluded(base))
			continue;
		char na[64], nb[64];
		snprintf(na, sizeof(na), "%s_a", base);
		snprintf(nb, sizeof(nb), "%s_b", base);
		int ia = find_part(na);
		int ib = find_part(nb);
		if (ia == -2 || ib == -2) {
			log_line("ERROR: %s/%s name is ambiguous across disks; refusing",
				 na, nb);
			return -1;
		}
		if (ia < 0 && ib < 0)
			continue;
		if (ia < 0 || ib < 0) {
			log_line("note: %s pair incomplete; skipped", base);
			continue;
		}
		if (parts[ia].disk != parts[ib].disk) {
			log_line("ERROR: %s pair spans disks; refusing", base);
			return -1;
		}
		struct part *pa = &parts[ia];
		struct part *pb = &parts[ib];
		uint8_t sa = slot_byte_of(pa->attr);
		uint8_t sb = slot_byte_of(pb->attr);
		bool act_a = (sa & AB_ATTR_ACTIVE) != 0;
		bool act_b = (sb & AB_ATTR_ACTIVE) != 0;
		if (act_a == act_b) {
			log_line("ERROR: %s pair both/neither active (a=0x%02x b=0x%02x); refusing",
				 base, sa, sb);
			return -1;
		}
		char active = act_a ? 'a' : 'b';
		if (active != current_slot) {
			log_line("ERROR: %s active member %c != running slot %c; refusing",
				 base, active, current_slot);
			return -1;
		}
		if (target_slot == active) {
			log_line("ERROR: target slot equals active slot (%c)",
				 current_slot);
			return -1;
		}
		if (npair_changes >= MAX_PAIRS) {
			log_line("ERROR: too many slot pairs");
			return -1;
		}
		struct part *p_act = act_a ? pa : pb;
		struct part *p_inact = act_a ? pb : pa;
		struct part *p_target = (target_slot == 'a') ? pa : pb;
		struct part *p_other = (target_slot == 'a') ? pb : pa;
		if (p_target != p_inact || p_other != p_act) {
			log_line("ERROR: internal pair orientation error for %s",
				 base);
			return -1;
		}
		uint8_t active_guid[16], inactive_guid[16];
		memcpy(active_guid, p_act->type, 16);
		memcpy(inactive_guid, p_inact->type, 16);

		struct disk *d = &disks[pa->disk];
		uint8_t *me_t = d->main_ent +
				(size_t)p_target->entry_idx * d->entry_size;
		uint8_t *me_o = d->main_ent +
				(size_t)p_other->entry_idx * d->entry_size;
		uint8_t *be_t = d->bak_ent +
				(size_t)p_target->entry_idx * d->entry_size;
		uint8_t *be_o = d->bak_ent +
				(size_t)p_other->entry_idx * d->entry_size;
		/* Backup arrays were verified identical; make sure names match. */
		if (memcmp(me_t, be_t, d->entry_size) != 0 ||
		    memcmp(me_o, be_o, d->entry_size) != 0) {
			log_line("ERROR: backup entries diverged for %s", base);
			return -1;
		}
		uint8_t old_other_byte = slot_byte_of(p_other->attr);
		uint8_t new_target_byte = AB_SLOT_ACTIVE_VAL;
		uint8_t new_other_byte =
			(uint8_t)(old_other_byte & ~AB_ATTR_ACTIVE);
		entry_apply(me_t, active_guid, new_target_byte);
		entry_apply(be_t, active_guid, new_target_byte);
		entry_apply(me_o, inactive_guid, new_other_byte);
		entry_apply(be_o, inactive_guid, new_other_byte);

		struct pair_change *pc = &pair_changes[npair_changes++];
		memset(pc, 0, sizeof(*pc));
		snprintf(pc->base, sizeof(pc->base), "%s", base);
		pc->active = active;
		pc->target = target_slot;
		pc->old_slot_byte_active = slot_byte_of(p_act->attr);
		pc->old_slot_byte_inactive = slot_byte_of(p_inact->attr);
		pc->new_slot_byte_target = new_target_byte;
		pc->new_slot_byte_other = new_other_byte;
		pc->disk = pa->disk;
		/* Keep cached metadata in sync for later checks. */
		memcpy(p_target->type, active_guid, 16);
		set_slot_byte(&p_target->attr, new_target_byte);
		memcpy(p_other->type, inactive_guid, 16);
		set_slot_byte(&p_other->attr, new_other_byte);
		if (strcmp(base, "boot") == 0)
			boot_changed = true;
		d->modified = true;
		d->pairs_changed++;
	}
	if (!boot_changed) {
		log_line("ERROR: boot slot pair was not found/updated");
		return -1;
	}
	return 0;
}

static void regen_disk_crcs(struct disk *d)
{
	uint32_t ecrc = crc32_le(0, d->main_ent, d->entry_bytes);
	uint32_t becrc = crc32_le(0, d->bak_ent, d->entry_bytes);
	put_le32(d->main_hdr + GPT_ENTRY_CRC_OFF, ecrc);
	put_le32(d->bak_hdr + GPT_ENTRY_CRC_OFF, becrc);
	memset(d->main_hdr + GPT_HEADER_CRC_OFF, 0, 4);
	memset(d->bak_hdr + GPT_HEADER_CRC_OFF, 0, 4);
	uint32_t hcrc = crc32_le(0, d->main_hdr, d->main_hdr_size);
	uint32_t bhcrc = crc32_le(0, d->bak_hdr, d->bak_hdr_size);
	put_le32(d->main_hdr + GPT_HEADER_CRC_OFF, hcrc);
	put_le32(d->bak_hdr + GPT_HEADER_CRC_OFF, bhcrc);
}

/* ------------------------------------------------------------------ */
/* Disk writes, read-back verification and rollback */
static int disk_write_new(struct disk *d)
{
	if (pwrite_all(d->fd, d->bak_ent, d->entry_bytes,
		       d->bak_ent_lba * d->sector) != 0 ||
	    pwrite_all(d->fd, d->bak_hdr, d->sector,
		       d->alt_lba * d->sector) != 0) {
		log_line("ERROR: %s: writing backup GPT failed: %s", d->dev,
			 strerror(errno));
		return -1;
	}
	if (fsync(d->fd) != 0) {
		log_line("ERROR: %s: fsync backup GPT failed: %s", d->dev,
			 strerror(errno));
		return -1;
	}
	if (pwrite_all(d->fd, d->main_ent, d->entry_bytes,
		       d->main_ent_lba * d->sector) != 0 ||
	    pwrite_all(d->fd, d->main_hdr, d->sector, d->sector) != 0) {
		log_line("ERROR: %s: writing primary GPT failed: %s", d->dev,
			 strerror(errno));
		return -1;
	}
	if (fsync(d->fd) != 0) {
		log_line("ERROR: %s: fsync primary GPT failed: %s", d->dev,
			 strerror(errno));
		return -1;
	}
	return 0;
}

static int disk_verify_new(struct disk *d, bool simulate_fail)
{
	uint8_t *tmp = malloc(d->sector);
	uint8_t *te = malloc(d->entry_bytes);
	if (!tmp || !te) {
		free(tmp);
		free(te);
		return -1;
	}
	int rc = 0;
	if (pread_all(d->fd, tmp, d->sector, d->sector) != 0 ||
	    memcmp(tmp, d->main_hdr, d->sector) != 0) {
		log_line("ERROR: %s: primary GPT header read-back mismatch",
			 d->dev);
		rc = -1;
	}
	if (rc == 0 &&
	    (pread_all(d->fd, tmp, d->sector, d->alt_lba * d->sector) != 0 ||
	     memcmp(tmp, d->bak_hdr, d->sector) != 0)) {
		log_line("ERROR: %s: backup GPT header read-back mismatch",
			 d->dev);
		rc = -1;
	}
	if (rc == 0 &&
	    (pread_all(d->fd, te, d->entry_bytes,
		       d->main_ent_lba * d->sector) != 0 ||
	     memcmp(te, d->main_ent, d->entry_bytes) != 0)) {
		log_line("ERROR: %s: primary GPT entries read-back mismatch",
			 d->dev);
		rc = -1;
	}
	if (rc == 0 &&
	    (pread_all(d->fd, te, d->entry_bytes,
		       d->bak_ent_lba * d->sector) != 0 ||
	     memcmp(te, d->bak_ent, d->entry_bytes) != 0)) {
		log_line("ERROR: %s: backup GPT entries read-back mismatch",
			 d->dev);
		rc = -1;
	}
	if (rc == 0 && simulate_fail) {
		log_line("TEST: simulating read-back failure on %s", d->dev);
		rc = -1;
	}
	free(tmp);
	free(te);
	return rc;
}

static int disk_restore_orig(struct disk *d)
{
	if (pwrite_all(d->fd, d->orig_bak_ent, d->entry_bytes,
		       d->bak_ent_lba * d->sector) != 0 ||
	    pwrite_all(d->fd, d->orig_bak_hdr, d->sector,
		       d->alt_lba * d->sector) != 0 ||
	    pwrite_all(d->fd, d->orig_main_ent, d->entry_bytes,
		       d->main_ent_lba * d->sector) != 0 ||
	    pwrite_all(d->fd, d->orig_main_hdr, d->sector,
		       d->sector) != 0 ||
	    fsync(d->fd) != 0) {
		log_line("ERROR: %s: restoring original GPT failed: %s", d->dev,
			 strerror(errno));
		return -1;
	}
	uint8_t *tmp = malloc(d->sector);
	uint8_t *te = malloc(d->entry_bytes);
	if (!tmp || !te) {
		free(tmp);
		free(te);
		return -1;
	}
	int rc = 0;
	if (pread_all(d->fd, tmp, d->sector, d->sector) != 0 ||
	    memcmp(tmp, d->orig_main_hdr, d->sector) != 0 ||
	    pread_all(d->fd, tmp, d->sector,
		      d->alt_lba * d->sector) != 0 ||
	    memcmp(tmp, d->orig_bak_hdr, d->sector) != 0 ||
	    pread_all(d->fd, te, d->entry_bytes,
		      d->main_ent_lba * d->sector) != 0 ||
	    memcmp(te, d->orig_main_ent, d->entry_bytes) != 0 ||
	    pread_all(d->fd, te, d->entry_bytes,
		      d->bak_ent_lba * d->sector) != 0 ||
	    memcmp(te, d->orig_bak_ent, d->entry_bytes) != 0) {
		log_line("ERROR: %s: restored GPT read-back mismatch", d->dev);
		rc = -1;
	}
	free(tmp);
	free(te);
	return rc;
}

static int restore_all_disks(void)
{
	int ret = 0;
	for (int i = 0; i < ndisks; i++) {
		if (!disks[i].modified)
			continue;
		if (disks[i].fd >= 0 && access(disks[i].path, R_OK) == 0) {
			int fd = open(disks[i].path, O_RDWR | O_CLOEXEC);
			if (fd >= 0) {
				close(disks[i].fd);
				disks[i].fd = fd;
			}
		}
		if (disk_restore_orig(&disks[i]) != 0)
			ret = -1;
	}
	if (ret == 0)
		log_line("original GPT tables restored and verified");
	return ret;
}

static int disk_reopen_rw(struct disk *d)
{
	int fd = open(d->path, O_RDWR | O_CLOEXEC);
	if (fd < 0) {
		log_line("ERROR: cannot reopen %s for writing: %s", d->path,
			 strerror(errno));
		return -1;
	}
	if (d->fd >= 0)
		close(d->fd);
	d->fd = fd;
	return 0;
}

static int write_and_verify_file(const char *path, const void *data,
				 size_t len, uint32_t *crc_out)
{
	int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
	if (fd < 0) {
		log_line("ERROR: cannot create backup %s: %s", path,
			 strerror(errno));
		return -1;
	}
	bool ok = pwrite_all(fd, data, len, 0) == 0 && fsync(fd) == 0;
	int saved_errno = errno;
	close(fd);
	if (!ok) {
		log_line("ERROR: writing backup %s failed: %s", path,
			 strerror(saved_errno));
		return -1;
	}
	if (crc_out)
		*crc_out = crc32_le(0, data, len);
	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0) {
		log_line("ERROR: reopening backup %s failed", path);
		return -1;
	}
	uint8_t *rb = malloc(len ? len : 1);
	if (!rb) {
		close(fd);
		return -1;
	}
	bool match = pread_all(fd, rb, len, 0) == 0 &&
		     memcmp(rb, data, len) == 0;
	close(fd);
	free(rb);
	if (!match) {
		log_line("ERROR: backup read-back verification failed for %s",
			 path);
		return -1;
	}
	return 0;
}

/* Preserve raw slot metadata before any write: GPT head/tail sectors of every
 * scanned disk, the full raw misc partition when present, and a manifest. */
static int backup_slot_metadata(char current_slot, char target_slot)
{
	char dir[PATH_MAX];
	path_at("/slot-backup", dir, sizeof(dir));
	if (mkdir(dir, 0755) != 0 && errno != EEXIST) {
		log_line("ERROR: cannot create backup directory %s: %s", dir,
			 strerror(errno));
		return -1;
	}
	char manifest[8192];
	int mlen = 0;
	mlen += snprintf(manifest + mlen, sizeof(manifest) - (size_t)mlen,
			 "PLK110 slot metadata backup\n"
			 "current_slot=%c\n"
			 "target_slot=%c\n"
			 "note=GPT raw head/tail regions per LUN; misc full raw partition\n",
			 current_slot, target_slot);
	int files = 1; /* manifest */
	for (int i = 0; i < ndisks; i++) {
		struct disk *d = &disks[i];
		uint64_t disk_bytes = d->total_sectors * d->sector;
		uint64_t head_len = d->main_ent_lba * d->sector +
				    d->entry_bytes;
		uint64_t tail_off = d->bak_ent_lba * d->sector;
		if (head_len > 16u * 1024 * 1024 ||
		    tail_off >= disk_bytes ||
		    disk_bytes - tail_off > 16u * 1024 * 1024) {
			log_line("ERROR: %s GPT metadata backup range too large",
				 d->dev);
			return -1;
		}
		uint64_t tail_len = disk_bytes - tail_off;
		uint8_t *head = malloc(head_len);
		uint8_t *tail = malloc(tail_len);
		if (!head || !tail) {
			free(head);
			free(tail);
			return -1;
		}
		if (pread_all(d->fd, head, head_len, 0) != 0 ||
		    pread_all(d->fd, tail, tail_len, tail_off) != 0) {
			log_line("ERROR: reading %s GPT for backup failed",
				 d->dev);
			free(head);
			free(tail);
			return -1;
		}
		char path[PATH_MAX];
		uint32_t hcrc = 0, tcrc = 0;
		snprintf(path, sizeof(path), "%s/%s-head.bin", dir, d->dev);
		if (write_and_verify_file(path, head, head_len, &hcrc) != 0) {
			free(head);
			free(tail);
			return -1;
		}
		snprintf(path, sizeof(path), "%s/%s-tail.bin", dir, d->dev);
		if (write_and_verify_file(path, tail, tail_len, &tcrc) != 0) {
			free(head);
			free(tail);
			return -1;
		}
		mlen += snprintf(manifest + mlen, sizeof(manifest) - (size_t)mlen,
				 "disk=%s total_sectors=%" PRIu64
				 " sector=%u hdr_crc=0x%08x head_bytes=%" PRIu64
				 " head_crc32=0x%08x tail_off=%" PRIu64
				 " tail_bytes=%" PRIu64 " tail_crc32=0x%08x\n",
				 d->dev, d->total_sectors, d->sector,
				 d->old_main_hdr_crc, head_len, hcrc, tail_off,
				 tail_len, tcrc);
		free(head);
		free(tail);
		files += 2;
	}
	int mi = find_part("misc");
	if (mi == -2) {
		mlen += snprintf(manifest + mlen,
				 sizeof(manifest) - (size_t)mlen,
				 "misc=ambiguous-skipped\n");
	} else if (mi >= 0) {
		struct part *p = &parts[mi];
		struct disk *d = &disks[p->disk];
		uint64_t bytes = (p->last_lba - p->first_lba + 1) * d->sector;
		if (bytes == 0 || bytes > 16u * 1024 * 1024) {
			log_line("ERROR: misc partition backup size unreasonable");
			return -1;
		}
		uint8_t *buf = malloc(bytes);
		if (!buf)
			return -1;
		if (pread_all(d->fd, buf, bytes, p->first_lba * d->sector) != 0) {
			log_line("ERROR: reading misc partition for backup failed");
			free(buf);
			return -1;
		}
		char path[PATH_MAX];
		uint32_t mcrc = 0;
		snprintf(path, sizeof(path), "%s/misc.bin", dir);
		if (write_and_verify_file(path, buf, bytes, &mcrc) != 0) {
			free(buf);
			return -1;
		}
		mlen += snprintf(manifest + mlen, sizeof(manifest) - (size_t)mlen,
				 "misc disk=%s first_lba=%" PRIu64
				 " bytes=%" PRIu64 " crc32=0x%08x file=misc.bin\n",
				 d->dev, p->first_lba, bytes, mcrc);
		free(buf);
		files++;
	}
	char mpath[PATH_MAX];
	snprintf(mpath, sizeof(mpath), "%s/manifest.txt", dir);
	uint32_t mcrc = 0;
	if (write_and_verify_file(mpath, manifest, (size_t)mlen, &mcrc) != 0)
		return -1;
	log_line("backup: %s (%d files, manifest crc32=0x%08x)", dir, files,
		 mcrc);
	return 0;
}

static int read_disk_slot_byte(const struct disk *d, const struct part *p,
			       uint8_t *out)
{
	uint64_t off = d->main_ent_lba * d->sector +
		       (uint64_t)p->entry_idx * d->entry_size + AB_FLAG_OFFSET;
	if (pread_all(d->fd, out, 1, off) != 0)
		return -1;
	return 0;
}

static int verify_active_slot_on_disk(char *active, uint8_t *sa,
				      uint8_t *sb)
{
	int ia = find_part("boot_a");
	int ib = find_part("boot_b");
	if (ia < 0 || ib < 0 || ia == -2 || ib == -2)
		return -1;
	struct part *pa = &parts[ia];
	struct part *pb = &parts[ib];
	if (read_disk_slot_byte(&disks[pa->disk], pa, sa) != 0 ||
	    read_disk_slot_byte(&disks[pb->disk], pb, sb) != 0)
		return -1;
	bool aa = (*sa & AB_ATTR_ACTIVE) != 0;
	bool ab = (*sb & AB_ATTR_ACTIVE) != 0;
	if (aa == ab)
		return -1;
	*active = aa ? 'a' : 'b';
	return 0;
}

/* ------------------------------------------------------------------ */
/* UFS BOOT_LU_EN via sysfs readback + BSG SG_IO */
static bool find_boot_lun_sysfs(char *out, size_t outlen)
{
	char path[PATH_MAX];
	path_at("/sys/devices/platform/soc/1d84000.ufshc/attributes/boot_lun_enabled",
		path, sizeof(path));
	if (access(path, R_OK) == 0) {
		snprintf(out, outlen, "%s", path);
		return true;
	}
	char socdir[PATH_MAX];
	path_at("/sys/devices/platform/soc", socdir, sizeof(socdir));
	DIR *d = opendir(socdir);
	if (!d)
		return false;
	struct dirent *de;
	bool found = false;
	while ((de = readdir(d)) != NULL) {
		size_t l = strlen(de->d_name);
		if (l < 7 || strcmp(de->d_name + l - 6, ".ufshc") != 0)
			continue;
		snprintf(path, sizeof(path), "%s/%s/attributes/boot_lun_enabled",
			 socdir, de->d_name);
		if (access(path, R_OK) == 0) {
			snprintf(out, outlen, "%s", path);
			found = true;
			break;
		}
	}
	closedir(d);
	return found;
}

static int parse_boot_lun_text(const char *buf, int *val)
{
	while (*buf == ' ' || *buf == '\t' || *buf == '\r' || *buf == '\n')
		buf++;
	if (*buf == '\0' || *buf == '-')
		return -1;
	errno = 0;
	char *end = NULL;
	unsigned long v = strtoul(buf, &end, 0);
	if (end == buf || errno == ERANGE || v > 0x7fffffffUL)
		return -1;
	while (*end == ' ' || *end == '\t' || *end == '\r' || *end == '\n')
		end++;
	if (*end != '\0')
		return -1;
	*val = (int)v;
	return 0;
}

static int read_boot_lun_file_value(const char *path, int *val)
{
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	char buf[64];
	ssize_t r = read(fd, buf, sizeof(buf) - 1);
	close(fd);
	if (r <= 0)
		return -1;
	buf[r] = '\0';
	if (parse_boot_lun_text(buf, val) != 0) {
		log_line("ERROR: invalid boot_lun_enabled value in %s: '%s'",
			 path, buf);
		return -1;
	}
	return 0;
}

static int read_boot_lun_sysfs(int *val)
{
	char path[PATH_MAX];
	if (!find_boot_lun_sysfs(path, sizeof(path)))
		return -1;
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	char buf[64];
	ssize_t r = read(fd, buf, sizeof(buf) - 1);
	close(fd);
	if (r <= 0)
		return -1;
	buf[r] = '\0';
	if (parse_boot_lun_text(buf, val) != 0) {
		log_line("ERROR: invalid boot_lun_enabled sysfs value: '%s'", buf);
		return -1;
	}
	return 0;
}

static int ufs_query_attr(int fd, uint8_t idn, bool write, uint32_t value,
			  uint32_t *out)
{
	struct ufs_bsg_request req;
	struct ufs_bsg_reply rsp;
	struct sg_io_v4 io;
	memset(&req, 0, sizeof(req));
	memset(&rsp, 0, sizeof(rsp));
	memset(&io, 0, sizeof(io));
	uint8_t func = write ? QUERY_REQ_FUNC_STD_WRITE : QUERY_REQ_FUNC_STD_READ;
	req.msgcode = UTP_UPIU_QUERY_REQ;
	req.upiu_req.header.dword_0 =
		htobe32((uint32_t)UTP_UPIU_QUERY_REQ << 24);
	req.upiu_req.header.dword_1 = htobe32((uint32_t)func << 16);
	req.upiu_req.header.dword_2 = 0;
	req.upiu_req.qr.opcode = write ? QUERY_REQ_OP_WRITE_ATTR
				       : QUERY_REQ_OP_READ_ATTR;
	req.upiu_req.qr.idn = idn;
	req.upiu_req.qr.index = 0;
	req.upiu_req.qr.selector = 0;
	req.upiu_req.qr.reserved_osf = 0;
	req.upiu_req.qr.length = 0;
	req.upiu_req.qr.value = write ? htobe32(value) : 0;
	req.upiu_req.qr.reserved[0] = 0;
	req.upiu_req.qr.reserved[1] = 0;

	io.guard = 'Q';
	io.protocol = BSG_PROTOCOL_SCSI;
	io.subprotocol = BSG_SUB_PROTOCOL_SCSI_TRANSPORT;
	io.request_len = sizeof(req);
	io.request = (uint64_t)(uintptr_t)&req;
	io.max_response_len = sizeof(rsp);
	io.response = (uint64_t)(uintptr_t)&rsp;
	io.timeout = 10000;

	int ret = ioctl(fd, SG_IO, &io);
	if (ret < 0) {
		log_line("UFS BSG %s ioctl failed: %s",
			 write ? "WRITE_ATTR" : "READ_ATTR", strerror(errno));
		return -1;
	}
	if (io.info || io.driver_status || io.transport_status ||
	    io.device_status) {
		log_line("UFS BSG %s error: info=0x%x driver=0x%x transport=0x%x device=0x%x",
			 write ? "WRITE_ATTR" : "READ_ATTR", io.info,
			 io.driver_status, io.transport_status, io.device_status);
		return -1;
	}
	if (rsp.result != 0) {
		log_line("UFS query %s failed: result=0x%x",
			 write ? "WRITE_ATTR" : "READ_ATTR", (unsigned)rsp.result);
		return -1;
	}
	uint8_t *rh = (uint8_t *)&rsp.upiu_rsp.header;
	if (rh[6] != 0 || rh[7] != 0) {
		log_line("UFS query %s response=0x%02x status=0x%02x",
			 write ? "WRITE_ATTR" : "READ_ATTR", rh[6], rh[7]);
		return -1;
	}
	if (out)
		*out = be32toh(rsp.upiu_rsp.qr.value);
	return 0;
}

static int try_open_bsg(void)
{
	static const char *const paths[] = {
		"/dev/bsg/ufs-bsg0", "/dev/ufs-bsg0",
		"/dev/bsg/ufs-bsg", "/dev/ufs-bsg",
	};
	char path[PATH_MAX];
	for (size_t i = 0; i < ARRAY_SIZE(paths); i++) {
		path_at(paths[i], path, sizeof(path));
		int fd = open(path, O_RDWR | O_CLOEXEC);
		if (fd >= 0)
			return fd;
	}
	/* Fallback: create the node from /sys/class/bsg. */
	char bsgdir[PATH_MAX];
	path_at("/sys/class/bsg", bsgdir, sizeof(bsgdir));
	DIR *d = opendir(bsgdir);
	if (!d)
		return -1;
	int fd = -1;
	struct dirent *de;
	while ((de = readdir(d)) != NULL) {
		if (strncmp(de->d_name, "ufs-bsg", 7) != 0)
			continue;
		char devpath[PATH_MAX];
		snprintf(devpath, sizeof(devpath), "%s/%s/dev", bsgdir,
			 de->d_name);
		int f = open(devpath, O_RDONLY | O_CLOEXEC);
		if (f < 0)
			continue;
		char buf[64];
		ssize_t r = read(f, buf, sizeof(buf) - 1);
		close(f);
		if (r <= 0)
			continue;
		buf[r] = '\0';
		unsigned int maj, min;
		if (sscanf(buf, "%u:%u", &maj, &min) != 2)
			continue;
		if (g_root[0] == '\0') {
			mkdir("/dev/bsg", 0755);
			char node[PATH_MAX];
			snprintf(node, sizeof(node), "/dev/bsg/%s",
				 de->d_name);
			mknod(node, S_IFCHR | 0600, makedev(maj, min));
			fd = open(node, O_RDWR | O_CLOEXEC);
		} else {
			char node[PATH_MAX];
			path_at("/dev/bsg/", node, sizeof(node));
			snprintf(node + strlen(node),
				 sizeof(node) - strlen(node), "%s",
				 de->d_name);
			fd = open(node, O_RDWR | O_CLOEXEC);
		}
		if (fd >= 0)
			break;
	}
	closedir(d);
	return fd;
}

static int bsg_read_boot_lun(int fd, int *val)
{
	uint32_t v = 0;
	if (ufs_query_attr(fd, QUERY_ATTR_IDN_BOOT_LU_EN, false, 0, &v) != 0)
		return -1;
	*val = (int)v;
	return 0;
}

static int read_boot_lun_bsg(int *val)
{
	int fd = try_open_bsg();
	if (fd < 0)
		return -1;
	int rc = bsg_read_boot_lun(fd, val);
	close(fd);
	return rc;
}

static bool boot_lun_simulated_fail(void)
{
	if (g_simulate_boot_lun_fail == 2)
		return true;
	if (g_simulate_boot_lun_fail == 1 && !g_boot_lun_sim_failed_once) {
		g_boot_lun_sim_failed_once = true;
		return true;
	}
	return false;
}

static int set_boot_lun(int lun_id)
{
	if (boot_lun_simulated_fail()) {
		log_line("TEST: simulating UFS boot LUN write failure (target=%d)",
			 lun_id);
		return -1;
	}
	if (g_boot_lun_file[0] != '\0') {
		int fd = open(g_boot_lun_file, O_WRONLY | O_CREAT | O_TRUNC,
			      0600);
		if (fd < 0) {
			log_line("ERROR: cannot write %s: %s", g_boot_lun_file,
				 strerror(errno));
			return -1;
		}
		char buf[32];
		int n = snprintf(buf, sizeof(buf), "%d\n", lun_id);
		bool ok = write(fd, buf, (size_t)n) == n && fsync(fd) == 0;
		close(fd);
		if (!ok) {
			log_line("ERROR: writing %s failed", g_boot_lun_file);
			return -1;
		}
		if (g_simulate_boot_lun_readback_fail) {
			log_line("TEST: simulating UFS boot LUN readback failure (wrote %d)",
				 lun_id);
			return -1;
		}
		int got = -1;
		if (read_boot_lun_file_value(g_boot_lun_file, &got) != 0 ||
		    got != lun_id) {
			log_line("ERROR: UFS boot LUN file readback %d != %d",
				 got, lun_id);
			return -1;
		}
		log_line("UFS boot_lun_enabled readback: %d", got);
		return 0;
	}
	int fd = try_open_bsg();
	if (fd < 0) {
		log_line("ERROR: no UFS BSG device (/dev/bsg/ufs-bsg0 or /dev/ufs-bsg0)");
		return -1;
	}
	int rc = ufs_query_attr(fd, QUERY_ATTR_IDN_BOOT_LU_EN, true,
				(uint32_t)lun_id, NULL);
	if (rc == 0 && g_simulate_boot_lun_readback_fail) {
		log_line("TEST: simulating UFS boot LUN readback failure (wrote %d)",
			 lun_id);
		rc = -1;
	}
	bool dev_verified = false;
	if (rc == 0) {
		int dev_val = -1;
		if (bsg_read_boot_lun(fd, &dev_val) == 0) {
			if (dev_val != lun_id) {
				log_line("ERROR: UFS BSG READ_ATTR boot_lun_enabled %d != %d",
					 dev_val, lun_id);
				rc = -1;
			} else {
				dev_verified = true;
				log_line("UFS BSG READ_ATTR boot_lun_enabled: %d",
					 dev_val);
			}
		} else {
			log_line("WARNING: UFS BSG READ_ATTR verification unavailable");
		}
	}
	close(fd);
	if (rc != 0)
		return -1;
	int got = -1;
	bool sysfs_present = false;
	bool sysfs_ok = false;
	char spath[PATH_MAX];
	if (find_boot_lun_sysfs(spath, sizeof(spath))) {
		sysfs_present = true;
		if (read_boot_lun_sysfs(&got) == 0) {
			if (got != lun_id) {
				log_line("ERROR: UFS boot_lun_enabled sysfs readback %d != %d",
					 got, lun_id);
				return -1;
			}
			sysfs_ok = true;
			log_line("UFS boot_lun_enabled sysfs readback: %d", got);
		} else {
			log_line("ERROR: UFS boot_lun_enabled sysfs value is invalid/unreadable after write");
			return -1;
		}
	} else if (!sysfs_present) {
		log_line("WARNING: UFS boot_lun_enabled sysfs readback unavailable");
	}
	if (!sysfs_ok && !dev_verified) {
		/* No verification source answered; one more BSG read attempt. */
		int check = -1;
		if (read_boot_lun_bsg(&check) == 0 && check == lun_id) {
			log_line("UFS boot_lun_enabled BSG readback confirmed: %d",
				 check);
			return 0;
		}
		log_line("ERROR: no UFS boot LUN readback available; cannot verify state");
		return -1;
	}
	return 0;
}

/* Read and verify the current UFS boot LUN value from every available
 * source. Returns 0 only when at least one authoritative source answered and
 * every answering source matches expected_lun. */
static int verify_boot_lun_consistency(const char *phase, int expected_lun,
				       char expected_slot)
{
	bool checked = false;
	bool ok = true;
	int got = -1;
	char spath[PATH_MAX];
	if (find_boot_lun_sysfs(spath, sizeof(spath))) {
		if (read_boot_lun_sysfs(&got) != 0) {
			log_line("ERROR: consistency %s: sysfs boot_lun_enabled value invalid/unreadable",
				 phase);
			return -1;
		}
		checked = true;
		log_line("consistency %s: sysfs boot_lun_enabled=%d (expected %d slot %c)",
			 phase, got, expected_lun, expected_slot);
		if (got != expected_lun)
			ok = false;
	}
	if (g_boot_lun_file[0] != '\0') {
		got = -1;
		if (read_boot_lun_file_value(g_boot_lun_file, &got) == 0) {
			checked = true;
			log_line("consistency %s: boot-lun-file=%d (expected %d slot %c)",
				 phase, got, expected_lun, expected_slot);
			if (got != expected_lun)
				ok = false;
		}
	} else if (read_boot_lun_bsg(&got) == 0) {
		checked = true;
		log_line("consistency %s: UFS BSG READ_ATTR boot_lun_enabled=%d (expected %d slot %c)",
			 phase, got, expected_lun, expected_slot);
		if (got != expected_lun)
			ok = false;
	}
	if (!checked) {
		log_line("ERROR: consistency %s: no UFS boot LUN readback source available",
			 phase);
		return -1;
	}
	return ok ? 0 : -1;
}

/* Preflight before any GPT/UFS write: verify that the BLU channel can be
 * read/written and that the current GPT active slot and UFS boot LUN agree.
 * Returns 0 if the boot LUN change can proceed safely. */
static int preflight_boot_lun(char current_slot, int current_lun)
{
	int sys_val = -1;
	int dev_val = -1;
	bool have_sysfs = false;
	bool have_dev = false;
	char sysfs_path[PATH_MAX];
	if (find_boot_lun_sysfs(sysfs_path, sizeof(sysfs_path))) {
		if (read_boot_lun_sysfs(&sys_val) == 0) {
			have_sysfs = true;
			log_line("UFS boot_lun_enabled before (sysfs): %d", sys_val);
		} else {
			log_line("ERROR: invalid/unreadable UFS boot_lun_enabled sysfs value in %s",
				 sysfs_path);
			return -1;
		}
	}
	if (g_boot_lun_file[0] != '\0') {
		int fv = -1;
		if (read_boot_lun_file_value(g_boot_lun_file, &fv) == 0) {
			have_dev = true;
			dev_val = fv;
			log_line("UFS boot_lun_enabled before (file): %d", fv);
		} else if (access(g_boot_lun_file, F_OK) == 0) {
			log_line("ERROR: boot-lun-file %s exists but is invalid/unreadable",
				 g_boot_lun_file);
			return -1;
		} else {
			log_line("WARNING: cannot read boot-lun-file %s before switch",
				 g_boot_lun_file);
		}
	} else {
		int fd = try_open_bsg();
		if (fd < 0) {
			log_line("ERROR: UFS BSG unavailable; cannot safely set/verify boot LUN");
			return -1;
		}
		if (bsg_read_boot_lun(fd, &dev_val) == 0) {
			have_dev = true;
			log_line("UFS BSG READ_ATTR boot_lun_enabled before: %d",
				 dev_val);
		} else {
			log_line("ERROR: UFS BSG READ_ATTR failed before switch");
			close(fd);
			return -1;
		}
		close(fd);
	}
	if (!have_sysfs && !have_dev) {
		if (g_boot_lun_file[0] != '\0') {
			/* Offline test hook may intentionally target a missing file
			 * to exercise post-write rollback/halt paths. */
			log_line("note: boot-lun-file unreadable before switch (test path)");
			return 0;
		}
		log_line("ERROR: no UFS boot_lun_enabled readback source before switch");
		return -1;
	}
	if (have_sysfs && sys_val != current_lun) {
		log_line("ERROR: UFS boot_lun_enabled sysfs=%d != expected %d for slot %c; state inconsistent",
			 sys_val, current_lun, current_slot);
		return -1;
	}
	if (have_dev && dev_val != current_lun) {
		log_line("ERROR: UFS boot_lun_enabled device=%d != expected %d for slot %c; state inconsistent",
			 dev_val, current_lun, current_slot);
		return -1;
	}
	log_line("UFS boot LUN preflight OK: current=%d (slot %c), target mapping known",
		 current_lun, current_slot);
	return 0;
}

/* ------------------------------------------------------------------ */
/* Init environment */
static void mount_pseudo_filesystems(void)
{
	if (g_root[0] != '\0') {
		log_line("mounts: skipped (sysroot %s)", g_root);
		return;
	}
	(void)mkdir("/proc", 0555);
	(void)mkdir("/sys", 0555);
	(void)mkdir("/dev", 0755);
	static const struct {
		const char *src;
		const char *dst;
		const char *type;
	} mounts[] = {
		{ "proc", "/proc", "proc" },
		{ "sysfs", "/sys", "sysfs" },
		{ "devtmpfs", "/dev", "devtmpfs" },
	};
	for (size_t i = 0; i < ARRAY_SIZE(mounts); i++) {
		if (mount(mounts[i].src, mounts[i].dst, mounts[i].type, 0,
			  "") == 0) {
			log_line("mount %s: ok", mounts[i].type);
		} else if (errno == EBUSY) {
			log_line("mount %s: already mounted",
				 mounts[i].type);
		} else {
			log_line("ERROR: mount %s on %s failed: %s",
				 mounts[i].type, mounts[i].dst,
				 strerror(errno));
		}
	}
}

static void halt_forever(void)
{
	log_line("Stopped without switching; power-button reboot returns the current slot.");
	persist_shutdown();
	if (getpid() == 1) {
		for (;;)
			pause();
	}
}

static void do_reboot(int no_reboot)
{
	log_line("Rebooting...");
	persist_shutdown();
	sync();
	if (no_reboot)
		return;
	int rc = reboot(RB_AUTOBOOT);
	log_line("ERROR: reboot syscall failed: %s", strerror(errno));
	(void)rc;
	halt_forever();
}

/* ------------------------------------------------------------------ */
static void usage(const char *argv0)
{
	fprintf(stderr,
		"Usage: %s [options]\n"
		"  --sysroot DIR          prepend DIR to all absolute paths (tests)\n"
		"  --delay SECONDS        countdown seconds (default 5)\n"
		"  --target a|b|toggle    target slot (default toggle)\n"
		"  --dry-run              validate and plan only\n"
		"  --no-reboot            do not reboot after switching (tests)\n"
		"  --no-fb                disable framebuffer output\n"
		"  --no-boot-lun          do not change UFS boot LUN (tests)\n"
		"  --boot-lun-file FILE   write boot LUN id to FILE instead of BSG\n"
		"  --log-wait SECONDS     wait for PARTNAME=denial SSD (default 10; forces usb_role host)\n"
		"  --persist-log-file FILE  append log to FILE (tests)\n"
		"  --simulate-readback-fail  test rollback path\n"
		"  --simulate-boot-lun-fail N  test BLU write failure (1=target, 2=all)\n"
		"  --simulate-boot-lun-readback-fail  test BLU readback failure\n"
		"  --force                allow switching to a slot marked unbootable\n",
		argv0);
}

int main(int argc, char **argv)
{
	bool init_invocation = (argc <= 1);
	log_open_early(init_invocation);
	log_line("=== /init early entry: pid=%d ppid=%d uid=%d argc=%d ===",
		 (int)getpid(), (int)getppid(), (int)getuid(), argc);
	struct utsname un;
	const char *rel = "?";
	if (uname(&un) == 0)
		rel = un.release;
	log_line("early: kernel %s", rel);
	bool init_args = (argc > 1);
	bool lun_uncertain = false;
	bool blu_touched = false;
	for (int i = 1; i < argc; i++) {
		if (strcmp(argv[i], "--help") == 0 ||
		    strcmp(argv[i], "-h") == 0) {
			usage(argv[0]);
			return 0;
		} else if (strcmp(argv[i], "--sysroot") == 0 && i + 1 < argc) {
			snprintf(g_root, sizeof(g_root), "%s", argv[++i]);
		} else if (strcmp(argv[i], "--delay") == 0 && i + 1 < argc) {
			g_delay = atoi(argv[++i]);
		} else if (strcmp(argv[i], "--target") == 0 && i + 1 < argc) {
			const char *v = argv[++i];
			if (strcmp(v, "a") == 0 || strcmp(v, "A") == 0)
				g_target_opt = 'a';
			else if (strcmp(v, "b") == 0 || strcmp(v, "B") == 0)
				g_target_opt = 'b';
			else if (strcmp(v, "toggle") == 0)
				g_target_opt = 0;
			else {
				fprintf(stderr, "bad --target %s\n", v);
				return 2;
			}
		} else if (strcmp(argv[i], "--dry-run") == 0) {
			g_dry_run = true;
		} else if (strcmp(argv[i], "--no-reboot") == 0) {
			g_no_reboot = true;
		} else if (strcmp(argv[i], "--no-fb") == 0) {
			g_no_fb = true;
		} else if (strcmp(argv[i], "--no-boot-lun") == 0) {
			g_no_boot_lun = true;
		} else if (strcmp(argv[i], "--boot-lun-file") == 0 &&
			   i + 1 < argc) {
			snprintf(g_boot_lun_file, sizeof(g_boot_lun_file), "%s",
				 argv[++i]);
		} else if (strcmp(argv[i], "--log-wait") == 0 && i + 1 < argc) {
			g_log_wait = atoi(argv[++i]);
		} else if (strcmp(argv[i], "--persist-log-file") == 0 &&
			   i + 1 < argc) {
			snprintf(g_persist_log_file, sizeof(g_persist_log_file), "%s",
				 argv[++i]);
		} else if (strcmp(argv[i], "--simulate-readback-fail") == 0) {
			g_simulate_readback_fail = true;
		} else if (strcmp(argv[i], "--simulate-boot-lun-fail") == 0 &&
			   i + 1 < argc) {
			g_simulate_boot_lun_fail = atoi(argv[++i]);
		} else if (strcmp(argv[i], "--simulate-boot-lun-readback-fail") == 0) {
			g_simulate_boot_lun_readback_fail = true;
		} else if (strcmp(argv[i], "--force") == 0) {
			g_force = true;
		} else {
			fprintf(stderr, "unknown/incomplete option %s\n",
				argv[i]);
			usage(argv[0]);
			return 2;
		}
	}
	if (strcmp(g_root, "/") == 0)
		g_root[0] = '\0';
	size_t rl = strlen(g_root);
	while (rl > 0 && g_root[rl - 1] == '/')
		g_root[--rl] = '\0';

	log_line("stage: mounting proc/sysfs/devtmpfs");
	mount_pseudo_filesystems();
	log_line("stage: opening console/tty/kmsg/pmsg outputs");
	log_open_files();
	log_line("log outputs: %d fd(s), kmsg=%s, pmsg=%s", log_nfds,
		 kmsg_fd >= 0 ? "open" : "unavailable",
		 pmsg_fd >= 0 ? "open" : "unavailable");
	if (g_root[0] == '\0' && !g_no_fb)
		(void)fb_init();
	else
		log_line("fb0: skipped");

	/* Kernel cmdline tunables (non-argument/init mode). */
	if (!init_args) {
		char v[64];
		if (cmdline_value("slotswitcher.delay", v, sizeof(v)) == 0) {
			int d = atoi(v);
			if (d >= 0 && d <= 30)
				g_delay = d;
		}
		if (cmdline_value("slotswitcher.target", v, sizeof(v)) == 0) {
			if (strcmp(v, "a") == 0)
				g_target_opt = 'a';
			else if (strcmp(v, "b") == 0)
				g_target_opt = 'b';
		}
		if (cmdline_value("slotswitcher.dryrun", v, sizeof(v)) == 0 &&
		    atoi(v) != 0) {
			if (g_dryrun_locked)
				log_line("note: dry-run image ignores slotswitcher.dryrun=0 override");
			g_dry_run = true;
		}
		if (cmdline_value("slotswitcher.nofb", v, sizeof(v)) == 0 &&
		    atoi(v) != 0)
			g_no_fb = true;
		if (cmdline_value("slotswitcher.force", v, sizeof(v)) == 0 &&
		    atoi(v) != 0)
			g_force = true;
		if (cmdline_value("slotswitcher.logwait", v, sizeof(v)) == 0) {
			int w = atoi(v);
			if (w >= 0 && w <= 30)
				g_log_wait = w;
		}
	}
	if (g_log_wait < 0)
		g_log_wait = 0;
	if (g_log_wait > 30)
		g_log_wait = 30;
	log_line("tunables: delay=%d target=%c logwait=%d dryrun=%d nobf=%d force=%d",
		 g_delay, g_target_opt ? g_target_opt : '?', g_log_wait,
		 g_dry_run ? 1 : 0, g_no_fb ? 1 : 0, g_force ? 1 : 0);

	persist_init();

	if (SLOTSWITCHER_DRYRUN_IMAGE) {
		g_dry_run = true;
		g_dryrun_locked = true;
	}
	log_line("=== slot-switch run start (pid %d) ===", (int)getpid());
	log_line("PLK110 slot-switch recovery (kernel %s)", rel);
	log_line("image mode: %s%s",
		 g_dryrun_locked ? "DRY-RUN (write-disabled)"
				 : "WRITE-ENABLED",
		 g_dryrun_locked ? "" :
		 (g_dry_run ? " (--dry-run active)" : ""));
	{
		char cbuf[400];
		if (read_text_file("/proc/cmdline", cbuf, sizeof(cbuf)) == 0) {
			size_t cl = strlen(cbuf);
			while (cl > 0 && (cbuf[cl - 1] == '\n' ||
					  cbuf[cl - 1] == '\r'))
				cbuf[--cl] = '\0';
			log_line("cmdline: %s", cbuf);
		}
	}

	log_line("stage: scanning block devices");
	if (scan_disks() != 0)
		goto fail;
	log_line("stage: disks scanned (%d disk(s), %d partition(s))",
		 ndisks, nparts);

	char gpt_slot;
	if (gpt_active_slot(&gpt_slot) != 0)
		goto fail;
	log_line("stage: active slot detected from GPT");
	char slot_buf = 0, source[64] = "";
	int have_booted = detect_booted_slot(&slot_buf, source, sizeof(source));
	if (have_booted < 0)
		goto fail;
	char current_slot = gpt_slot;
	if (have_booted == 0) {
		if (slot_buf != gpt_slot) {
			log_line("ERROR: booted slot %c (%s) != GPT active slot %c; refusing",
				 slot_buf, source, gpt_slot);
			goto fail;
		}
		log_line("current slot: %c (%s; GPT active boot_%c)", current_slot,
			 source, gpt_slot);
	} else {
		log_line("current slot: %c (GPT active; bootconfig/cmdline slot absent)",
			 current_slot);
	}
	char target_slot = (g_target_opt == 0) ? (current_slot == 'a' ? 'b' : 'a')
					       : (char)g_target_opt;
	if (target_slot == current_slot) {
		log_line("target slot %c equals current slot; nothing to do",
			 target_slot);
		if (getpid() == 1) {
			halt_forever();
			return 0;
		}
		persist_shutdown();
		return 0;
	}
	log_line("target slot: %c (toggle)", target_slot);

	int target_lun = (target_slot == 'a') ? BOOT_LUN_A_ID : BOOT_LUN_B_ID;
	int current_lun = (current_slot == 'a') ? BOOT_LUN_A_ID : BOOT_LUN_B_ID;

	log_line("stage: validating target slot %c partitions", target_slot);
	if (validate_target_partition(target_slot, "boot", true,
				      100663296ULL) != 0)
		goto fail;
	if (validate_target_partition(target_slot, "init_boot", false,
				      8388608ULL) != 0)
		goto fail;
	log_line("stage: building switch plan");
	if (build_switch_plan(current_slot, target_slot) != 0)
		goto fail;
	for (int i = 0; i < npair_changes; i++) {
		struct pair_change *pc = &pair_changes[i];
		log_line("plan: %s pair %s: %s_%c slotbyte 0x%02x -> 0x%02x, %s_%c slotbyte 0x%02x -> 0x%02x; type GUIDs swapped",
			 disks[pc->disk].dev, pc->base,
			 pc->base, pc->active,
			 (unsigned)pc->old_slot_byte_active,
			 (unsigned)pc->new_slot_byte_other,
			 pc->base, pc->target,
			 (unsigned)pc->old_slot_byte_inactive,
			 (unsigned)pc->new_slot_byte_target);
	}
	for (int i = 0; i < ndisks; i++) {
		if (!disks[i].modified)
			continue;
		regen_disk_crcs(&disks[i]);
		log_line("%s: %d pairs updated; entries CRC 0x%08x -> 0x%08x; header CRC 0x%08x -> 0x%08x",
			 disks[i].dev, disks[i].pairs_changed,
			 disks[i].old_main_ent_crc,
			 get_le32(disks[i].main_hdr + GPT_ENTRY_CRC_OFF),
			 disks[i].old_main_hdr_crc,
			 get_le32(disks[i].main_hdr + GPT_HEADER_CRC_OFF));
	}
	int modified_disks = 0;
	for (int i = 0; i < ndisks; i++)
		if (disks[i].modified)
			modified_disks++;
	log_line("plan: %d in-list pairs on %d disk(s); target boot_%c active=0x%02x, old boot_%c active bit cleared",
		 npair_changes, modified_disks, target_slot,
		 AB_SLOT_ACTIVE_VAL, current_slot);
	int lun_plan_before = -1;
	if (read_boot_lun_sysfs(&lun_plan_before) == 0)
		log_line("UFS boot_lun_enabled before (sysfs): %d", lun_plan_before);
	else
		log_line("UFS boot_lun_enabled before (sysfs): unavailable or invalid");
	log_line("plan: UFS boot_lun_enabled %d (slot %c) -> %d (slot %c)",
		 current_lun, current_slot, target_lun, target_slot);
	log_line("stage: UFS boot LUN preflight");
	bool preflight_ok = true;
	if (!g_no_boot_lun) {
		if (preflight_boot_lun(current_slot, current_lun) != 0) {
			preflight_ok = false;
			if (g_dry_run) {
				log_line("ERROR: UFS boot LUN preflight failed; dry-run validation failed (no GPT/UFS writes)");
			} else {
				log_line("ERROR: UFS boot LUN preflight failed; refusing before any GPT/UFS write");
				goto fail;
			}
		}
	} else {
		log_line("UFS boot LUN preflight skipped (--no-boot-lun)");
	}
	log_line("stage: metadata backup");
	if (backup_slot_metadata(current_slot, target_slot) != 0) {
		log_line("ERROR: metadata backup failed; refusing to switch");
		goto fail;
	}
	if (g_dry_run) {
		if (!preflight_ok) {
			log_line("dry-run: validation failed; no GPT/UFS writes performed; no reboot");
			log_line("RESULT: DRY-RUN VALIDATION FAILED before=%c target=%c; UFS boot LUN preflight failed; planned %d pairs on %d disk(s); backup verified; no writes",
				 current_slot, target_slot, npair_changes,
				 modified_disks);
			halt_forever();
			return 1;
		}
		log_line("dry-run: no GPT/UFS writes performed; no reboot");
		log_line("RESULT: DRY-RUN OK before=%c target=%c; planned %d pairs on %d disk(s); backup verified; no writes",
			 current_slot, target_slot, npair_changes, modified_disks);
		halt_forever();
		return 0;
	}
	if (g_delay < 0)
		g_delay = 0;
	if (g_delay > 60)
		g_delay = 60;
	for (int s = g_delay; s > 0; s--) {
		log_line("Switching active slot %c -> %c in %d s (auto)",
			 current_slot, target_slot, s);
		sleep_seconds(1);
	}
	log_line("Switching active slot %c -> %c now", current_slot,
		 target_slot);

	/* Open only the modified disks read-write now. */
	for (int i = 0; i < ndisks; i++) {
		if (!disks[i].modified)
			continue;
		if (disk_reopen_rw(&disks[i]) != 0)
			goto fail;
	}

	/* Write and verify every modified GPT. */
	for (int i = 0; i < ndisks; i++) {
		if (!disks[i].modified)
			continue;
		if (disk_write_new(&disks[i]) != 0)
			goto restore_fail;
		if (disk_verify_new(&disks[i], g_simulate_readback_fail) != 0)
			goto restore_fail;
	}
	log_line("GPT write verified on %d disk(s)", modified_disks);
	char active_on_disk = 0;
	uint8_t dsa = 0, dsb = 0;
	if (verify_active_slot_on_disk(&active_on_disk, &dsa, &dsb) != 0 ||
	    active_on_disk != target_slot) {
		log_line("ERROR: disk read-back active slot %c != target %c (boot_a=0x%02x boot_b=0x%02x)",
			 active_on_disk ? active_on_disk : '?', target_slot, dsa,
			 dsb);
		goto restore_fail;
	}
	log_line("disk active slot verified: before=%c after=%c (boot_a=0x%02x boot_b=0x%02x)",
		 current_slot, active_on_disk, dsa, dsb);

	/* Switch the UFS boot LUN to the target slot's xbl. */
	if (!g_no_boot_lun) {
		blu_touched = true;
		if (set_boot_lun(target_lun) != 0) {
			log_line("ERROR: setting UFS boot LUN %d failed",
				 target_lun);
			goto restore_fail;
		}
		log_line("UFS boot LUN set to %d (slot %c)", target_lun,
			 target_slot);
		if (verify_boot_lun_consistency("after set", target_lun,
						target_slot) != 0) {
			log_line("ERROR: UFS boot LUN target verification failed; rolling back");
			goto restore_fail;
		}
	} else {
		log_line("UFS boot LUN change skipped (--no-boot-lun)");
	}

	if (verify_active_slot_on_disk(&active_on_disk, &dsa, &dsb) != 0 ||
	    active_on_disk != target_slot) {
		log_line("ERROR: final GPT active slot check %c != target %c; rolling back",
			 active_on_disk ? active_on_disk : '?', target_slot);
		goto restore_fail;
	}
	log_line("consistency final: GPT active=%c, UFS boot_lun_enabled=%d (slot %c) OK",
		 active_on_disk, g_no_boot_lun ? current_lun : target_lun,
		 g_no_boot_lun ? current_slot : target_slot);
	log_line("slot switch verified: %c -> %c", current_slot, target_slot);
	log_line("RESULT: OK before=%c after=%c; active slot switched; rebooting",
		 current_slot, target_slot);
	do_reboot(g_no_reboot);
	return 0;

restore_fail:
	log_line("ERROR: slot switch failed; rolling back GPT metadata");
	bool rollback_ok = true;
	if (restore_all_disks() != 0) {
		log_line("CRITICAL: GPT rollback verification failed; NOT rebooting");
		rollback_ok = false;
	} else {
		char active_rb = 0;
		uint8_t rsa = 0, rsb = 0;
		if (verify_active_slot_on_disk(&active_rb, &rsa, &rsb) != 0 ||
		    active_rb != current_slot) {
			log_line("CRITICAL: GPT rollback active slot readback %c != expected %c (boot_a=0x%02x boot_b=0x%02x); NOT rebooting",
				 active_rb ? active_rb : '?', current_slot, rsa,
				 rsb);
			rollback_ok = false;
		} else {
			log_line("GPT rollback verified: active slot %c (boot_a=0x%02x boot_b=0x%02x)",
				 active_rb, rsa, rsb);
		}
	}
	if (!g_no_boot_lun) {
		if (blu_touched) {
			log_line("rolling back UFS boot LUN to %d (slot %c)",
				 current_lun, current_slot);
			if (set_boot_lun(current_lun) != 0) {
				log_line("CRITICAL: UFS boot LUN revert to %d failed; boot LUN state is uncertain",
					 current_lun);
				lun_uncertain = true;
			} else {
				log_line("UFS boot LUN reverted to %d (slot %c)",
					 current_lun, current_slot);
			}
		}
		if (verify_boot_lun_consistency("rollback", current_lun,
						current_slot) != 0) {
			log_line("CRITICAL: UFS boot LUN rollback consistency check failed; boot LUN state is uncertain");
			lun_uncertain = true;
		}
	}
	if (!rollback_ok || lun_uncertain) {
		log_line("CRITICAL: rollback incomplete or GPT/BLU state uncertain; NOT rebooting");
		halt_forever();
		return 1;
	}
	log_line("RESULT: REFUSED before=%c target=%c; old slot restored and verified (GPT+BLU); NOT rebooting",
		 current_slot, target_slot);
	halt_forever();
	return 1;
fail:
	log_line("RESULT: REFUSED; active slot unchanged; NOT rebooting");
	halt_forever();
	return 1;
}
