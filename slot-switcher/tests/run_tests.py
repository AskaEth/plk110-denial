#!/usr/bin/env python3
"""Offline tests for the PLK110 slot-switch recovery init.

Builds synthetic GPT disks from the PLK110 partition metadata captured
read-only from the device (names, partition type GUIDs, slot attributes), then
runs the compiled init (native, qemu-aarch64, and the init unpacked from the
recovery image) against a fake sysroot. No real device or block device is
touched.
"""
import argparse
import gzip
import hashlib
import io
import json
import os
import platform
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import uuid
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
META_PATH = os.path.join(HERE, "plk110_gpt_metadata.json")

SECTOR = 4096
GPT_ESIZE = 128
GPT_ENTRY_BYTES = 128 * GPT_ESIZE
MAIN_ENTRIES_LBA = 2
FIRST_USABLE = 6
ALL_DISKS = sorted(json.load(open(META_PATH)).keys())

AB_LIST = [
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
]
UFS_EXCLUDED = {
    "xbl", "xbl_config", "xbl_ac_config", "tme_cfg", "tme_fw",
    "tme_seq_patch", "multiimgoem", "multiimgqti",
}
AB_ACTIVE = 0x04
AB_FLAG_OFF = 54


def crc32(data):
    return zlib.crc32(data) & 0xffffffff


def guid_bytes_le(s):
    return uuid.UUID(s).bytes_le


BOOT_SIZE = 100663296
INIT_BOOT_SIZE = 8388608
MISC_SIZE = 1048576


def layout_for(entries, count):
    spans = []
    first = FIRST_USABLE
    for e in entries:
        nm = e["name"]
        if nm in ("boot_a", "boot_b"):
            size = BOOT_SIZE
        elif nm in ("init_boot_a", "init_boot_b"):
            size = INIT_BOOT_SIZE
        elif nm == "misc":
            size = MISC_SIZE
        else:
            size = 2 * SECTOR
        assert size % SECTOR == 0
        span = size // SECTOR
        spans.append((first, first + span - 1))
        first += span
    last_usable = first
    alt = first + 5
    # PLK110 puts backup entry arrays at alt_lba - 4 on every LUN: 128-entry
    # sde uses all 4 sectors, while 32-entry LUNs use 1 sector + 3 zero padding
    # sectors before the backup header.
    bak_ent_lba = alt - 4
    total = alt + 1
    nbytes = count * GPT_ESIZE
    assert nbytes // SECTOR <= 4
    assert MAIN_ENTRIES_LBA + (nbytes + SECTOR - 1) // SECTOR <= bak_ent_lba
    return spans, total, alt, bak_ent_lba, last_usable, nbytes


def build_entries_array(entries, spans, count):
    arr = bytearray(count * GPT_ESIZE)
    info = {}
    for pos, (e, (first, last)) in enumerate(zip(entries, spans)):
        off = pos * GPT_ESIZE
        arr[off:off + 16] = guid_bytes_le(e["type"])
        uniq = uuid.uuid5(uuid.NAMESPACE_DNS,
                          "plk110-fixture-%s-%d" % (e["name"], pos))
        arr[off + 16:off + 32] = uniq.bytes_le
        struct.pack_into("<QQQ", arr, off + 32, first, last, int(e["attr"]))
        nm = e["name"].encode("utf-16-le")
        arr[off + 56:off + 56 + len(nm)] = nm
        info[e["name"]] = {
            "pos": pos, "type": bytes(arr[off:off + 16]),
            "attr": int(e["attr"]), "first": first, "last": last,
            "entry": bytes(arr[off:off + GPT_ESIZE]),
        }
    return bytes(arr), info


def make_header(my_lba, alt_lba, entries_lba, entries_crc, disk_guid,
                last_usable, count):
    h = bytearray(SECTOR)
    h[0:8] = b"EFI PART"
    struct.pack_into("<I", h, 8, 0x00010000)
    struct.pack_into("<I", h, 12, 92)
    struct.pack_into("<QQ", h, 24, my_lba, alt_lba)
    struct.pack_into("<QQ", h, 40, FIRST_USABLE, last_usable)
    h[56:72] = disk_guid.bytes_le
    struct.pack_into("<Q", h, 72, entries_lba)
    struct.pack_into("<II", h, 80, count, GPT_ESIZE)
    struct.pack_into("<I", h, 88, entries_crc)
    hcrc = crc32(bytes(h[:92]))
    struct.pack_into("<I", h, 16, hcrc)
    return bytes(h)


def fake_boot_header(is_init_boot):
    hdr = bytearray(1584)
    hdr[0:8] = b"ANDROID!"
    if is_init_boot:
        struct.pack_into("<II", hdr, 8, 0, 0x00100000)
    else:
        struct.pack_into("<II", hdr, 8, 0x01000000, 0)
    struct.pack_into("<I", hdr, 16, 0x220001ac)
    struct.pack_into("<I", hdr, 20, 1584)
    struct.pack_into("<I", hdr, 40, 4)
    return bytes(hdr)


def write_disk(path, entries_meta, count, disk_index, boot_magic=True):
    spans, total, alt, bak_ent_lba, last_usable, nbytes = layout_for(
        entries_meta, count)
    entries, info = build_entries_array(entries_meta, spans, count)
    ecrc = crc32(entries)
    dguid = uuid.uuid5(uuid.NAMESPACE_DNS, "plk110-disk-%d" % disk_index)
    main_h = make_header(1, alt, MAIN_ENTRIES_LBA, ecrc, dguid, last_usable,
                         count)
    bak_h = make_header(alt, 1, bak_ent_lba, ecrc, dguid, last_usable, count)
    with open(path, "wb") as f:
        f.truncate(total * SECTOR)
        mbr = bytearray(512)
        mbr[510:512] = b"\x55\xaa"
        f.seek(0)
        f.write(mbr)
        f.seek(SECTOR)
        f.write(main_h)
        f.seek(MAIN_ENTRIES_LBA * SECTOR)
        f.write(entries)
        f.seek(bak_ent_lba * SECTOR)
        f.write(entries)
        f.seek(alt * SECTOR)
        f.write(bak_h)
        if boot_magic:
            for nm in ("boot_a", "boot_b", "init_boot_a", "init_boot_b"):
                if nm in info:
                    is_init = nm.startswith("init_boot")
                    f.seek(info[nm]["first"] * SECTOR)
                    f.write(fake_boot_header(is_init))
    return info


def parse_gpt(path):
    with open(path, "rb") as f:
        f.seek(SECTOR)
        main = f.read(SECTOR)
        assert main[:8] == b"EFI PART"
        hsize = struct.unpack_from("<I", main, 12)[0]
        zeroed = bytearray(main[:hsize])
        zeroed[16:20] = b"\0\0\0\0"
        assert crc32(zeroed) == struct.unpack_from("<I", main, 16)[0], "main hdr crc"
        alt = struct.unpack_from("<Q", main, 32)[0]
        ent_lba = struct.unpack_from("<Q", main, 72)[0]
        count, esize = struct.unpack_from("<II", main, 80)
        nbytes = count * esize
        f.seek(ent_lba * SECTOR)
        ent = f.read(nbytes)
        assert crc32(ent) == struct.unpack_from("<I", main, 88)[0], "main ent crc"
        f.seek(alt * SECTOR)
        bak = f.read(SECTOR)
        assert bak[:8] == b"EFI PART"
        zeroed = bytearray(bak[:hsize])
        zeroed[16:20] = b"\0\0\0\0"
        assert crc32(zeroed) == struct.unpack_from("<I", bak, 16)[0], "bak hdr crc"
        bent_lba = struct.unpack_from("<Q", bak, 72)[0]
        f.seek(bent_lba * SECTOR)
        bent = f.read(nbytes)
        assert crc32(bent) == struct.unpack_from("<I", bak, 88)[0], "bak ent crc"
        assert ent == bent, "primary/backup entries equal"
    out = {}
    for i in range(count):
        e = ent[i * esize:(i + 1) * esize]
        if e[:16] == b"\0" * 16:
            continue
        name = e[56:128].decode("utf-16-le").split("\0")[0]
        out[name] = {
            "type": bytes(e[:16]),
            "attr": struct.unpack_from("<Q", e, 48)[0],
            "first": struct.unpack_from("<Q", e, 32)[0],
            "last": struct.unpack_from("<Q", e, 40)[0],
            "pos": i,
            "entry": bytes(e),
        }
    meta = {
        "main_hdr": bytes(main[:hsize]), "bak_hdr": bytes(bak[:hsize]),
        "entries": bytes(ent), "ent_lba": ent_lba,
        "bak_ent_lba": bent_lba, "alt": alt, "count": count,
        "esize": esize, "nbytes": nbytes,
    }
    return out, meta


def rewrite_gpt(path, mutate):
    with open(path, "r+b") as f:
        f.seek(SECTOR)
        main_h = bytearray(f.read(SECTOR))
        alt = struct.unpack_from("<Q", main_h, 32)[0]
        ent_lba = struct.unpack_from("<Q", main_h, 72)[0]
        count, esize = struct.unpack_from("<II", main_h, 80)
        nbytes = count * esize
        f.seek(alt * SECTOR)
        bak_h = bytearray(f.read(SECTOR))
        bent_lba = struct.unpack_from("<Q", bak_h, 72)[0]
        f.seek(ent_lba * SECTOR)
        ents = bytearray(f.read(nbytes))
        mutate(ents)
        ecrc = crc32(bytes(ents))
        struct.pack_into("<I", main_h, 88, ecrc)
        struct.pack_into("<I", bak_h, 88, ecrc)
        for h in (main_h, bak_h):
            struct.pack_into("<I", h, 16, 0)
            hsize = struct.unpack_from("<I", h, 12)[0]
            struct.pack_into("<I", h, 16, crc32(bytes(h[:hsize])))
        f.seek(SECTOR)
        f.write(main_h)
        f.seek(ent_lba * SECTOR)
        f.write(ents)
        f.seek(bent_lba * SECTOR)
        f.write(ents)
        f.seek(alt * SECTOR)
        f.write(bak_h)


def entry_pos(ents, name):
    for pos in range(len(ents) // GPT_ESIZE):
        off = pos * GPT_ESIZE
        nm = ents[off + 56:off + 128].decode("utf-16-le").split("\0")[0]
        if nm == name:
            return pos, off
    raise KeyError(name)


def write_text(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def make_sysroot(base, slot="a", boot_lun=1):
    root = os.path.join(base, "sysroot")
    os.makedirs(os.path.join(root, "dev"), exist_ok=True)
    os.makedirs(os.path.join(root, "proc"), exist_ok=True)
    write_text(os.path.join(root, "proc", "bootconfig"),
               'androidboot.slot_suffix = "_%s"\n' % slot)
    write_text(os.path.join(root, "proc", "cmdline"),
               "console=ttynull androidboot.slot_suffix=_%s\n" % slot)
    attr_path = os.path.join(
        root, "sys", "devices", "platform", "soc", "1d84000.ufshc",
        "attributes", "boot_lun_enabled")
    write_text(attr_path, "0x%08x\n" % boot_lun)
    meta = json.load(open(META_PATH))
    for idx, dev in enumerate(sorted(meta)):
        write_disk(os.path.join(root, "dev", dev), meta[dev]["entries"],
                   meta[dev]["count"], idx, boot_magic=True)
    return root, attr_path


def set_boot_slot_files(root, slot):
    write_text(os.path.join(root, "proc", "bootconfig"),
               'androidboot.slot_suffix = "_%s"\n' % slot)
    write_text(os.path.join(root, "proc", "cmdline"),
               "console=ttynull androidboot.slot_suffix=_%s\n" % slot)


def file_meta_hash(path):
    st = os.stat(path)
    h = hashlib.sha256()
    h.update(str(st.st_size).encode())
    chunk = 262144
    with open(path, "rb") as f:
        h.update(f.read(chunk))
        if st.st_size > chunk:
            f.seek(max(chunk, st.st_size - chunk))
            h.update(f.read(chunk))
    return h.hexdigest()


def disk_snapshot(root):
    snap = {}
    devdir = os.path.join(root, "dev")
    for name in sorted(os.listdir(devdir)):
        p = os.path.join(devdir, name)
        if os.path.isfile(p):
            snap[name] = file_meta_hash(p)
    return snap


def read_region(path, off, length):
    with open(path, "rb") as f:
        f.seek(off)
        return f.read(length)


def read_part(path, parsed_meta_or_out, name, length=None):
    entry = parsed_meta_or_out[name]
    size = (entry["last"] - entry["first"] + 1) * SECTOR
    if length is not None:
        size = length
    return read_region(path, entry["first"] * SECTOR, size)


def pair_lists():
    meta = json.load(open(META_PATH))
    allp = {}
    for dev in meta:
        for e in meta[dev]["entries"]:
            allp[e["name"]] = (dev, e)
    updated = [b for b in AB_LIST
               if b not in UFS_EXCLUDED and
               b + "_a" in allp and b + "_b" in allp]
    allpairs = sorted({n[:-2] for n in allp
                       if n.endswith("_a") and n[:-1] + "b" in allp})
    untouched = [b for b in allpairs if b not in updated]
    return updated, untouched, allp


def bootlun_val(attr_path):
    return int(open(attr_path).read().strip(), 0)


def run_binary(cmd, root, attr_path, extra=None):
    args = list(cmd) + ["--sysroot", root, "--delay", "0", "--no-reboot",
                        "--no-fb", "--boot-lun-file", attr_path]
    if extra:
        args += extra
    return subprocess.run(args, capture_output=True, text=True)


def check_switch(log, root, from_slot, to_slot, orig_info, orig_meta,
                 changed_names=None):
    """Verify GPT state after switching from_slot -> to_slot relative to
    the current on-disk state (orig_info/orig_meta parsed before switch)."""
    updated, untouched, allp = pair_lists()
    cur = {}
    cur_meta = {}
    for dev in ALL_DISKS:
        cur[dev], cur_meta[dev] = parse_gpt(os.path.join(root, "dev", dev))
    for base in updated:
        dev = allp[base + "_a"][0]
        pa = orig_info[dev][base + "_a"]
        pb = orig_info[dev][base + "_b"]
        ca = cur[dev][base + "_a"]
        cb = cur[dev][base + "_b"]
        act = "a" if pa["attr"] & (AB_ACTIVE << 48) else "b"
        assert act == from_slot, (base, act, from_slot)
        ta = "a" if to_slot == "a" else "b"
        t = ca if ta == "a" else cb
        o = cb if ta == "a" else ca
        ot = pa if from_slot == "a" else pb
        oo = pb if from_slot == "a" else pa
        assert ((t["attr"] >> 48) & 0xff) == 0x3f, (base, hex(t["attr"]))
        assert (o["attr"] & (AB_ACTIVE << 48)) == 0, (base, hex(o["attr"]))
        assert t["type"] == ot["type"], (base, "target type not active_guid")
        assert o["type"] == oo["type"], (base, "other type not inactive_guid")
        slot_mask = 0xff << 48
        assert (o["attr"] & ~slot_mask) == (ot["attr"] & ~slot_mask), base
        assert (t["attr"] & ~slot_mask) == (oo["attr"] & ~slot_mask), base
        assert o["first"] == ot["first"] and o["last"] == ot["last"], base
        assert t["first"] == oo["first"] and t["last"] == oo["last"], base
    touched = {b + suf for b in updated for suf in ("_a", "_b")}
    # Byte-for-byte: only the type GUID (0..15) and slot byte (54) of the
    # 40 in-list pairs may change inside partition entries; GPU entries are
    # otherwise identical.
    for dev in cur:
        for name, rec in orig_info[dev].items():
            if name in touched:
                continue
            assert cur[dev][name]["entry"] == rec["entry"], (
                dev, name, "untouched entry changed")
        om = orig_meta[dev]
        nm = cur_meta[dev]
        allowed_hdr = {16, 17, 18, 19, 88, 89, 90, 91}
        for key in ("main_hdr", "bak_hdr"):
            a, b = om[key], nm[key]
            assert len(a) == len(b) == 92
            changed = {i for i in range(len(a)) if a[i] != b[i]}
            assert changed <= allowed_hdr, (dev, key, sorted(changed))
        a, b = om["entries"], nm["entries"]
        assert len(a) == len(b) == om["nbytes"]
        for pos in range(om["count"]):
            off = pos * om["esize"]
            ea = a[off:off + om["esize"]]
            eb = b[off:off + om["esize"]]
            if ea[:16] == b"\0" * 16:
                assert ea == eb, (dev, pos, "empty entry changed")
                continue
            name = ea[56:128].decode("utf-16-le").split("\0")[0]
            if name in touched:
                changed = {i for i in range(len(ea)) if ea[i] != eb[i]}
                assert changed <= set(range(16)) | {AB_FLAG_OFF}, (
                    dev, name, sorted(changed))
                assert changed, (dev, name, "touched entry unchanged")
            else:
                assert ea == eb, (dev, name, "entry changed")
    return cur


def backup_expected(root, orig_meta, orig_info):
    out = {}
    devdir = os.path.join(root, "dev")
    for dev, meta in orig_meta.items():
        path = os.path.join(devdir, dev)
        size = os.stat(path).st_size
        head_len = meta["ent_lba"] * SECTOR + meta["nbytes"]
        tail_off = meta["bak_ent_lba"] * SECTOR
        out[dev + "-head.bin"] = read_region(path, 0, head_len)
        out[dev + "-tail.bin"] = read_region(path, tail_off, size - tail_off)
    sda = os.path.join(devdir, "sda")
    out["misc.bin"] = read_part(sda, orig_info["sda"], "misc")
    return out


def check_backup(root, expected, current_slot, target_slot):
    bdir = os.path.join(root, "slot-backup")
    assert os.path.isdir(bdir), "backup dir missing"
    for name, data in expected.items():
        p = os.path.join(bdir, name)
        assert os.path.isfile(p), "backup missing: %s" % name
        got = open(p, "rb").read()
        assert got == data, "backup mismatch: %s" % name
    man = open(os.path.join(bdir, "manifest.txt")).read()
    assert "current_slot=%s" % current_slot in man, man
    assert "target_slot=%s" % target_slot in man, man
    assert "disk=sde " in man and "misc " in man, man


def test_toggle_and_back(binary, tmp, label):
    updated, untouched, allp = pair_lists()
    root, attr = make_sysroot(os.path.join(tmp, "toggle"))
    orig = {dev: parse_gpt(os.path.join(root, "dev", dev))[0]
            for dev in ALL_DISKS}
    orig_meta = {dev: parse_gpt(os.path.join(root, "dev", dev))[1]
                 for dev in ALL_DISKS}
    exp_backup = backup_expected(root, orig_meta, orig)

    r = run_binary(binary, root, attr)
    assert r.returncode == 0, (label, r.returncode, r.stdout, r.stderr)
    assert "ERROR" not in r.stdout, r.stdout
    assert "current slot: a" in r.stdout
    assert "target slot: b" in r.stdout
    assert "target boot_b: size=100663296 ANDROID! v4" in r.stdout
    assert "target init_boot_b: size=8388608 ANDROID! v4" in r.stdout
    assert "backup:" in r.stdout
    assert "disk active slot verified: before=a after=b" in r.stdout
    assert "slot switch verified: a -> b" in r.stdout
    assert "RESULT: OK" in r.stdout
    assert bootlun_val(attr) == 2
    check_backup(root, exp_backup, "a", "b")
    check_switch(r.stdout, root, "a", "b", orig, orig_meta)
    # 32-entry LUNs have 3 padding sectors between the backup entry array
    # and the backup header; the writer must leave them untouched.
    for dev, meta in orig_meta.items():
        if meta["count"] == 32:
            pad_off = (meta["alt"] - 3) * SECTOR
            pad = read_region(os.path.join(root, "dev", dev), pad_off,
                              3 * SECTOR)
            assert pad == b"\0" * (3 * SECTOR), (dev, "backup padding changed")

    # Boot metadata now says slot B; run toggle again, expect B -> A.
    set_boot_slot_files(root, "b")
    before_b = {dev: parse_gpt(os.path.join(root, "dev", dev))[0]
                for dev in ALL_DISKS}
    before_b_meta = {dev: parse_gpt(os.path.join(root, "dev", dev))[1]
                     for dev in ALL_DISKS}
    r2 = run_binary(binary, root, attr)
    assert r2.returncode == 0, (label, "second", r2.returncode, r2.stdout, r2.stderr)
    assert "slot switch verified: b -> a" in r2.stdout, r2.stdout
    assert bootlun_val(attr) == 1
    check_switch(r2.stdout, root, "b", "a", before_b, before_b_meta)

    for dev in orig:
        for name, rec in orig[dev].items():
            cur = parse_gpt(os.path.join(root, "dev", dev))[0][name]
            if name in {b + suf for b in updated for suf in ("_a", "_b")}:
                assert cur["type"] == rec["type"], (dev, name, "type roundtrip")
            else:
                assert cur == rec, (dev, name, "untouched roundtrip")
    print("PASS %s: toggle a->b->a (%d pairs, %d untouched pairs, "
          "byte-diff + backup verified)" %
          (label, len(updated), len(untouched)))


def test_real_geometry(binary, tmp, label):
    """PLK110 real geometry: sda/sdb/sdc/sdd/sdf 32 entries with backup
    entries at alt_lba - 4 (3 padding sectors); sde 128 entries."""
    meta = json.load(open(META_PATH))
    expected = {"sda": 32, "sdb": 32, "sdc": 32, "sdd": 32, "sde": 128,
                "sdf": 32}
    root, attr = make_sysroot(os.path.join(tmp, "geometry"))
    for dev, count in expected.items():
        assert meta[dev]["count"] == count, (dev, meta[dev]["count"])
        _, m = parse_gpt(os.path.join(root, "dev", dev))
        assert m["count"] == count, (dev, m["count"])
        assert m["ent_lba"] == 2, (dev, m["ent_lba"])
        assert m["bak_ent_lba"] == m["alt"] - 4, (
            dev, m["bak_ent_lba"], m["alt"])
    r = run_binary(binary, root, attr, ["--dry-run"])
    assert r.returncode == 0, (label, r.returncode, r.stdout, r.stderr)
    assert "sda: 1 pairs updated" in r.stdout, r.stdout
    assert "sde: 39 pairs updated" in r.stdout, r.stdout
    assert "40 in-list pairs on 2 disk(s)" in r.stdout, r.stdout
    print("PASS %s: mixed 32/128-entry real PLK110 GPT geometry accepted "
          "(32-entry backup entries at alt-4)" % label)


def test_dry_run(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "dry"))
    orig = {dev: parse_gpt(os.path.join(root, "dev", dev))[0]
            for dev in ALL_DISKS}
    orig_meta = {dev: parse_gpt(os.path.join(root, "dev", dev))[1]
                 for dev in ALL_DISKS}
    exp_backup = backup_expected(root, orig_meta, orig)
    before = disk_snapshot(root)
    attr_before = open(attr).read()
    r = run_binary(binary, root, attr, ["--dry-run"])
    assert r.returncode == 0, (label, r.returncode, r.stdout, r.stderr)
    assert "dry-run" in r.stdout
    assert "RESULT: DRY-RUN OK" in r.stdout, r.stdout
    assert "dry-run: no GPT/UFS writes performed; no reboot" in r.stdout, (
        r.stdout)
    assert "Rebooting" not in r.stdout, r.stdout
    assert "plan: sda pair " in r.stdout and "plan: sde pair " in r.stdout, (
        r.stdout)
    assert "plan: UFS boot_lun_enabled 1 (slot a) -> 2 (slot b)" in r.stdout, (
        r.stdout)
    check_backup(root, exp_backup, "a", "b")
    assert disk_snapshot(root) == before, "dry-run modified disks"
    assert open(attr).read() == attr_before, "dry-run modified boot LUN"
    assert bootlun_val(attr) == 1
    print("PASS %s: dry-run logs plan+backup, leaves GPT/BLU untouched, "
          "no reboot" % label)


def test_dry_run_blu_validation_failure(binary, tmp, label):
    cases = [
        ("mismatch", "0x00000002\n", "state inconsistent"),
        ("invalid", "0xZZ\n", "invalid boot_lun_enabled"),
    ]
    for name, text, expected in cases:
        root, attr = make_sysroot(os.path.join(tmp, "dryfail-" + name))
        write_text(attr, text)
        orig = {dev: parse_gpt(os.path.join(root, "dev", dev))[0]
                for dev in ALL_DISKS}
        orig_meta = {dev: parse_gpt(os.path.join(root, "dev", dev))[1]
                     for dev in ALL_DISKS}
        exp_backup = backup_expected(root, orig_meta, orig)
        before = disk_snapshot(root)
        attr_before = open(attr).read()
        r = run_binary(binary, root, attr, ["--dry-run"])
        assert r.returncode != 0, (
            label, name, "dry-run validation failure returned 0",
            r.stdout)
        assert "RESULT: DRY-RUN VALIDATION FAILED" in r.stdout, r.stdout
        assert "RESULT: DRY-RUN OK" not in r.stdout, r.stdout
        assert ("dry-run: validation failed; no GPT/UFS writes performed; "
                "no reboot") in r.stdout, r.stdout
        assert "preflight failed; dry-run validation failed" in r.stdout, (
            r.stdout)
        assert expected in r.stdout, (label, name, expected, r.stdout)
        assert "Rebooting" not in r.stdout, r.stdout
        assert "slot switch verified" not in r.stdout, r.stdout
        check_backup(root, exp_backup, "a", "b")
        assert disk_snapshot(root) == before, (
            label, name, "dry-run validation failure modified disks")
        assert open(attr).read() == attr_before, (
            label, name, "dry-run validation failure modified boot LUN")
    print("PASS %s: dry-run BLU mismatch/invalid -> VALIDATION FAILED, "
          "zero writes, no reboot" % label)


def check_dryrun_validation_failure(cmd, tmp, tag, label):
    cases = [
        ("mismatch", "0x00000002\n", "state inconsistent"),
        ("invalid", "0xZZ\n", "invalid boot_lun_enabled"),
    ]
    for name, text, expected in cases:
        root, attr = make_sysroot(os.path.join(tmp, tag + "-" + name))
        write_text(attr, text)
        orig = {dev: parse_gpt(os.path.join(root, "dev", dev))[0]
                for dev in ALL_DISKS}
        orig_meta = {dev: parse_gpt(os.path.join(root, "dev", dev))[1]
                     for dev in ALL_DISKS}
        exp_backup = backup_expected(root, orig_meta, orig)
        before = disk_snapshot(root)
        attr_before = open(attr).read()
        r = run_binary(list(cmd), root, attr)
        assert r.returncode != 0, (
            label, tag, name, "dry-run validation failure returned 0",
            r.stdout)
        assert "image mode: DRY-RUN (write-disabled)" in r.stdout, r.stdout
        assert "RESULT: DRY-RUN VALIDATION FAILED" in r.stdout, r.stdout
        assert "RESULT: DRY-RUN OK" not in r.stdout, r.stdout
        assert ("dry-run: validation failed; no GPT/UFS writes performed; "
                "no reboot") in r.stdout, r.stdout
        assert "preflight failed; dry-run validation failed" in r.stdout, (
            r.stdout)
        assert expected in r.stdout, (label, tag, name, expected, r.stdout)
        assert "Rebooting" not in r.stdout, r.stdout
        assert "slot switch verified" not in r.stdout, r.stdout
        check_backup(root, exp_backup, "a", "b")
        assert disk_snapshot(root) == before, (
            label, tag, name, "dry-run validation failure modified disks")
        assert open(attr).read() == attr_before, (
            label, tag, name, "dry-run validation failure modified boot LUN")


def test_corrupt_gpt(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "corrupt"))
    sde = os.path.join(root, "dev", "sde")
    with open(sde, "r+b") as f:
        f.seek(MAIN_ENTRIES_LBA * SECTOR + 32)
        b = f.read(1)
        f.seek(MAIN_ENTRIES_LBA * SECTOR + 32)
        f.write(bytes([b[0] ^ 0xff]))
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "ERROR" in r.stdout, r.stdout
    assert disk_snapshot(root) == before, "corrupt GPT modified"
    assert bootlun_val(attr) == 1
    print("PASS %s: corrupt entries CRC refused, unchanged" % label)


def test_wrong_magic(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "magic"))
    sda = os.path.join(root, "dev", "sda")
    with open(sda, "r+b") as f:
        f.seek(SECTOR)
        f.write(b"BAD PART")
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "magic missing/corrupt" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: wrong GPT magic refused, unchanged" % label)


def test_truncated_disk(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "trunc"))
    sde = os.path.join(root, "dev", "sde")
    with open(sde, "r+b") as f:
        f.truncate(os.path.getsize(sde) - 100 * SECTOR)
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "not last sector" in r.stdout or "ERROR" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: truncated GPT disk refused, unchanged" % label)


def test_backup_mismatch(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "bakmismatch"))
    sde = os.path.join(root, "dev", "sde")
    _, meta = parse_gpt(sde)
    with open(sde, "r+b") as f:
        f.seek(meta["alt"] * SECTOR)
        bak_h = bytearray(f.read(SECTOR))
        f.seek(meta["bak_ent_lba"] * SECTOR)
        bent = bytearray(f.read(meta["nbytes"]))
        bent[10] ^= 0xff  # change a type byte in the backup entries only
        ecrc = crc32(bytes(bent))
        struct.pack_into("<I", bak_h, 88, ecrc)
        hsize = struct.unpack_from("<I", bak_h, 12)[0]
        struct.pack_into("<I", bak_h, 16, 0)
        struct.pack_into("<I", bak_h, 16, crc32(bytes(bak_h[:hsize])))
        f.seek(meta["bak_ent_lba"] * SECTOR)
        f.write(bent)
        f.seek(meta["alt"] * SECTOR)
        f.write(bak_h)
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "primary and backup GPT entry arrays differ" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: valid-but-divergent primary/backup GPT refused" % label)


def test_both_inactive(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "inactive"))
    sde = os.path.join(root, "dev", "sde")

    def mut(ents):
        for nm in ("modem_a", "modem_b"):
            _, off = entry_pos(ents, nm)
            attr_val = struct.unpack_from("<Q", ents, off + 48)[0]
            attr_val &= ~(AB_ACTIVE << 48)
            struct.pack_into("<Q", ents, off + 48, attr_val)
    rewrite_gpt(sde, mut)
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "both/neither active" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: pair with both inactive refused, unchanged" % label)


def test_missing_target_boot(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "noboot"))
    sde = os.path.join(root, "dev", "sde")
    parsed = parse_gpt(sde)[0]
    first_b = parsed["boot_b"]["first"]
    with open(sde, "r+b") as f:
        f.seek(first_b * SECTOR)
        f.write(b"\0" * 8)
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "no ANDROID! magic" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: target boot image magic missing refused, unchanged" % label)


def test_target_invalid_header(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "badver"))
    sde = os.path.join(root, "dev", "sde")
    parsed = parse_gpt(sde)[0]
    off = parsed["boot_b"]["first"] * SECTOR + 40
    with open(sde, "r+b") as f:
        f.seek(off)
        f.write(struct.pack("<I", 2))
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "unsupported boot header" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: target boot header_version=2 refused, unchanged" % label)


def test_target_init_boot_invalid(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "badinit"))
    sde = os.path.join(root, "dev", "sde")
    parsed = parse_gpt(sde)[0]
    off = parsed["init_boot_b"]["first"] * SECTOR
    with open(sde, "r+b") as f:
        f.seek(off)
        f.write(b"NOTANDR!")
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "init_boot_b has no ANDROID! magic" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: invalid target init_boot_b refused, unchanged" % label)


def test_target_size_mismatch(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "badsize"))
    sde = os.path.join(root, "dev", "sde")

    def mut(ents):
        _, off = entry_pos(ents, "boot_b")
        last = struct.unpack_from("<Q", ents, off + 40)[0]
        struct.pack_into("<Q", ents, off + 40, last - 1)
    rewrite_gpt(sde, mut)
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "boot_b size" in r.stdout and "expected" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: target boot_b wrong size refused, unchanged" % label)


def test_unbootable_target(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "unboot"))
    sde = os.path.join(root, "dev", "sde")

    def mut(ents):
        _, off = entry_pos(ents, "boot_b")
        attr_val = struct.unpack_from("<Q", ents, off + 48)[0]
        attr_val |= 0x80 << 48
        struct.pack_into("<Q", ents, off + 48, attr_val)
    rewrite_gpt(sde, mut)
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "marked unbootable; refusing" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: unbootable target refused (loop guard), unchanged" % label)


def test_slot_mismatch(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "mismatch"))
    set_boot_slot_files(root, "b")
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr)
    assert r.returncode != 0, (label, r.stdout)
    assert "!= GPT active slot" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: booted/GPT slot mismatch refused, unchanged" % label)


def test_same_target_noop(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "noop"))
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr, ["--target", "a"])
    assert r.returncode == 0, (label, r.stdout)
    assert "nothing to do" in r.stdout, r.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: explicit target already active is a no-op" % label)


def test_stale_bootconfig_after_switch(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "stale"))
    r = run_binary(binary, root, attr)
    assert r.returncode == 0, (label, r.stdout)
    # Bootconfig still says slot A while GPT now says B: must refuse, not
    # toggle back blindly (loop protection).
    before = disk_snapshot(root)
    r2 = run_binary(binary, root, attr)
    assert r2.returncode != 0, (label, r2.stdout)
    assert "!= GPT active slot" in r2.stdout, r2.stdout
    assert disk_snapshot(root) == before
    print("PASS %s: stale booted slot vs GPT mismatch refused, unchanged" % label)


def test_boot_lun_failure_rollback(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "lunfail"))
    before = disk_snapshot(root)
    bad_lun_file = os.path.join(root, "no-such-dir", "bootlun")
    r = run_binary(binary, root, attr, ["--boot-lun-file", bad_lun_file])
    assert r.returncode != 0, (label, r.stdout)
    assert "rolling back GPT metadata" in r.stdout, r.stdout
    assert "original GPT tables restored and verified" in r.stdout, r.stdout
    # Target set failed and reverting to the old boot LUN also fails on this
    # path: outcome must be CRITICAL/no reboot rather than claiming unchanged.
    assert "CRITICAL: UFS boot LUN revert to 1 failed; boot LUN state is uncertain" in r.stdout, r.stdout
    assert "CRITICAL: rollback incomplete or GPT/BLU state uncertain; NOT rebooting" in r.stdout, r.stdout
    assert "RESULT: REFUSED" not in r.stdout, r.stdout
    assert "Rebooting" not in r.stdout, r.stdout
    assert disk_snapshot(root) == before, "rollback did not restore disks"
    assert bootlun_val(attr) == 1
    print("PASS %s: boot LUN failure rolls back GPT; failed LUN revert is "
          "CRITICAL/no-reboot" % label)


def test_readback_failure_rollback(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "rbfail"))
    before = disk_snapshot(root)
    r = run_binary(binary, root, attr, ["--simulate-readback-fail"])
    assert r.returncode != 0, (label, r.stdout)
    assert "simulating read-back failure" in r.stdout, r.stdout
    assert "original GPT tables restored and verified" in r.stdout, r.stdout
    assert "RESULT: REFUSED" in r.stdout, r.stdout
    assert disk_snapshot(root) == before, "readback rollback failed"
    assert bootlun_val(attr) == 1
    print("PASS %s: read-back failure rolls back GPT exactly" % label)


LZ4_LEGACY_MAGIC = b"\x02\x21\x4c\x18"


def lz4_executable():
    return os.environ.get("LZ4") or shutil.which("lz4") or "lz4"


def run_lz4_decode(data):
    return subprocess.run([lz4_executable(), "-dc"], input=data,
                          capture_output=True)


def lz4_legacy_decompress(ramdisk):
    assert ramdisk[:4] == LZ4_LEGACY_MAGIC, (
        "expected LZ4 legacy first4 02214c18, got %s"
        % ramdisk[:4].hex())
    proc = run_lz4_decode(ramdisk)
    assert proc.returncode == 0, (
        "lz4 -dc failed rc=%d: %s"
        % (proc.returncode, proc.stderr.decode(errors="replace")))
    return proc.stdout


def lz4_legacy_compress(data, tmp, name="ramdisk.cpio"):
    src = os.path.join(tmp, name)
    dst = src + ".lz4"
    with open(src, "wb") as f:
        f.write(data)
    proc = subprocess.run([lz4_executable(), "-q", "-f", "-l", "-12",
                           "--favor-decSpeed", src, dst],
                          capture_output=True, text=True)
    assert proc.returncode == 0, proc.stderr
    with open(dst, "rb") as f:
        out = f.read()
    assert out[:4] == LZ4_LEGACY_MAGIC, out[:4].hex()
    return out


def gzip_bytes(data):
    buf = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=buf, mtime=0,
                       compresslevel=9) as gz:
        gz.write(data)
    return buf.getvalue()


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


def build_newc(entries):
    blob = bytearray()
    for ino, e in enumerate(entries, start=1):
        name, mode, data = e[:3]
        rdevmajor = e[3] if len(e) > 3 else 0
        rdevminor = e[4] if len(e) > 4 else 0
        blob += newc_entry(name, mode, data, ino=ino,
                           rdevmajor=rdevmajor, rdevminor=rdevminor)
    blob += newc_entry("TRAILER!!!", 0, b"", ino=0)
    return bytes(blob)


def parse_newc_layers(data):
    layers = []
    pos = 0
    while pos < len(data):
        if data[pos:pos + 6] != b"070701":
            if not data[pos:].strip(b"\0"):
                break
            raise AssertionError("bad cpio magic at %d" % pos)
        out = {}
        i = pos
        while i + 110 <= len(data):
            if data[i:i + 6] != b"070701":
                raise AssertionError("bad cpio magic at %d" % i)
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
            out[name] = (mode, payload, rdevmajor, rdevminor)
            i = (data_start + size + 3) & ~3
            if name == "TRAILER!!!":
                break
        else:
            raise AssertionError("unterminated cpio layer at %d" % pos)
        layers.append(out)
        pos = i
    return layers


def parse_newc(cpio):
    layers = parse_newc_layers(cpio)
    assert len(layers) == 1, "expected one cpio layer, got %d" % len(layers)
    return layers[0]


def synthetic_vendor_ramdisk(tmp):
    entries = [
        ("dev", 0o040755, b""),
        ("first_stage_ramdisk", 0o040755, b""),
        ("first_stage_ramdisk/fstab.qcom", 0o100644, b"vendor\n"),
        ("lib", 0o040755, b""),
        ("lib/modules", 0o040755, b""),
        ("lib/modules/vendor.ko", 0o100644, b"VENDOR-MODULE"),
    ]
    return lz4_legacy_compress(build_newc(entries), tmp,
                               "vendor-ramdisk-stream.cpio")


def test_lz4_concat_layers(ramdisk, cpio, tmp, label):
    """Kernel unlz4 must decode vendor_ramdisk00 (LZ4 legacy) immediately
    followed by this LZ4 legacy recovery ramdisk; a gzip second segment must
    fail so the M70/M76/M82 black-screen regression stays caught."""
    assert ramdisk[:4] == LZ4_LEGACY_MAGIC, ramdisk[:4].hex()
    own_layers = parse_newc_layers(cpio)
    assert len(own_layers) == 1 and "init" in own_layers[0], label
    vendor = synthetic_vendor_ramdisk(tmp)
    combined = vendor + ramdisk
    decoded = lz4_legacy_decompress(combined)
    layers = parse_newc_layers(decoded)
    assert len(layers) == 2, ("%s: expected 2 concatenated cpio layers, "
                              "got %d" % (label, len(layers)))
    assert "first_stage_ramdisk/fstab.qcom" in layers[0], label
    assert "lib/modules/vendor.ko" in layers[0], label
    assert "init" not in layers[0], label
    assert "init" in layers[1], label
    for d in ("dev", "proc", "sys"):
        assert d in layers[1], "%s: missing %s in second layer" % (label, d)
    for node, rmaj, rmin in (("dev/console", 5, 1), ("dev/kmsg", 1, 11),
                             ("dev/null", 1, 3)):
        mode, data, major, minor = layers[1][node]
        assert (mode & 0o170000) == 0o020000, (label, node, oct(mode))
        assert (major, minor) == (rmaj, rmin), (label, node, major, minor)
        assert data == b"", (label, node)

    # Negative regression: the old gzip ramdisk as second segment must stop
    # the legacy LZ4 decoder after the vendor layer, never yielding our init.
    gz = gzip_bytes(cpio)
    assert gz[:4] == b"\x1f\x8b\x08\x00", gz[:4].hex()
    proc = run_lz4_decode(vendor + gz)
    assert proc.returncode != 0, (
        "%s: lz4 silently decoded a gzip second segment" % label)
    bad_layers = parse_newc_layers(proc.stdout)
    assert len(bad_layers) == 1, (label, len(bad_layers))
    assert "first_stage_ramdisk/fstab.qcom" in bad_layers[0], label
    assert "init" not in bad_layers[0], label
    print("PASS %s: LZ4 legacy concatenation with vendor ramdisk decodes both "
          "cpio layers; gzip second segment rejected" % label)


def elf_is_static_aarch64(data):
    if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        return False
    e_machine = struct.unpack_from("<H", data, 18)[0]
    if e_machine != 183:  # EM_AARCH64
        return False
    e_phoff = struct.unpack_from("<Q", data, 32)[0]
    e_phentsize = struct.unpack_from("<H", data, 54)[0]
    e_phnum = struct.unpack_from("<H", data, 56)[0]
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        p_type = struct.unpack_from("<I", data, off)[0]
        if p_type == 3:  # PT_INTERP
            return False
    return True


PARTITION_SIZE = 104857600
AVB_PARTITION_NAME = "recovery"


def verify_avb_footer(img, image_path, tmp, avbtool=None):
    assert len(img) == PARTITION_SIZE, (
        "image must be exactly %d bytes, got %d" % (PARTITION_SIZE, len(img)))
    magic, fver_major, fver_minor, orig_size, vbmeta_offset, vbmeta_size = \
        struct.unpack_from(">4s2L3Q", img, len(img) - 64)
    assert magic == b"AVBf", "AVBf footer missing at partition end"
    assert (fver_major, fver_minor) == (1, 0), (fver_major, fver_minor)
    assert orig_size % 4096 == 0, orig_size
    assert vbmeta_offset == orig_size, (vbmeta_offset, orig_size)
    assert vbmeta_size > 0, vbmeta_size
    assert vbmeta_offset + vbmeta_size <= len(img) - 64
    vh = img[vbmeta_offset:vbmeta_offset + 256]
    assert vh[:4] == b"AVB0", "vbmeta header magic missing"
    (_rmaj, _rmin, auth_size, aux_size, alg_type) = \
        struct.unpack_from(">2L2QL", vh, 4)
    assert alg_type == 0, "vbmeta algorithm must be NONE, got %d" % alg_type
    (_hoff, hash_size, _soff, sig_size, _pkoff, pk_size, _pkmoff,
     _pkmsize) = struct.unpack_from(">8Q", vh, 32)
    desc_off, desc_size = struct.unpack_from(">2Q", vh, 96)
    assert auth_size == 0, auth_size
    assert hash_size == 0 and sig_size == 0, (hash_size, sig_size)
    assert pk_size == 0, pk_size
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
            assert name == AVB_PARTITION_NAME, name
            assert dflags == 0, dflags
            calc = hashlib.sha256(salt + img[:dsize]).digest()
            assert calc == digest, "AVB hash digest mismatch"
            hash_descs += 1
        p += 16 + nbytes
    assert p == desc_end, (p, desc_end)
    assert hash_descs == 1, hash_descs

    if avbtool is None:
        avbtool = shutil.which("avbtool")
    if not avbtool:
        return
    avbdir = os.path.join(tmp, "avb-" + os.path.basename(image_path))
    os.makedirs(avbdir, exist_ok=True)
    link = os.path.join(avbdir, AVB_PARTITION_NAME + ".img")
    if os.path.lexists(link):
        os.unlink(link)
    os.symlink(os.path.abspath(image_path), link)
    r = subprocess.run([avbtool, "verify_image", "--image", link],
                       capture_output=True, text=True)
    assert r.returncode == 0, (
        "avbtool verify_image failed for %s: %s%s"
        % (image_path, r.stdout, r.stderr))
    assert "Successfully verified footer and NONE vbmeta struct" in r.stdout, (
        r.stdout + r.stderr)
    assert "Successfully verified sha256 hash" in r.stdout, (
        r.stdout + r.stderr)


def verify_image_and_extract(image_path, tmp, avbtool=None):
    img = open(image_path, "rb").read()
    assert img[:8] == b"ANDROID!", "image magic"
    ksize, rsize = struct.unpack_from("<II", img, 8)
    os_version, header_size, = struct.unpack_from("<II", img, 16)
    header_version = struct.unpack_from("<I", img, 40)[0]
    sig_size = struct.unpack_from("<I", img, 1580)[0]
    assert ksize == 0, "kernel_size must be 0, got %d" % ksize
    assert header_version == 4, header_version
    assert header_size == 1584, header_size
    assert os_version == 0xc75d263c, hex(os_version)
    assert sig_size == 0
    assert len(img) <= 100 * 1024 * 1024, "image exceeds 100MiB"
    assert len(img) % 4096 == 0, "image not page aligned"
    verify_avb_footer(img, image_path, tmp, avbtool)
    ramdisk = img[SECTOR:SECTOR + rsize]
    assert ramdisk[:4] == LZ4_LEGACY_MAGIC, (
        "ramdisk is not LZ4 legacy: %s" % ramdisk[:4].hex())
    cpio = lz4_legacy_decompress(ramdisk)
    files = parse_newc(cpio)
    test_lz4_concat_layers(ramdisk, cpio, tmp, image_path)
    assert "init" in files, "init missing from initramfs"
    mode, init_bytes, _rmaj, _rmin = files["init"]
    assert (mode & 0o777) == 0o755, oct(mode)
    assert elf_is_static_aarch64(init_bytes), "init is not static aarch64"
    assert b"=== /init early entry" in init_bytes, (
        "init lacks the early /init entry diagnostic")
    for d in ("dev", "proc", "sys"):
        assert d in files, "missing directory %s" % d
    for node, rmaj, rmin in (("dev/console", 5, 1), ("dev/kmsg", 1, 11),
                             ("dev/null", 1, 3)):
        assert node in files, "missing static device node %s" % node
        mode, data, major, minor = files[node]
        assert (mode & 0o170000) == 0o020000, (node, oct(mode))
        assert (major, minor) == (rmaj, rmin), (node, major, minor)
        assert data == b"", node
    init_path = os.path.join(tmp, "init-" + os.path.basename(image_path))
    open(init_path, "wb").write(init_bytes)
    os.chmod(init_path, 0o755)
    sha = hashlib.sha256(img).hexdigest()
    return init_path, rsize, len(img), sha


def test_image(image_path, tmp, qemu_cmd, avbtool=None):
    init_path, rsize, total, sha = verify_image_and_extract(
        image_path, tmp, avbtool)
    # Run the init unpacked from the image on a fresh fixture.
    root, attr = make_sysroot(os.path.join(tmp, "image-run"))
    orig = {dev: parse_gpt(os.path.join(root, "dev", dev))[0]
            for dev in ALL_DISKS}
    orig_meta = {dev: parse_gpt(os.path.join(root, "dev", dev))[1]
                 for dev in ALL_DISKS}
    r = run_binary(list(qemu_cmd) + [init_path], root, attr)
    assert r.returncode == 0, (r.returncode, r.stdout, r.stderr)
    assert "image mode: WRITE-ENABLED" in r.stdout, r.stdout
    assert "slot switch verified: a -> b" in r.stdout, r.stdout
    check_switch(r.stdout, root, "a", "b", orig, orig_meta)
    print("PASS image: header v4 kernel_size=0 ramdisk=%d total=%d "
          "sha256=%s; write image init toggle ok" %
          (rsize, total, sha))


def test_early_diagnostics(binary, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "early-diag"))
    logpath = os.path.join(root, "early.log")
    r = run_binary(binary, root, attr,
                   ["--dry-run", "--persist-log-file", logpath])
    assert r.returncode == 0, (
        "%s: early diagnostics run failed rc=%d:\n%s"
        % (label, r.returncode, r.stdout + r.stderr))
    for needle in ("=== /init early entry: pid=",
                   "early: kernel ",
                   "stage: mounting proc/sysfs/devtmpfs",
                   "mounts: skipped (sysroot ",
                   "stage: opening console/tty/kmsg/pmsg outputs",
                   "log outputs:",
                   "fb0: skipped",
                   "tunables: delay=",
                   "stage: persistent log init (logwait=",
                   "stage: scanning block devices",
                   "stage: disks scanned (",
                   "stage: active slot detected from GPT",
                   "stage: validating target slot ",
                   "stage: building switch plan",
                   "stage: UFS boot LUN preflight",
                   "stage: metadata backup"):
        assert needle in r.stdout, (
            "%s: missing early diagnostic %r in stdout:\n%s"
            % (label, needle, r.stdout[-2000:]))
    text = open(logpath).read()
    assert "=== /init early entry: pid=" in text, (
        "%s: early /init entry line was not flushed to the persistent log:\n%s"
        % (label, text[:1600]))
    assert "log outputs:" in text and "tunables:" in text, (
        "%s: pre-SSD diagnostic lines missing from persistent log:\n%s"
        % (label, text[:1600]))
    assert text.index("=== /init early entry") < text.index(
        "=== slot-switch run start"), (
        "%s: early log ordering wrong:\n%s" % (label, text[:1600]))
    for line in text.splitlines():
        if line:
            assert re.match(r"^\[\d+\.\d{3}\] ", line), (
                "%s: early persistent log line lacks timestamp: %r"
                % (label, line))
    print("PASS %s: early /init marker, stage logs, mount/fb/log-fd status and "
          "pre-SSD backlog flush verified" % label)


def test_dryrun_binary(binary_cmd, tmp, label):
    root, attr = make_sysroot(os.path.join(tmp, "dryrun-binary"))
    orig = {dev: parse_gpt(os.path.join(root, "dev", dev))[0]
            for dev in ALL_DISKS}
    orig_meta = {dev: parse_gpt(os.path.join(root, "dev", dev))[1]
                 for dev in ALL_DISKS}
    exp_backup = backup_expected(root, orig_meta, orig)
    before = disk_snapshot(root)
    attr_before = open(attr).read()
    r = run_binary(list(binary_cmd), root, attr)
    assert r.returncode == 0, (label, r.returncode, r.stdout, r.stderr)
    assert "image mode: DRY-RUN (write-disabled)" in r.stdout, r.stdout
    assert "RESULT: DRY-RUN OK" in r.stdout, r.stdout
    assert "dry-run: no GPT/UFS writes performed; no reboot" in r.stdout, (
        r.stdout)
    assert "Rebooting" not in r.stdout, r.stdout
    assert "slot switch verified" not in r.stdout, r.stdout
    assert disk_snapshot(root) == before, "dry-run binary modified disks"
    assert open(attr).read() == attr_before, "dry-run binary modified boot LUN"
    assert bootlun_val(attr) == 1
    check_backup(root, exp_backup, "a", "b")
    check_dryrun_validation_failure(list(binary_cmd), tmp, "dryrun-binary",
                                    label)
    print("PASS %s: dry-run-only binary refuses writes, does not reboot, "
          "rejects inconsistent BLU in dry-run" % label)


def test_dryrun_image(image_path, tmp, qemu_cmd, avbtool=None):
    label = "dryrun-image"
    init_path, rsize, total, sha = verify_image_and_extract(
        image_path, tmp, avbtool)
    root, attr = make_sysroot(os.path.join(tmp, "dryrun-image-run"))
    orig = {dev: parse_gpt(os.path.join(root, "dev", dev))[0]
            for dev in ALL_DISKS}
    orig_meta = {dev: parse_gpt(os.path.join(root, "dev", dev))[1]
                 for dev in ALL_DISKS}
    exp_backup = backup_expected(root, orig_meta, orig)
    before = disk_snapshot(root)
    attr_before = open(attr).read()
    r = run_binary(list(qemu_cmd) + [init_path], root, attr)
    assert r.returncode == 0, (r.returncode, r.stdout, r.stderr)
    assert "image mode: DRY-RUN (write-disabled)" in r.stdout, r.stdout
    assert "RESULT: DRY-RUN OK" in r.stdout, r.stdout
    assert "dry-run: no GPT/UFS writes performed; no reboot" in r.stdout, (
        r.stdout)
    assert "Rebooting" not in r.stdout, r.stdout
    assert "slot switch verified" not in r.stdout, r.stdout
    assert disk_snapshot(root) == before, "dry-run image modified disks"
    assert open(attr).read() == attr_before, "dry-run image modified boot LUN"
    assert bootlun_val(attr) == 1
    check_backup(root, exp_backup, "a", "b")
    check_dryrun_validation_failure(list(qemu_cmd) + [init_path], tmp,
                                    "dryrun-image", label)
    print("PASS dry-run image: header v4 kernel_size=0 ramdisk=%d total=%d "
          "sha256=%s; init logs plan+backup without writes/reboot and "
          "rejects inconsistent BLU in dry-run" %
          (rsize, total, sha))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", help="native host test binary")
    ap.add_argument("--arm64", help="static aarch64 write-enabled binary")
    ap.add_argument("--dryrun-binary", help="write-disabled dry-run binary")
    ap.add_argument("--qemu", default="qemu-aarch64-static")
    ap.add_argument("--image", help="write-enabled recovery image to verify")
    ap.add_argument("--dryrun-image", help="dry-run recovery image to verify")
    ap.add_argument("--avbtool",
                    help="avbtool path for external verify_image check "
                         "(default: avbtool in PATH if present)")
    args = ap.parse_args()
    if not any([args.host, args.arm64, args.dryrun_binary, args.image,
                args.dryrun_image]):
        ap.error("provide --host, --arm64, --dryrun-binary, --image and/or "
                 "--dryrun-image")
    tmp = tempfile.mkdtemp(prefix="slot-switch-test-",
                           dir=os.environ.get("TMPDIR"))
    try:
        tests = [
            test_toggle_and_back,
            test_real_geometry,
            test_dry_run,
            test_dry_run_blu_validation_failure,
            test_corrupt_gpt,
            test_wrong_magic,
            test_truncated_disk,
            test_backup_mismatch,
            test_both_inactive,
            test_missing_target_boot,
            test_target_invalid_header,
            test_target_init_boot_invalid,
            test_target_size_mismatch,
            test_unbootable_target,
            test_slot_mismatch,
            test_same_target_noop,
            test_stale_bootconfig_after_switch,
            test_boot_lun_failure_rollback,
            test_readback_failure_rollback,
            test_early_diagnostics,
        ]
        if args.qemu and shutil.which(args.qemu):
            qemu_cmd = [args.qemu]
        elif platform.machine().lower() in ("aarch64", "arm64"):
            qemu_cmd = []
        else:
            qemu_cmd = [args.qemu]
        if args.host:
            for fn in tests:
                fn([args.host], tmp, "host")
        if args.arm64:
            for fn in tests:
                fn(qemu_cmd + [args.arm64], tmp, "arm64")
        if args.dryrun_binary:
            test_dryrun_binary(qemu_cmd + [args.dryrun_binary], tmp,
                               "dryrun-binary")
        if args.image:
            test_image(args.image, tmp, qemu_cmd, args.avbtool)
        if args.dryrun_image:
            test_dryrun_image(args.dryrun_image, tmp, qemu_cmd, args.avbtool)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
