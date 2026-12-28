#!/usr/bin/env python3
"""Replay the slot switch against read-only GPT dumps from a real PLK110.

Uses the real primary GPT headers/entries and the real backup GPT entries and
headers (including the actual backup header partition_entry_lba, which is
alt_lba - 4 for the 32-entry LUNs sda/sdb/sdc/sdd/sdf and for 128-entry sde).
Captures are read-only 8-sector dumps (32 KiB head and 32 KiB tail) per LUN:

  <dumps>/sda-head.bin  # first 8 * 4096 bytes (MBR + primary header + entries)
  <dumps>/sda-tail.bin  # last  8 * 4096 bytes (backup entries/padding/header)
  ... sdb, sdc, sdd, sde, sdf

The script reconstructs sparse disks with the real total size (alt_lba + 1
sectors), injects only synthetic ANDROID! v4 headers at boot/init_boot start
LBA (the partition data itself is not part of the GPT dump), runs the compiled
slot-switch init against a fake sysroot, and verifies A->B->A switching, real
geometry acceptance, backup files, untouched entries, and CRC transitions.
No device or real block device is touched.
"""
import argparse
import os
import shutil
import struct
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import run_tests as t  # noqa: E402

SECTOR = 4096
DUMP_SECTORS = 8


def read_file(path):
    with open(path, "rb") as f:
        return f.read()


def build_real_sysroot(base, dumps_dir):
    root = os.path.join(base, "root")
    os.makedirs(os.path.join(root, "dev"), exist_ok=True)
    os.makedirs(os.path.join(root, "proc"), exist_ok=True)
    t.write_text(os.path.join(root, "proc", "bootconfig"),
                 'androidboot.slot_suffix = "_a"\n')
    t.write_text(os.path.join(root, "proc", "cmdline"),
                 "console=ttynull androidboot.slot_suffix=_a\n")
    attr_path = os.path.join(
        root, "sys", "devices", "platform", "soc", "1d84000.ufshc",
        "attributes", "boot_lun_enabled")
    t.write_text(attr_path, "0x00000001\n")

    found = []
    for dev in ("sda", "sdb", "sdc", "sdd", "sde", "sdf"):
        hp = os.path.join(dumps_dir, dev + "-head.bin")
        tp = os.path.join(dumps_dir, dev + "-tail.bin")
        if not os.path.isfile(hp) or not os.path.isfile(tp):
            if dev in ("sda", "sdb", "sdc", "sdd", "sde"):
                raise SystemExit("missing dump for %s in %s" %
                                 (dev, dumps_dir))
            continue
        head = read_file(hp)
        tail = read_file(tp)
        if len(head) < 2 * SECTOR or len(tail) < SECTOR:
            raise SystemExit("%s: dump too short" % dev)
        if head[510:512] != b"\x55\xaa":
            raise SystemExit("%s: protective MBR signature missing" % dev)
        mh = head[SECTOR:2 * SECTOR]
        if mh[:8] != b"EFI PART":
            raise SystemExit("%s: primary GPT header missing" % dev)
        my, alt = struct.unpack_from("<QQ", mh, 24)
        ent_lba = struct.unpack_from("<Q", mh, 72)[0]
        count, esize = struct.unpack_from("<II", mh, 80)
        ecrc = struct.unpack_from("<I", mh, 88)[0]
        if my != 1:
            raise SystemExit("%s: primary my_lba != 1" % dev)
        total_sectors = alt + 1
        nbytes = count * esize
        entries = head[ent_lba * SECTOR:ent_lba * SECTOR + nbytes]
        if len(entries) != nbytes or t.crc32(entries) != ecrc:
            raise SystemExit("%s: primary entries missing/CRC mismatch" % dev)
        bh = tail[-SECTOR:]
        if bh[:8] != b"EFI PART":
            raise SystemExit("%s: backup GPT header missing" % dev)
        bmy, balt = struct.unpack_from("<QQ", bh, 24)
        bent_lba = struct.unpack_from("<Q", bh, 72)[0]
        bcount, besize = struct.unpack_from("<II", bh, 80)
        becrc = struct.unpack_from("<I", bh, 88)[0]
        if bmy != alt or balt != 1 or bcount != count or besize != esize:
            raise SystemExit("%s: backup header link/geometry mismatch" % dev)
        if bent_lba < 2 or bent_lba + (nbytes + SECTOR - 1) // SECTOR > alt:
            raise SystemExit("%s: backup entries outside GPT area" % dev)
        tail_first_lba = total_sectors - DUMP_SECTORS
        boff = (bent_lba - tail_first_lba) * SECTOR
        if boff < 0 or boff + nbytes > len(tail) - SECTOR:
            raise SystemExit("%s: backup entries not inside tail dump" % dev)
        bent = tail[boff:boff + nbytes]
        if t.crc32(bent) != becrc:
            raise SystemExit("%s: backup entries CRC mismatch" % dev)
        if bent != entries:
            raise SystemExit("%s: backup entries differ from primary" % dev)

        path = os.path.join(root, "dev", dev)
        with open(path, "wb") as f:
            f.truncate(total_sectors * SECTOR)
            f.seek(0)
            f.write(head)
            f.seek(tail_first_lba * SECTOR)
            f.write(tail)
        parsed, _ = t.parse_gpt(path)
        if dev == "sde":
            with open(path, "r+b") as f:
                for nm in ("boot_a", "boot_b"):
                    f.seek(parsed[nm]["first"] * SECTOR)
                    f.write(t.fake_boot_header(False))
                for nm in ("init_boot_a", "init_boot_b"):
                    f.seek(parsed[nm]["first"] * SECTOR)
                    f.write(t.fake_boot_header(True))
        found.append((dev, count, alt, bent_lba))
    print("real dumps parsed:", ", ".join(
        "%s(count=%d,alt=%d,bak_ent=%d)" % x for x in found))
    return root, attr_path, found


def run_cmd(binary, qemu, args):
    cmd = ([qemu] if qemu else []) + [binary] + args
    return subprocess.run(cmd, capture_output=True, text=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dumps", required=True,
                    help="directory with <dev>-head.bin/<dev>-tail.bin dumps")
    ap.add_argument("--binary", required=True,
                    help="slot-switch binary (host or static aarch64)")
    ap.add_argument("--qemu", default=None, help="qemu binary prefix")
    args = ap.parse_args()

    tmp = tempfile.mkdtemp(prefix="replay-real-gpt-",
                           dir=os.environ.get("TMPDIR"))
    try:
        root, attr, found = build_real_sysroot(tmp, args.dumps)
        counts = {dev: count for dev, count, _, _ in found}
        for dev in ("sda", "sdb", "sdc", "sdd", "sdf"):
            if dev in counts:
                assert counts[dev] == 32, (dev, counts[dev])
        assert counts["sde"] == 128, counts["sde"]
        for dev, count, alt, bent in found:
            assert bent == alt - 4, (dev, bent, alt)

        orig = {dev: t.parse_gpt(os.path.join(root, "dev", dev))[0]
                for dev, _, _, _ in found}
        orig_meta = {dev: t.parse_gpt(os.path.join(root, "dev", dev))[1]
                     for dev, _, _, _ in found}
        exp_backup = t.backup_expected(root, orig_meta, orig)
        padding_before = {}
        for dev, meta in orig_meta.items():
            if meta["count"] == 32:
                off = (meta["alt"] - 3) * SECTOR
                padding_before[dev] = t.read_region(
                    os.path.join(root, "dev", dev), off, 3 * SECTOR)

        base_args = ["--sysroot", root, "--delay", "0", "--no-reboot",
                     "--no-fb", "--boot-lun-file", attr]
        r = run_cmd(args.binary, args.qemu, base_args)
        if r.returncode != 0:
            print(r.stdout)
            print(r.stderr, file=sys.stderr)
            raise SystemExit("A->B failed with rc=%d" % r.returncode)
        for needle in ("sda: 1 pairs updated", "sde: 39 pairs updated",
                       "40 in-list pairs on 2 disk(s)",
                       "GPT write verified on 2 disk(s)",
                       "slot switch verified: a -> b", "RESULT: OK"):
            if needle not in r.stdout:
                print(r.stdout)
                raise SystemExit("missing log: %s" % needle)
        assert t.bootlun_val(attr) == 2
        t.check_backup(root, exp_backup, "a", "b")
        t.check_switch(r.stdout, root, "a", "b", orig, orig_meta)
        for dev, pad in padding_before.items():
            off = (orig_meta[dev]["alt"] - 3) * SECTOR
            assert t.read_region(os.path.join(root, "dev", dev), off,
                                 3 * SECTOR) == pad, (dev, "padding changed")

        t.set_boot_slot_files(root, "b")
        before_b = {dev: t.parse_gpt(os.path.join(root, "dev", dev))[0]
                    for dev, _, _, _ in found}
        before_b_meta = {dev: t.parse_gpt(os.path.join(root, "dev", dev))[1]
                         for dev, _, _, _ in found}
        r2 = run_cmd(args.binary, args.qemu, base_args)
        if r2.returncode != 0:
            print(r2.stdout)
            print(r2.stderr, file=sys.stderr)
            raise SystemExit("B->A failed with rc=%d" % r2.returncode)
        if "slot switch verified: b -> a" not in r2.stdout:
            print(r2.stdout)
            raise SystemExit("missing B->A verification log")
        assert t.bootlun_val(attr) == 1
        t.check_switch(r2.stdout, root, "b", "a", before_b, before_b_meta)

        after = {dev: t.parse_gpt(os.path.join(root, "dev", dev))[0]
                 for dev, _, _, _ in found}
        updated, _untouched, allp = t.pair_lists()
        for base in updated:
            dev = allp[base + "_a"][0]
            for suf in ("_a", "_b"):
                assert after[dev][base + suf]["type"] == \
                    orig[dev][base + suf]["type"], (dev, base + suf)
        print("REAL_GPT_REPLAY_PASS (exit codes 0/0, real backup geometry, "
              "backup/GPT byte checks, padding untouched)")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
