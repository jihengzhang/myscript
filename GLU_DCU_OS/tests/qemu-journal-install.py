"""Reproduce an unclean USB shutdown, install, and capture guest boot screenshots."""
import argparse
import json
import re
import shutil
import socket
import subprocess
import tempfile
import time
from pathlib import Path

import pexpect
from PIL import Image

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--image", type=Path, required=True, help="installer image, read-only source")
parser.add_argument("--work-dir", type=Path, required=True,
                    help="new directory for disposable virtual disks, logs and screenshots")
parser.add_argument("--ovmf", type=Path, default=Path("/usr/share/OVMF"),
                    help="directory containing OVMF_CODE.fd and OVMF_VARS.fd")
args = parser.parse_args()
SOURCE = args.image.resolve(strict=True)
if not SOURCE.is_file():
    parser.error("--image must be a regular file, not a physical device")
WORK = args.work_dir.resolve()
if WORK.exists():
    parser.error("--work-dir must not exist")
if "," in str(WORK):
    parser.error("--work-dir must not contain a comma")
OVMF = args.ovmf.resolve(strict=True)
SOCKETS = Path(tempfile.mkdtemp(prefix="glu-qemu-"))


def patch_grub(image, install):
    """Same-length edits on the disposable copy; select boot mode and serial output."""
    with open(image, "r+b") as stream:
        stream.seek(7835648 * 512)
        esp = stream.read(262144 * 512)
        matches = list(re.finditer(
            rb"set default=[01]\nset timeout=[0-9]+\nset esp=\$root\n", esp))
        if len(matches) != 1:
            raise RuntimeError("expected exactly one GLU GRUB configuration in the EFI partition")
        start = matches[0].start()
        end = esp.index(b"\n}", esp.index(b'(serial debug)"', start))
        old = esp[start:end]
        lines = old.split(b"\n")
        lines[0] = b"set default=1" if install else b"set default=0"
        for i, line in enumerate(lines):
            if b"install_mode=1" in line and b"console=ttyS0,115200" not in line:
                new = line.replace(b"intel_pstate=disable ", b"") + b" console=ttyS0,115200"
                if len(new) > len(line):
                    raise RuntimeError("no room for serial console in GRUB configuration")
                lines[i] = new.ljust(len(line))
        new = b"\n".join(lines)
        if len(new) != len(old):
            raise RuntimeError("GRUB edit changed the length of the FAT file")
        stream.seek(7835648 * 512 + start)
        stream.write(new)


def start(name, drives):
    variables = WORK / f"{name}-vars.fd"
    shutil.copyfile(OVMF / "OVMF_VARS.fd", variables)
    monitor = SOCKETS / f"{name}.sock"
    args = [
        "-machine", "q35,accel=kvm", "-cpu", "host", "-m", "2048",
        "-drive", f"if=pflash,format=raw,readonly=on,file={OVMF / 'OVMF_CODE.fd'}",
        "-drive", f"if=pflash,format=raw,file={variables}",
        *drives, "-net", "none", "-display", "none", "-serial", "stdio",
        "-qmp", f"unix:{monitor},server=on,wait=off", "-no-reboot",
    ]
    child = pexpect.spawn("/usr/bin/qemu-system-x86_64", args, encoding="utf-8",
                          codec_errors="replace", timeout=300)
    child.logfile_read = open(WORK / f"{name}-serial.log", "w")
    return child, monitor


def qmp(monitor, *commands):
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(30)
        client.connect(str(monitor))
        stream = client.makefile("rw")
        stream.readline()
        for command in ({"execute": "qmp_capabilities"}, *commands):
            stream.write(json.dumps(command) + "\n")
            stream.flush()
            while True:
                reply = json.loads(stream.readline())
                if "error" in reply:
                    raise RuntimeError(reply)
                if "return" in reply:
                    break


WORK.mkdir()
stick = WORK / "stick.img"
target = WORK / "target.qcow2"
subprocess.run(["cp", "--reflink=auto", str(SOURCE), str(stick)], check=True)
patch_grub(stick, install=False)
stick_drives = ["-device", "qemu-xhci,id=xhci",
                "-drive", f"if=none,id=stick,format=raw,file={stick}",
                "-device", "usb-storage,bus=xhci.0,drive=stick"]

# Reproduce the field failure: normal boot from the stick, then pull the power.
child, monitor = start("normal", stick_drives)
try:
    child.expect(pexpect.TIMEOUT, timeout=150)
finally:
    child.close(force=True)
    monitor.unlink(missing_ok=True)
features = subprocess.run(["/usr/sbin/dumpe2fs", "-h", f"{stick}?offset={6265350 * 512}"],
                          capture_output=True, text=True, check=True).stdout
if "needs_recovery" not in features:
    raise RuntimeError("stick /usr/g is not dirty")
print("PASS stick /usr/g needs recovery after power cut", flush=True)

patch_grub(stick, install=True)
subprocess.run(["qemu-img", "create", "-f", "qcow2", str(target), "64G"], check=True)
disk = ["-device", "ahci,id=ahci-test",
        "-drive", f"if=none,id=target,format=qcow2,file={target}",
        "-device", "ide-hd,drive=target,bus=ahci-test.0,serial=VMTESTDISK"]

child, monitor = start("install", [*stick_drives, *disk])
try:
    child.expect("replaying its journal: /dev/sd", timeout=180)
    child.expect("Select 1, 2, or 3:")
    child.sendline("2")
    child.expect("Target whole-disk device")
    child.sendline("/dev/sda")
    child.expect("Model: QEMU HARDDISK")
    child.expect("To proceed, type exactly ERASE /dev/sda:")
    child.sendline("ERASE /dev/sda")
    child.expect("Installation completed on /dev/sda.", timeout=1200)
    print("PASS install", flush=True)
    child.expect("Press Enter")
    qmp(monitor, {"execute": "quit"})
    child.expect(pexpect.EOF, timeout=30)
finally:
    child.close(force=True)

child, monitor = start("installed", disk)
try:
    elapsed = 0
    for mark in (60, 90, 120, 220):
        try:
            child.expect(pexpect.EOF, timeout=mark - elapsed)
            raise RuntimeError("VM exited early")
        except pexpect.TIMEOUT:
            elapsed = mark
        ppm = WORK / f"installed-{mark}.ppm"
        qmp(monitor, {"execute": "screendump", "arguments": {"filename": str(ppm)}})
        time.sleep(1)
        Image.open(ppm).save(ppm.with_suffix(".png"))
        print("SHOT", ppm.with_suffix(".png"), flush=True)
    qmp(monitor, {"execute": "quit"})
    child.expect(pexpect.EOF, timeout=30)
finally:
    child.close(force=True)
    for path in SOCKETS.iterdir():
        path.unlink()
    SOCKETS.rmdir()
