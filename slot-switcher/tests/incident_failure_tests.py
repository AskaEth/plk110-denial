#!/usr/bin/env python3
"""Failure-injection regression tests for the PLK110 slot-switch init.

Covers the real-device failure modes collected in incident M72:
  * GPT active slot vs UFS boot_lun_enabled mismatch must refuse before any
    GPT/BLU write and must never announce a reboot.
  * boot_lun_enabled sysfs parsing of hex variants (0x00000001, 0X1, decimal,
    whitespace) and rejection of invalid values before writes.
  * SG_IO UFS attribute write/readback failure paths (real ioctl error on a
    fake bsg node, plus the test hooks for target/revert failure and
    readback mismatch) -> GPT rollback + halt without reboot on uncertainty.
  * dry-run image mode performs zero GPT/BLU writes and never reboots.
  * persistent SSD (PARTNAME=denial) logging scan, append, and parser
    fallbacks, plus explicit --persist-log-file test hook.
  * real-PLK110 geometry replay stays passing (uses --dumps if given,
    otherwise synthesizes dumps from plk110_gpt_metadata.json).

Reuses fixture/check helpers from run_tests.py. All artifacts are written to
TMPDIR; no device or block device is touched.
"""
import argparse
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import run_tests as t  # noqa: E402

REPLAY = os.path.join(HERE, "replay_real_gpt.py")
NO_REBOOT = "NOT rebooting"


def tail(text, limit=1600):
    text = text or ""
    return text[-limit:]


def assert_clean_no_reboot(r, label, context):
    out = r.stdout
    assert "Rebooting..." not in out, (
        "%s[%s]: failure path announced reboot:\n%s"
        % (label, context, tail(out)))
    assert "reboot syscall" not in out, (
        "%s[%s]: failure path attempted reboot syscall:\n%s"
        % (label, context, tail(out)))
    assert "NOT rebooting" in out, (
        "%s[%s]: expected explicit NOT rebooting halt log; core interface "
        "not yet updated?\n%s" % (label, context, tail(out)))


def sroot(tmp, name):
    return t.make_sysroot(os.path.join(tmp, name))


def test_blu_gpt_mismatch_never_reboots(cmd, tmp, label):
    # GPT active boot_a (slot a) requires BLU=1; BLU says 2 (slot b).
    root, attr = sroot(tmp, "mismatch-a-vs-b")
    t.write_text(attr, "0x00000002\n")
    before = t.disk_snapshot(root)
    attr_before = open(attr).read()
    r = t.run_binary(cmd, root, attr)
    assert r.returncode != 0, (
        "%s[mismatch a/b]: inconsistent GPT/BLU was accepted rc=0:\n%s"
        % (label, tail(r.stdout)))
    assert "state inconsistent" in r.stdout or "preflight failed" in r.stdout, (
        "%s[mismatch a/b]: no pre-state inconsistency refusal logged; "
        "core preflight interface missing?\n%s" % (label, tail(r.stdout)))
    assert_clean_no_reboot(r, label, "mismatch a/b")
    assert "slot switch verified" not in r.stdout, tail(r.stdout)
    assert "GPT write verified" not in r.stdout, tail(r.stdout)
    assert t.disk_snapshot(root) == before, (
        "%s[mismatch a/b]: GPT disks modified despite BLU mismatch" % label)
    assert open(attr).read() == attr_before, (
        "%s[mismatch a/b]: boot LUN file modified despite mismatch" % label)
    assert not os.path.exists(os.path.join(root, "slot-backup")), (
        "%s[mismatch a/b]: metadata backup written before preflight" % label)

    # Legit switch a->b, then force BLU back to 1 while GPT says slot b.
    root2, attr2 = sroot(tmp, "mismatch-b-vs-a")
    r0 = t.run_binary(cmd, root2, attr2)
    assert r0.returncode == 0, (
        "%s[mismatch b/a setup]: a->b switch failed rc=%d:\n%s"
        % (label, r0.returncode, tail(r0.stdout)))
    t.set_boot_slot_files(root2, "b")
    t.write_text(attr2, "0x00000001\n")
    before2 = t.disk_snapshot(root2)
    attr2_before = open(attr2).read()
    r2 = t.run_binary(cmd, root2, attr2)
    assert r2.returncode != 0, (
        "%s[mismatch b/a]: inconsistent GPT/BLU accepted rc=0:\n%s"
        % (label, tail(r2.stdout)))
    assert "state inconsistent" in r2.stdout or "preflight failed" in r2.stdout, (
        "%s[mismatch b/a]: no inconsistency refusal; core preflight missing?\n%s"
        % (label, tail(r2.stdout)))
    assert_clean_no_reboot(r2, label, "mismatch b/a")
    assert "slot switch verified" not in r2.stdout, tail(r2.stdout)
    assert t.disk_snapshot(root2) == before2, (
        "%s[mismatch b/a]: GPT disks modified despite BLU mismatch" % label)
    assert open(attr2).read() == attr2_before, (
        "%s[mismatch b/a]: boot LUN file modified despite mismatch" % label)
    print("PASS %s: GPT active slot vs UFS boot_lun_enabled mismatch refused "
          "before writes, never reboots (both directions)" % label)


def test_sysfs_boot_lun_hex_parsing(cmd, tmp, label):
    valid = [
        ("0x00000001\n", True),
        ("0X00000001\n", False),
        ("0x1\n", False),
        ("1\n", False),
        ("00000001\n", False),
        ("  0x00000001  \r\n", False),
        ("\t0x00000001\t\n", False),
    ]
    for i, (text, full_switch) in enumerate(valid):
        root, attr = sroot(tmp, "hexok-%d" % i)
        t.write_text(attr, text)
        before = t.disk_snapshot(root)
        raw_before = open(attr, "rb").read()
        extra = [] if full_switch else ["--dry-run"]
        r = t.run_binary(cmd, root, attr, extra)
        assert r.returncode == 0, (
            "%s[hex=%r]: valid sysfs value rejected rc=%d:\n%s"
            % (label, text, r.returncode, tail(r.stdout + r.stderr)))
        assert "UFS boot_lun_enabled before (sysfs): 1" in r.stdout, (
            "%s[hex=%r]: sysfs pre-read/parse log missing; new core "
            "interface not present?\n%s" % (label, text, tail(r.stdout)))
        if full_switch:
            assert "slot switch verified: a -> b" in r.stdout, tail(r.stdout)
            assert t.bootlun_val(attr) == 2
        else:
            assert "RESULT: DRY-RUN OK" in r.stdout, (
                "%s[hex=%r]: dry-run result log missing; core interface "
                "not yet updated?\n%s" % (label, text, tail(r.stdout)))
            assert "UFS boot_lun_enabled before (sysfs): 1" in r.stdout, (
                tail(r.stdout))
            assert "Rebooting" not in r.stdout, tail(r.stdout)
            assert t.disk_snapshot(root) == before, (
                "%s[hex=%r]: dry-run modified disks" % (label, text))
            assert open(attr, "rb").read() == raw_before, (
                "%s[hex=%r]: dry-run modified boot LUN file" % (label, text))

    invalid = [
        "0xZZ\n",
        "nothex\n",
        "\n",
        "   \n",
        "-1\n",
        "0x1 trailing\n",
        "0x10000000000000000\n",
        "1 2\n",
    ]
    for i, text in enumerate(invalid):
        root, attr = sroot(tmp, "hexbad-%d" % i)
        t.write_text(attr, text)
        before = t.disk_snapshot(root)
        raw_before = open(attr, "rb").read()
        r = t.run_binary(cmd, root, attr)
        assert r.returncode != 0, (
            "%s[hex=%r]: invalid sysfs value accepted rc=0:\n%s"
            % (label, text, tail(r.stdout)))
        assert "invalid boot_lun_enabled" in r.stdout, (
            "%s[hex=%r]: invalid sysfs value not explicitly rejected; "
            "new parser interface not present?\n%s"
            % (label, text, tail(r.stdout)))
        assert "preflight failed" in r.stdout, (
            "%s[hex=%r]: parse failure did not abort preflight:\n%s"
            % (label, text, tail(r.stdout)))
        assert_clean_no_reboot(r, label, "hex=%r" % text)
        assert t.disk_snapshot(root) == before, (
            "%s[hex=%r]: invalid sysfs value still allowed GPT writes"
            % (label, text))
        assert open(attr, "rb").read() == raw_before, (
            "%s[hex=%r]: invalid sysfs value was overwritten" % (label, text))
        assert not os.path.exists(os.path.join(root, "slot-backup")), (
            "%s[hex=%r]: backup written before parse refusal" % (label, text))
    print("PASS %s: boot_lun_enabled hex/decimal/whitespace variants parsed, "
          "%d invalid forms refused before writes" % (label, len(invalid)))


def test_sg_io_blu_error_paths(cmd, tmp, label):
    # Real SG_IO ioctl failure: fake bsg node in sysroot without --boot-lun-file.
    root, attr = sroot(tmp, "sg-io-enotty")
    fake_bsg = os.path.join(root, "dev", "bsg", "ufs-bsg0")
    os.makedirs(os.path.dirname(fake_bsg), exist_ok=True)
    open(fake_bsg, "wb").close()
    before = t.disk_snapshot(root)
    args = list(cmd) + ["--sysroot", root, "--delay", "0", "--no-reboot",
                        "--no-fb"]
    r = subprocess.run(args, capture_output=True, text=True)
    assert r.returncode != 0, (
        "%s[sg-io]: fake bsg ioctl failure accepted rc=0:\n%s"
        % (label, tail(r.stdout)))
    assert "UFS BSG READ_ATTR ioctl failed" in r.stdout, (
        "%s[sg-io]: SG_IO ioctl failure not logged via new BSG read path; "
        "core interface not yet updated?\n%s" % (label, tail(r.stdout)))
    assert "preflight failed" in r.stdout, tail(r.stdout)
    assert "GPT write verified" not in r.stdout, (
        "%s[sg-io]: GPT written after SG_IO preflight failure:\n%s"
        % (label, tail(r.stdout)))
    assert_clean_no_reboot(r, label, "sg-io")
    assert t.disk_snapshot(root) == before, (
        "%s[sg-io]: GPT modified after SG_IO preflight failure" % label)
    assert t.bootlun_val(attr) == 1
    assert not os.path.exists(os.path.join(root, "slot-backup")), (
        "%s[sg-io]: backup written before SG_IO preflight refusal" % label)

    # Target BLU write fails once; revert succeeds -> GPT+BLU restored, halt.
    root1, attr1 = sroot(tmp, "sg-write-fail")
    before1 = t.disk_snapshot(root1)
    r1 = t.run_binary(cmd, root1, attr1, ["--simulate-boot-lun-fail", "1"])
    assert "unknown/incomplete option" not in (r1.stdout + r1.stderr), (
        "%s[blu-write-fail]: core lacks --simulate-boot-lun-fail hook; "
        "new core interface not present\n%s" % (label, tail(r1.stdout + r1.stderr)))
    assert r1.returncode != 0, (
        "%s[blu-write-fail]: failed BLU switch returned rc=0:\n%s"
        % (label, tail(r1.stdout)))
    assert "simulating UFS boot LUN write failure" in r1.stdout, tail(r1.stdout)
    assert "ERROR: setting UFS boot LUN 2 failed" in r1.stdout, tail(r1.stdout)
    assert "original GPT tables restored and verified" in r1.stdout, tail(r1.stdout)
    assert "UFS boot LUN reverted to 1 (slot a)" in r1.stdout, tail(r1.stdout)
    assert "consistency rollback" in r1.stdout, tail(r1.stdout)
    assert "boot-lun-file=1 (expected 1 slot a)" in r1.stdout, tail(r1.stdout)
    assert "RESULT: REFUSED" in r1.stdout and "RESULT: OK" not in r1.stdout, (
        tail(r1.stdout))
    assert_clean_no_reboot(r1, label, "blu-write-fail")
    assert t.disk_snapshot(root1) == before1, (
        "%s[blu-write-fail]: rollback did not restore disks" % label)
    assert t.bootlun_val(attr1) == 1

    # BLU write succeeds but read-back reports a mismatch (simulated SG_IO
    # readback failure); revert also fails readback -> CRITICAL halt.
    root2, attr2 = sroot(tmp, "sg-readback-fail")
    before2 = t.disk_snapshot(root2)
    r2 = t.run_binary(cmd, root2, attr2,
                      ["--simulate-boot-lun-readback-fail"])
    assert "unknown/incomplete option" not in (r2.stdout + r2.stderr), (
        "%s[blu-readback-fail]: core lacks "
        "--simulate-boot-lun-readback-fail hook; core not updated\n%s"
        % (label, tail(r2.stdout + r2.stderr)))
    assert r2.returncode != 0, tail(r2.stdout)
    assert "simulating UFS boot LUN readback failure" in r2.stdout, tail(r2.stdout)
    assert "original GPT tables restored and verified" in r2.stdout, tail(r2.stdout)
    assert "CRITICAL: UFS boot LUN revert to 1 failed; boot LUN state is uncertain" in r2.stdout, tail(r2.stdout)
    assert "CRITICAL: rollback incomplete or GPT/BLU state uncertain; NOT rebooting" in r2.stdout, tail(r2.stdout)
    assert_clean_no_reboot(r2, label, "blu-readback-fail")
    assert t.disk_snapshot(root2) == before2, (
        "%s[blu-readback-fail]: rollback did not restore disks" % label)
    assert t.bootlun_val(attr2) == 1
    print("PASS %s: SG_IO ioctl error refused pre-write; BLU write/readback "
          "failure rolls back GPT+BLU and halts CRITICAL without reboot" % label)


def test_rollback_failure_all_blu_writes_fail(cmd, tmp, label):
    root, attr = sroot(tmp, "blu-all-fail")
    before = t.disk_snapshot(root)
    r = t.run_binary(cmd, root, attr, ["--simulate-boot-lun-fail", "2"])
    assert "unknown/incomplete option" not in (r.stdout + r.stderr), (
        "%s: core lacks --simulate-boot-lun-fail hook; core not updated\n%s"
        % (label, tail(r.stdout + r.stderr)))
    assert r.returncode != 0, tail(r.stdout)
    assert "simulating UFS boot LUN write failure (target=2)" in r.stdout, tail(r.stdout)
    assert "simulating UFS boot LUN write failure (target=1)" in r.stdout, tail(r.stdout)
    assert "original GPT tables restored and verified" in r.stdout, tail(r.stdout)
    assert "CRITICAL: UFS boot LUN revert to 1 failed; boot LUN state is uncertain" in r.stdout, tail(r.stdout)
    assert "CRITICAL: rollback incomplete or GPT/BLU state uncertain; NOT rebooting" in r.stdout, tail(r.stdout)
    assert "RESULT: REFUSED before=" not in r.stdout, (
        "%s: rollback failure claimed verified revert:\n%s"
        % (label, tail(r.stdout)))
    assert_clean_no_reboot(r, label, "all-blu-fail")
    assert t.disk_snapshot(root) == before, (
        "%s: GPT rollback failed after BLU uncertainty" % label)
    assert t.bootlun_val(attr) == 1
    print("PASS %s: BLU target+revert failure restores GPT and halts CRITICAL "
          "without reboot" % label)


def test_dry_run_image_zero_writes(cmd, tmp, label):
    root, attr = sroot(tmp, "dryrun-image")
    t.set_boot_slot_files(root, "a")
    before = t.disk_snapshot(root)
    attr_before = open(attr).read()
    r = t.run_binary(cmd, root, attr)
    assert r.returncode == 0, (
        "%s: dry-run image returned rc=%d:\n%s"
        % (label, r.returncode, tail(r.stdout + r.stderr)))
    assert "image mode: DRY-RUN (write-disabled)" in r.stdout, (
        "%s: dry-run image mode banner missing; core interface not yet "
        "updated?\n%s" % (label, tail(r.stdout)))
    assert "RESULT: DRY-RUN OK" in r.stdout, (
        "%s: dry-run result missing; core interface not yet updated?\n%s"
        % (label, tail(r.stdout)))
    assert "dry-run: no GPT/UFS writes performed; no reboot" in r.stdout, (
        tail(r.stdout))
    assert "slot switch verified" not in r.stdout, tail(r.stdout)
    assert "GPT write verified" not in r.stdout, tail(r.stdout)
    assert "Rebooting" not in r.stdout, tail(r.stdout)
    assert t.disk_snapshot(root) == before, (
        "%s: dry-run image modified GPT disks" % label)
    assert open(attr).read() == attr_before, (
        "%s: dry-run image modified UFS boot LUN file" % label)

    # Explicit --dry-run on the dry-run image must also stay write-free.
    r2 = t.run_binary(cmd, root, attr, ["--dry-run"])
    assert r2.returncode == 0, tail(r2.stdout + r2.stderr)
    assert "RESULT: DRY-RUN OK" in r2.stdout, tail(r2.stdout)
    assert "Rebooting" not in r2.stdout, tail(r2.stdout)
    assert t.disk_snapshot(root) == before, (
        "%s: explicit dry-run on dry-run image modified GPT" % label)
    assert open(attr).read() == attr_before, (
        "%s: explicit dry-run on dry-run image modified boot LUN" % label)
    print("PASS %s: dry-run image performs zero GPT/BLU writes, no reboot" % label)


def test_dry_run_flag_zero_writes(cmd, tmp, label):
    root, attr = sroot(tmp, "dryrun-flag")
    before = t.disk_snapshot(root)
    attr_before = open(attr).read()
    r = t.run_binary(cmd, root, attr, ["--dry-run"])
    assert r.returncode == 0, tail(r.stdout + r.stderr)
    assert "RESULT: DRY-RUN OK" in r.stdout, (
        "%s: --dry-run result log missing; core interface not yet updated?\n%s"
        % (label, tail(r.stdout)))
    assert "dry-run: no GPT/UFS writes performed; no reboot" in r.stdout, (
        tail(r.stdout))
    assert "Rebooting" not in r.stdout, tail(r.stdout)
    assert "slot switch verified" not in r.stdout, tail(r.stdout)
    assert t.disk_snapshot(root) == before, (
        "%s: --dry-run modified GPT disks" % label)
    assert open(attr).read() == attr_before, (
        "%s: --dry-run modified boot LUN file" % label)
    print("PASS %s: --dry-run mode performs zero GPT/BLU writes, no reboot"
          % label)


def backup_before(root):
    orig = {dev: t.parse_gpt(os.path.join(root, "dev", dev))[0]
            for dev in t.ALL_DISKS}
    orig_meta = {dev: t.parse_gpt(os.path.join(root, "dev", dev))[1]
                 for dev in t.ALL_DISKS}
    return t.backup_expected(root, orig_meta, orig)


def check_dry_run_validation_failed(r, root, attr, before, raw_before,
                                    exp_backup, label, context,
                                    expected=None):
    assert r.returncode != 0, (
        "%s[%s]: dry-run validation failure returned rc=0:\n%s"
        % (label, context, tail(r.stdout + r.stderr)))
    assert "RESULT: DRY-RUN VALIDATION FAILED" in r.stdout, (
        "%s[%s]: expected DRY-RUN VALIDATION FAILED; core M71 dry-run BLU "
        "validation missing?\n%s" % (label, context, tail(r.stdout)))
    assert "RESULT: DRY-RUN OK" not in r.stdout, (
        "%s[%s]: invalid/missing/mismatched BLU dry-run returned OK:\n%s"
        % (label, context, tail(r.stdout)))
    assert "dry-run: validation failed; no GPT/UFS writes performed; no reboot" in r.stdout, (
        "%s[%s]: missing dry-run validation-failed zero-write log:\n%s"
        % (label, context, tail(r.stdout)))
    assert "preflight failed; dry-run validation failed" in r.stdout, (
        "%s[%s]: missing dry-run preflight failure log:\n%s"
        % (label, context, tail(r.stdout)))
    assert "slot switch verified" not in r.stdout, tail(r.stdout)
    assert "GPT write verified" not in r.stdout, tail(r.stdout)
    assert "Rebooting" not in r.stdout, (
        "%s[%s]: dry-run validation failure announced reboot:\n%s"
        % (label, context, tail(r.stdout)))
    assert t.disk_snapshot(root) == before, (
        "%s[%s]: dry-run validation failure modified GPT disks"
        % (label, context))
    if raw_before is None:
        assert not os.path.exists(attr), (
            "%s[%s]: dry-run validation failure created missing BLU file"
            % (label, context))
    else:
        assert open(attr, "rb").read() == raw_before, (
            "%s[%s]: dry-run validation failure modified boot LUN file"
            % (label, context))
    t.check_backup(root, exp_backup, "a", "b")
    if expected is not None:
        assert expected in r.stdout, (
            "%s[%s]: missing expected log %r:\n%s"
            % (label, context, expected, tail(r.stdout)))


def test_dry_run_blu_validation(cmd, tmp, label):
    # Consistent GPT/BLU dry-run must still succeed with zero writes.
    root, attr = sroot(tmp, "dryval-ok")
    before = t.disk_snapshot(root)
    raw_before = open(attr, "rb").read()
    r = t.run_binary(cmd, root, attr, ["--dry-run"])
    assert r.returncode == 0, (
        "%s[dryval ok]: consistent dry-run failed rc=%d:\n%s"
        % (label, r.returncode, tail(r.stdout + r.stderr)))
    assert "RESULT: DRY-RUN OK" in r.stdout, tail(r.stdout)
    assert "RESULT: DRY-RUN VALIDATION FAILED" not in r.stdout, tail(r.stdout)
    assert "Rebooting" not in r.stdout, tail(r.stdout)
    assert t.disk_snapshot(root) == before
    assert open(attr, "rb").read() == raw_before

    # Mismatched GPT active slot vs UFS BLU.
    root, attr = sroot(tmp, "dryval-mismatch")
    t.write_text(attr, "0x00000002\n")
    exp_backup = backup_before(root)
    before = t.disk_snapshot(root)
    raw_before = open(attr, "rb").read()
    r = t.run_binary(cmd, root, attr, ["--dry-run"])
    check_dry_run_validation_failed(
        r, root, attr, before, raw_before, exp_backup, label, "dry mismatch",
        expected="state inconsistent")

    # Invalid sysfs BLU value.
    root, attr = sroot(tmp, "dryval-invalid")
    t.write_text(attr, "0xZZ\n")
    exp_backup = backup_before(root)
    before = t.disk_snapshot(root)
    raw_before = open(attr, "rb").read()
    r = t.run_binary(cmd, root, attr, ["--dry-run"])
    check_dry_run_validation_failed(
        r, root, attr, before, raw_before, exp_backup, label, "dry invalid",
        expected="invalid boot_lun_enabled")

    # No sysfs BLU and no BSG device (boot-lun-file also absent).
    root, attr = sroot(tmp, "dryval-missing")
    os.remove(attr)
    exp_backup = backup_before(root)
    before = t.disk_snapshot(root)
    args = list(cmd) + ["--sysroot", root, "--delay", "0", "--no-reboot",
                        "--no-fb", "--dry-run"]
    r = subprocess.run(args, capture_output=True, text=True)
    check_dry_run_validation_failed(
        r, root, attr, before, None, exp_backup, label, "dry missing",
        expected="UFS BSG unavailable; cannot safely set/verify boot LUN")
    print("PASS %s: dry-run BLU preflight rejects mismatch/invalid/missing "
          "with VALIDATION FAILED and zero writes/no reboot, consistent OK"
          % label)


def test_dry_run_image_validation_failed(cmd, tmp, label):
    for context, text in [("dryimg mismatch", "0x00000002\n"),
                          ("dryimg invalid", "0xZZ\n")]:
        root, attr = sroot(tmp, context.replace(" ", "-"))
        t.write_text(attr, text)
        exp_backup = backup_before(root)
        before = t.disk_snapshot(root)
        raw_before = open(attr, "rb").read()
        r = t.run_binary(cmd, root, attr)
        assert "image mode: DRY-RUN (write-disabled)" in r.stdout, (
            "%s[%s]: missing dry-run image banner:\n%s"
            % (label, context, tail(r.stdout)))
        check_dry_run_validation_failed(
            r, root, attr, before, raw_before, exp_backup, label, context)

    root, attr = sroot(tmp, "dryimg-missing")
    os.remove(attr)
    exp_backup = backup_before(root)
    before = t.disk_snapshot(root)
    args = list(cmd) + ["--sysroot", root, "--delay", "0", "--no-reboot",
                        "--no-fb"]
    r = subprocess.run(args, capture_output=True, text=True)
    assert "image mode: DRY-RUN (write-disabled)" in r.stdout, (
        "%s[dryimg missing]: missing dry-run image banner:\n%s"
        % (label, tail(r.stdout)))
    check_dry_run_validation_failed(
        r, root, attr, before, None, exp_backup, label, "dryimg missing",
        expected="UFS BSG unavailable; cannot safely set/verify boot LUN")
    print("PASS %s: dry-run image returns DRY-RUN VALIDATION FAILED for "
          "mismatched/invalid/missing BLU with zero writes, no restart" % label)


def add_denial_partition(root, dev="sdg1", with_devname=True):
    lines = ["MAJOR=8", "MINOR=17"]
    if with_devname:
        lines.append("DEVNAME=%s" % dev)
    lines += ["DEVTYPE=partition", "DISK=sdg", "PARTN=1", "PARTNAME=denial"]
    t.write_text(os.path.join(root, "sys", "class", "block", dev, "uevent"),
                 "\n".join(lines) + "\n")
    os.makedirs(os.path.join(root, "mnt", "denial"), exist_ok=True)


def add_usb_role(root, name="a600000.usb", role="peripheral"):
    path = os.path.join(root, "sys", "class", "usb_role", name, "role")
    t.write_text(path, role + "\n")
    return path


def test_usb_role_host_force(cmd, tmp, label):
    h = subprocess.run(list(cmd) + ["--help"], capture_output=True, text=True)
    help_text = h.stdout + h.stderr
    assert h.returncode == 0, help_text
    assert "default 10" in help_text and "usb_role host" in help_text, (
        "%s: --log-wait default/usb_role host help missing:\n%s"
        % (label, help_text))

    root, attr = sroot(tmp, "usb-role-host")
    add_denial_partition(root)
    role_path = add_usb_role(root, "a600000.usb", "peripheral")
    r = t.run_binary(cmd, root, attr, ["--dry-run"])
    assert r.returncode == 0, tail(r.stdout + r.stderr)
    assert "forced usb_role a600000.usb peripheral -> host" in r.stdout, (
        "%s: usb_role host force log missing:\n%s" % (label, tail(r.stdout)))
    assert open(role_path).read().strip() == "host", (
        "%s: /sys/class/usb_role role was not set to host" % label)
    assert r.stdout.index("forced usb_role") < r.stdout.index(
        "found PARTNAME=denial"), (
        "%s: usb_role forced after denial scan:\n%s" % (label, tail(r.stdout)))

    # Already-host role is accepted without rewriting and stays host.
    r2 = t.run_binary(cmd, root, attr, ["--dry-run"])
    assert r2.returncode == 0, tail(r2.stdout + r2.stderr)
    assert "usb_role a600000.usb already host" in r2.stdout, tail(r2.stdout)
    assert open(role_path).read().strip() == "host"
    print("PASS %s: usb_role forced to host before PARTNAME=denial log "
          "mount (best-effort) and default log wait is 10s" % label)


def test_persistent_ssd_logging(cmd, tmp, label):
    # 1. PARTNAME=denial uevent -> append to <root>/mnt/denial/var/log/...
    root, attr = sroot(tmp, "plog-scan")
    add_denial_partition(root)
    before = t.disk_snapshot(root)
    attr_before = open(attr).read()
    r = t.run_binary(cmd, root, attr, ["--dry-run"])
    assert r.returncode == 0, (
        "%s[scan]: rc=%d\n%s" % (label, r.returncode, tail(r.stdout + r.stderr)))
    assert "found PARTNAME=denial on /dev/sdg1" in r.stdout, (
        "%s[scan]: denial partition scan log missing; persistent logging "
        "core interface not present?\n%s" % (label, tail(r.stdout)))
    logpath = os.path.join(root, "mnt", "denial", "var", "log",
                          "slot-switcher.log")
    assert os.path.isfile(logpath), (
        "%s[scan]: persistent log not created at %s; core interface not "
        "yet updated?" % (label, logpath))
    text1 = open(logpath).read()
    for needle in ("persistent log: appending",
                   "=== /init early entry: pid=",
                   "early: kernel ",
                   "mounts: skipped (sysroot ",
                   "log outputs:",
                   "tunables: delay=",
                   "stage: persistent log init (logwait=",
                   "stage: mounting proc/sysfs/devtmpfs",
                   "stage: scanning block devices",
                   "=== slot-switch run start",
                   "PLK110 slot-switch recovery",
                   "current slot: a",
                   "plan: sda pair ",
                   "RESULT: DRY-RUN OK"):
        assert needle in text1, (
            "%s[scan]: missing %r in persistent log:\n%s"
            % (label, needle, tail(text1)))
    for line in text1.splitlines():
        if not line:
            continue
        assert re.match(r"^\[\d+\.\d{3}\] ", line), (
            "%s[scan]: missing timestamp prefix in persistent log line %r"
            % (label, line))
    assert text1.index("=== /init early entry") < text1.index(
        "persistent log: appending"), (
        "%s[scan]: early lines were not flushed before append marker:\n%s"
        % (label, tail(text1)))
    assert t.disk_snapshot(root) == before, (
        "%s[scan]: persistent logging run modified disks" % label)
    assert open(attr).read() == attr_before, (
        "%s[scan]: persistent logging run modified boot LUN" % label)

    # Second run must append and preserve earlier lines.
    r2 = t.run_binary(cmd, root, attr, ["--dry-run"])
    assert r2.returncode == 0, tail(r2.stdout + r2.stderr)
    text2 = open(logpath).read()
    assert text2.startswith(text1), (
        "%s[scan]: persistent log was truncated instead of appended" % label)
    assert text2.count("=== slot-switch run start") == 2, tail(text2)
    assert re.search(r"offset=[1-9]\d*", text2), (
        "%s[scan]: append offset not logged on second run:\n%s"
        % (label, tail(text2)))

    # 2. No PARTNAME=denial -> console-only, never creates mnt.
    root_abs, attr_abs = sroot(tmp, "plog-absent")
    r3 = t.run_binary(cmd, root_abs, attr_abs, ["--dry-run"])
    assert r3.returncode == 0, tail(r3.stdout + r3.stderr)
    assert "no PARTNAME=denial partition found; console-only" in r3.stdout, (
        "%s[absent]: missing console-only fallback log; core not updated?\n%s"
        % (label, tail(r3.stdout)))
    assert not os.path.exists(os.path.join(root_abs, "mnt")), (
        "%s[absent]: mnt created without denial partition" % label)

    # 3. uevent without DEVNAME falls back to block directory name.
    root_fb, attr_fb = sroot(tmp, "plog-devname-fallback")
    add_denial_partition(root_fb, dev="sde9", with_devname=False)
    r4 = t.run_binary(cmd, root_fb, attr_fb, ["--dry-run"])
    assert r4.returncode == 0, tail(r4.stdout + r4.stderr)
    assert "found PARTNAME=denial on /dev/sde9" in r4.stdout, (
        "%s[fallback]: DEVNAME fallback failed:\n%s"
        % (label, tail(r4.stdout)))

    # 4. Explicit --persist-log-file test hook: append to existing file.
    root_file, attr_file = sroot(tmp, "plog-file")
    log_file = os.path.join(root_file, "var", "log", "custom.log")
    t.write_text(log_file, "PRE-EXISTING-SENTINEL\n")
    r5 = t.run_binary(cmd, root_file, attr_file,
                      ["--dry-run", "--persist-log-file", log_file])
    if "unknown/incomplete option" in (r5.stdout + r5.stderr):
        raise AssertionError(
            "%s[file]: core lacks --persist-log-file hook; core interface "
            "not yet updated\n%s" % (label, tail(r5.stdout + r5.stderr)))
    assert r5.returncode == 0, tail(r5.stdout + r5.stderr)
    ftext1 = open(log_file).read()
    assert ftext1.startswith("PRE-EXISTING-SENTINEL\n"), (
        "%s[file]: existing log not preserved/appended" % label)
    assert "persistent log: appending" in ftext1, tail(ftext1)
    assert "=== slot-switch run start" in ftext1, tail(ftext1)
    assert "RESULT: DRY-RUN OK" in ftext1, tail(ftext1)
    r6 = t.run_binary(cmd, root_file, attr_file,
                      ["--dry-run", "--persist-log-file", log_file])
    assert r6.returncode == 0, tail(r6.stdout + r6.stderr)
    ftext2 = open(log_file).read()
    assert ftext2.startswith(ftext1), (
        "%s[file]: second run did not append to explicit log" % label)
    assert ftext2.count("=== slot-switch run start") == 2, tail(ftext2)

    # 5. Unopenable explicit log path is best-effort, console still works.
    bad_log = os.path.join(root_file, "missing-parent", "x.log")
    r7 = t.run_binary(cmd, root_file, attr_file,
                      ["--dry-run", "--persist-log-file", bad_log])
    assert r7.returncode == 0, (
        "%s[unopenable]: persistent log failure broke run:\n%s"
        % (label, tail(r7.stdout + r7.stderr)))
    assert "persistent log: cannot open" in r7.stdout, tail(r7.stdout)
    assert "RESULT: DRY-RUN OK" in r7.stdout, tail(r7.stdout)
    print("PASS %s: persistent PARTNAME=denial log scan/append/fallback and "
          "explicit log-file hook verified" % label)


def test_lz4_legacy_initramfs_concat(cmd, tmp, label):
    vendor_blob = t.build_newc([
        ("dev", 0o040755, b""),
        ("first_stage_ramdisk", 0o040755, b""),
        ("first_stage_ramdisk/fstab.qcom", 0o100644, b"vendor\n"),
        ("lib", 0o040755, b""),
        ("lib/modules", 0o040755, b""),
        ("lib/modules/vendor.ko", 0o100644, b"VENDOR-MODULE"),
    ])
    init_blob = t.build_newc([
        ("dev", 0o040755, b""),
        ("dev/console", 0o020600, b"", 5, 1),
        ("dev/kmsg", 0o020600, b"", 1, 11),
        ("dev/null", 0o020666, b"", 1, 3),
        ("proc", 0o040555, b""),
        ("sys", 0o040555, b""),
        ("init", 0o100755, b"INIT-MARKER"),
    ])
    vendor = t.lz4_legacy_compress(vendor_blob, tmp, "inc-vendor.cpio")
    ours = t.lz4_legacy_compress(init_blob, tmp, "inc-ours.cpio")
    assert vendor[:4] == t.LZ4_LEGACY_MAGIC, vendor[:4].hex()
    assert ours[:4] == t.LZ4_LEGACY_MAGIC, ours[:4].hex()

    decoded = t.lz4_legacy_decompress(vendor + ours)
    layers = t.parse_newc_layers(decoded)
    assert len(layers) == 2, (
        "%s: concatenated LZ4 legacy streams produced %d cpio layers"
        % (label, len(layers)))
    assert "first_stage_ramdisk/fstab.qcom" in layers[0], label
    assert "lib/modules/vendor.ko" in layers[0], label
    assert "init" not in layers[0], label
    assert "init" in layers[1], label
    for node, rmaj, rmin in (("dev/console", 5, 1), ("dev/kmsg", 1, 11),
                             ("dev/null", 1, 3)):
        mode, data, major, minor = layers[1][node]
        assert (mode & 0o170000) == 0o020000, (label, node, oct(mode))
        assert (major, minor) == (rmaj, rmin), (label, node, major, minor)
        assert data == b"", (label, node)

    gz = t.gzip_bytes(init_blob)
    assert gz[:4] == b"\x1f\x8b\x08\x00", gz[:4].hex()
    proc = t.run_lz4_decode(vendor + gz)
    assert proc.returncode != 0, (
        "%s: gzip second segment did not fail legacy LZ4 decoding" % label)
    bad_layers = t.parse_newc_layers(proc.stdout)
    assert len(bad_layers) == 1, (label, len(bad_layers))
    assert "first_stage_ramdisk/fstab.qcom" in bad_layers[0], label
    assert "init" not in bad_layers[0], label
    print("PASS %s: vendor+recovery LZ4 legacy concatenation decodes both "
          "cpio layers and gzip second segment fails" % label)


def make_metadata_dumps(base):
    """Build 8-sector head/tail dumps from plk110_gpt_metadata.json so the
    real-GPT replay script runs offline without device dumps."""
    dumps = os.path.join(base, "metadata-dumps")
    os.makedirs(dumps, exist_ok=True)
    meta = json.load(open(t.META_PATH))
    for idx, dev in enumerate(sorted(meta)):
        disk = os.path.join(base, "disk-" + dev)
        t.write_disk(disk, meta[dev]["entries"], meta[dev]["count"], idx,
                     boot_magic=True)
        total = os.path.getsize(disk)
        head = t.read_region(disk, 0, 8 * t.SECTOR)
        tail = t.read_region(disk, total - 8 * t.SECTOR, 8 * t.SECTOR)
        open(os.path.join(dumps, dev + "-head.bin"), "wb").write(head)
        open(os.path.join(dumps, dev + "-tail.bin"), "wb").write(tail)
        os.remove(disk)
    return dumps


def run_replay(binary_path, qemu_prefix, dumps, tmp, label):
    os.makedirs(tmp, exist_ok=True)
    env = {k: v for k, v in os.environ.items() if k != "LD_PRELOAD"}
    cmd = [sys.executable, REPLAY, "--dumps", dumps, "--binary", binary_path]
    if qemu_prefix:
        cmd += ["--qemu", qemu_prefix]
    r = subprocess.run(cmd, capture_output=True, text=True, env=env)
    assert r.returncode == 0, (
        "%s: replay_real_gpt.py failed rc=%d:\n%s"
        % (label, r.returncode, tail(r.stdout + r.stderr)))
    assert "REAL_GPT_REPLAY_PASS" in r.stdout, (
        "%s: replay did not report REAL_GPT_REPLAY_PASS:\n%s"
        % (label, tail(r.stdout + r.stderr)))
    print("PASS %s: real-GPT replay A->B->A, geometry, backup and byte "
          "checks pass" % label)


ELF_MACHINES = {
    "x86_64": 62,
    "amd64": 62,
    "aarch64": 183,
    "arm64": 183,
    "i386": 3,
    "i686": 3,
}


def elf_machine(path):
    with open(path, "rb") as f:
        hdr = f.read(20)
    if len(hdr) < 20 or hdr[:4] != b"\x7fELF":
        return None
    endian = "<" if hdr[5] == 1 else ">"
    return int.from_bytes(hdr[18:20], "little" if endian == "<" else "big")


def cmd_for_binary(path, qemu):
    want = elf_machine(path)
    host = ELF_MACHINES.get(platform.machine().lower())
    if want is None or want == host:
        return [path]
    if qemu and shutil.which(qemu):
        return [qemu, path]
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", help="native test binary")
    ap.add_argument("--arm64", help="static aarch64 test binary")
    ap.add_argument("--dryrun-binary",
                    help="write-disabled dry-run test binary")
    ap.add_argument("--qemu", default="qemu-aarch64-static")
    ap.add_argument("--dumps",
                    help="real PLK110 <dev>-head.bin/-tail.bin dump directory "
                         "(default: synthesize from plk110_gpt_metadata.json)")
    args = ap.parse_args()
    if not any([args.host, args.arm64, args.dryrun_binary]):
        ap.error("provide --host, --arm64 and/or --dryrun-binary")

    tmp = tempfile.mkdtemp(prefix="slot-switch-incident-",
                           dir=os.environ.get("TMPDIR"))
    failures = []
    try:
        dumps = args.dumps or make_metadata_dumps(tmp)
        if args.dumps:
            for dev in ("sda", "sdb", "sdc", "sdd", "sde", "sdf"):
                for suf in ("-head.bin", "-tail.bin"):
                    p = os.path.join(args.dumps, dev + suf)
                    if not os.path.isfile(p):
                        raise SystemExit("missing dump: %s" % p)

        regular_tests = [
            test_blu_gpt_mismatch_never_reboots,
            test_sysfs_boot_lun_hex_parsing,
            test_sg_io_blu_error_paths,
            test_rollback_failure_all_blu_writes_fail,
            test_dry_run_flag_zero_writes,
            test_dry_run_blu_validation,
            test_persistent_ssd_logging,
            test_usb_role_host_force,
            test_lz4_legacy_initramfs_concat,
        ]

        def run_regular(cmd, binary_path, qemu_prefix, label):
            base = os.path.join(tmp, label.replace("/", "_"))
            os.makedirs(base, exist_ok=True)
            for fn in regular_tests:
                name = fn.__name__
                try:
                    fn(cmd, base, label)
                except Exception as e:  # noqa: BLE001 - report every failure
                    msg = "%s %s FAILED: %s" % (label, name, e)
                    print(msg)
                    failures.append(msg)
            try:
                run_replay(binary_path, qemu_prefix, dumps,
                           os.path.join(base, "replay"), label)
            except Exception as e:  # noqa: BLE001
                msg = "%s replay FAILED: %s" % (label, e)
                print(msg)
                failures.append(msg)

        if args.host:
            cmd = cmd_for_binary(args.host, args.qemu)
            if cmd is None:
                print("SKIP host: cannot execute %s" % args.host)
            else:
                run_regular(cmd, args.host, None, "host")
        if args.arm64:
            cmd = cmd_for_binary(args.arm64, args.qemu)
            if cmd is None:
                print("SKIP arm64: cannot execute %s (need --qemu)" % args.arm64)
            else:
                qp = cmd[0] if len(cmd) == 2 else None
                run_regular(cmd, args.arm64, qp, "arm64")
        if args.dryrun_binary:
            cmd = cmd_for_binary(args.dryrun_binary, args.qemu)
            if cmd is None:
                print("SKIP dryrun-binary: cannot execute %s (need --qemu)"
                      % args.dryrun_binary)
            else:
                label = "dryrun-binary"
                base = os.path.join(tmp, label)
                os.makedirs(base, exist_ok=True)
                try:
                    test_dry_run_image_zero_writes(cmd, base, label)
                except Exception as e:  # noqa: BLE001
                    msg = "%s test_dry_run_image_zero_writes FAILED: %s" % (
                        label, e)
                    print(msg)
                    failures.append(msg)
                try:
                    test_dry_run_image_validation_failed(cmd, base, label)
                except Exception as e:  # noqa: BLE001
                    msg = "%s test_dry_run_image_validation_failed FAILED: %s" % (
                        label, e)
                    print(msg)
                    failures.append(msg)

        if failures:
            print("\n%d FAILED expectation(s):" % len(failures))
            for f in failures:
                print(" - %s" % f)
            return 1
        print("\nALL INCIDENT FAILURE-INJECTION TESTS PASSED")
        return 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
