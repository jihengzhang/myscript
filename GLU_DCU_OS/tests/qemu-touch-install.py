"""QEMU end-to-end test of the touchscreen installer, using a USB tablet as the panel."""
import argparse
import json
import shutil
import socket
import struct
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
parser.add_argument("--expected-data-gb", type=int,
                    help="verify the installed p4 capacity in decimal GB and unused disk space")
args = parser.parse_args()
if args.expected_data_gb is not None and args.expected_data_gb <= 0:
    parser.error("--expected-data-gb must be positive")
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
INSTALL, EXIT = (0.25, 0.65), (0.75, 0.65)
SECOND_DISK = (0.85, 0.28)
SELECTED_COLOR = (0, 170, 170)
EMPTY_COLOR = (170, 170, 170)


def add_serial_console(image):
    """Same-length edit so installer text is also observable; GRUB default is untouched."""
    with open(image, "r+b") as stream:
        stream.seek(7835648 * 512)
        esp = stream.read(262144 * 512)
        start = esp.index(b"set default=1\nset timeout=5")
        end = esp.index(b"\n}", esp.index(b'(serial debug)"', start))
        old = esp[start:end]
        lines = old.split(b"\n")
        for i, line in enumerate(lines):
            if b"install_mode=1" in line:
                new = line.replace(b"intel_pstate=disable ", b"") + b" console=ttyS0,115200"
                if len(new) > len(line):
                    raise RuntimeError("no room for serial console in GRUB configuration")
                lines[i] = new.ljust(len(line))
        stream.seek(7835648 * 512 + start)
        stream.write(b"\n".join(lines))


class VM:
    def __init__(self, name, drives, tablet=True):
        variables = WORK / f"{name}-vars.fd"
        shutil.copyfile(OVMF / "OVMF_VARS.fd", variables)
        self.name = name
        self.monitor = SOCKETS / f"{name}.sock"
        panel = ["-device", "usb-tablet,bus=xhci.0,id=touch-panel"] if tablet else []
        args = [
            "-machine", "q35,accel=kvm", "-cpu", "host", "-m", "2048",
            "-drive", f"if=pflash,format=raw,readonly=on,file={OVMF / 'OVMF_CODE.fd'}",
            "-drive", f"if=pflash,format=raw,file={variables}",
            "-device", "qemu-xhci,id=xhci", *panel, *drives,
            "-net", "none", "-display", "none", "-serial", "stdio",
            "-qmp", f"unix:{self.monitor},server=on,wait=off", "-no-reboot",
        ]
        self.child = pexpect.spawn("/usr/bin/qemu-system-x86_64", args, encoding="utf-8",
                                   codec_errors="replace", timeout=300)
        self.child.logfile_read = open(WORK / f"{name}-serial.log", "w")

    def qmp(self, *commands):
        with socket.socket(socket.AF_UNIX) as client:
            client.settimeout(30)
            client.connect(str(self.monitor))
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

    def event(self, *events):
        self.qmp({"execute": "input-send-event", "arguments": {"events": list(events)}})

    def move(self, point):
        self.event(*({"type": "abs", "data": {"axis": axis, "value": int(v * 32767)}}
                     for axis, v in zip("xy", point)))

    def button(self, down):
        self.event({"type": "btn", "data": {"button": "left", "down": down}})

    def hold(self, point, seconds, shot=None):
        self.move(point)
        time.sleep(0.2)
        self.button(True)
        if shot:
            time.sleep(seconds / 2)
            self.shot(shot)
            time.sleep(seconds / 2)
        else:
            time.sleep(seconds)
        self.button(False)

    def shot(self, label):
        ppm = WORK / f"{label}.ppm"
        self.qmp({"execute": "screendump", "arguments": {"filename": str(ppm)}})
        time.sleep(1)
        image = Image.open(ppm).convert("RGB")
        image.save(ppm.with_suffix(".png"))
        ppm.unlink()
        return image

    def wait_ui(self, label):
        """Wait until the red or green button block is on screen."""
        for _ in range(90):
            outcome = self.child.expect(
                ["TOUCH: no touchscreen found", "TOUCH: helper failed", "Kernel panic",
                 pexpect.TIMEOUT], timeout=2)
            if outcome != 3:
                raise RuntimeError(f"{self.name}: {self.child.after}")
            image = self.shot(label)
            colors = dict((c, n) for n, c in image.getcolors(1 << 20))
            if sum(n for c, n in colors.items() if c in ((170, 0, 0), (0, 170, 0))) > 20000:
                return
        raise RuntimeError(f"{self.name}: touch UI did not appear")

    def check_stable_frames(self):
        ppm = WORK / f"{self.name}-frame.ppm"
        for _ in range(12):
            self.qmp({"execute": "screendump", "arguments": {"filename": str(ppm)}})
            with Image.open(ppm) as image:
                for point, expected in (((50, 330), (170, 0, 0)),
                                        ((450, 330), (0, 170, 0)),
                                        ((700, 125), SELECTED_COLOR)):
                    if image.getpixel(point) != expected:
                        raise RuntimeError(f"screen changed unexpectedly during touch at {point}")
            time.sleep(0.05)
        ppm.unlink()

    def quit(self):
        self.qmp({"execute": "quit"})
        self.child.expect(pexpect.EOF, timeout=30)


def usb(name):
    stick = WORK / f"{name}.img"
    subprocess.run(["cp", "--reflink=auto", str(SOURCE), str(stick)], check=True)
    add_serial_console(stick)
    return ["-drive", f"if=none,id=stick,format=raw,file={stick}",
            "-device", "usb-storage,bus=xhci.0,drive=stick,id=install-usb"]


def disk(name):
    target = WORK / f"{name}.qcow2"
    subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", str(target), "64G"], check=True)
    return attach(target)


def attach(target):
    return ["-device", "ahci,id=ahci-test",
            "-drive", f"if=none,id=target,format=qcow2,file={target}",
            "-device", "ide-hd,drive=target,bus=ahci-test.0,serial=VMTESTDISK"]


def check_slots(image, colors):
    width, height = image.size
    actual = [image.getpixel((int(width * 0.85), int(height * y)))
              for y in (0.20, 0.28, 0.36)]
    if actual != colors:
        raise RuntimeError(f"unexpected disk-slot colors: {actual}, expected {colors}")


def check_action_buttons(image):
    if image.size != (800, 600):
        raise RuntimeError(f"unexpected console resolution: {image.size}")
    for left, color in ((16, (170, 0, 0)), (416, (0, 170, 0))):
        right, top, bottom = left + 368, 320, 448
        for y in range(5):
            for x in range(5):
                inside = (2 * x + 1 - 10) ** 2 + (2 * y + 1 - 10) ** 2 <= 100
                expected = color if inside else (0, 0, 0)
                for px, py in ((left + x, top + y), (right - 1 - x, top + y),
                               (left + x, bottom - 1 - y), (right - 1 - x, bottom - 1 - y)):
                    if image.getpixel((px, py)) != expected:
                        raise RuntimeError(f"incorrect button corner at {(px, py)}")
        for y, expected in ((top - 1, (0, 0, 0)), (top, color),
                            (bottom - 1, color), (bottom, (0, 0, 0))):
            if image.getpixel((left + 12, y)) != expected:
                raise RuntimeError(f"incorrect button height or color at {(left + 12, y)}")


def expect_no_selection(vm):
    outcome = vm.child.expect(["TOUCH: selected", "Confirmed on the touchscreen",
                               "Writing MBR", pexpect.TIMEOUT], timeout=2)
    if outcome != 3:
        raise RuntimeError(f"empty disk slot triggered an action: {vm.child.after}")


WORK.mkdir()
vms = []
try:
    vm = VM("exit", [*usb("stick-c"), *disk("c")])
    vms.append(vm)
    vm.wait_ui("exit-ui")
    image = vm.shot("one-disk-slots")
    check_slots(image, [SELECTED_COLOR, EMPTY_COLOR, EMPTY_COLOR])
    check_action_buttons(image)
    vm.hold((16.5 / 800, 320.5 / 600), 3.4)
    vm.hold((0.25, 0.79), 3.4)
    expect_no_selection(vm)
    vm.hold((0.85, 0.28), 0.2)
    vm.hold((0.85, 0.36), 0.2)
    expect_no_selection(vm)
    vm.move(INSTALL)
    vm.button(True)
    vm.check_stable_frames()
    vm.button(False)
    vm.hold((0.85, 0.20), 0.2)
    vm.check_stable_frames()
    vm.child.expect("TOUCH: selected /dev/sda", timeout=30)
    time.sleep(1)
    vm.hold(EXIT, 1.8)
    vm.child.expect("cancelled on the touchscreen", timeout=30)
    if "Writing MBR" in vm.child.before:
        raise RuntimeError("installer started writing after cancellation")
    vm.quit()
    print("PASS rounded buttons, inactive areas, one disk and hold exit", flush=True)

    vm = VM("notouch", [*usb("stick-a"), *disk("a")], tablet=False)
    vms.append(vm)
    vm.child.expect("TOUCH: no touchscreen found", timeout=180)
    vm.child.expect("Select 1, 2, or 3:")
    vm.quit()
    print("PASS no touchscreen -> keyboard menu", flush=True)

    vm = VM("keyboard", [*usb("stick-b"), *disk("b")])
    vms.append(vm)
    vm.wait_ui("keyboard-ui")
    vm.qmp({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "a"}]}})
    vm.child.expect("TOUCH: key pressed", timeout=30)
    vm.child.expect("Select 1, 2, or 3:")
    vm.child.sendline("3")
    vm.child.expect("Installation cancelled")
    vm.quit()
    print("PASS key press -> keyboard menu", flush=True)

    vm = VM("no-disk", usb("stick-no-disk"))
    vms.append(vm)
    vm.wait_ui("no-disk-ui")
    check_slots(vm.shot("no-disk-slots"), [EMPTY_COLOR, EMPTY_COLOR, EMPTY_COLOR])
    for point in ((0.85, 0.20), (0.85, 0.28), (0.85, 0.36)):
        vm.hold(point, 0.2)
    expect_no_selection(vm)
    vm.hold(EXIT, 1.8)
    vm.child.expect("cancelled on the touchscreen", timeout=30)
    vm.quit()
    print("PASS no disk -> three inactive placeholders", flush=True)

    vm = VM("disconnect", [*usb("stick-disconnect"), *disk("disconnect")])
    vms.append(vm)
    vm.wait_ui("disconnect-ui")
    vm.move(INSTALL)
    vm.button(True)
    time.sleep(1)
    vm.qmp({"execute": "device_del", "arguments": {"id": "touch-panel"}})
    vm.child.expect("TOUCH: helper failed \\(status 4\\)", timeout=30)
    vm.child.expect("Select 1, 2, or 3:")
    vm.quit()
    extents = json.loads(subprocess.check_output(
        ["qemu-img", "map", "--output=json", str(WORK / "disconnect.qcow2")], text=True))
    if any(extent["data"] for extent in extents):
        raise RuntimeError("disk was modified after touchscreen disconnect")
    print("PASS touchscreen disconnect cancels hold", flush=True)

    many_drives = ["-device", "ahci,id=scroll-a", "-device", "ahci,id=scroll-b"]
    for i in range(11):
        image = WORK / f"scroll-{i}.qcow2"
        subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", str(image), "64G"],
                       check=True)
        controller, port = ("scroll-a", i) if i < 6 else ("scroll-b", i - 6)
        many_drives.extend([
            "-drive", f"if=none,id=scroll-disk-{i},format=qcow2,file={image}",
            "-device", f"ide-hd,drive=scroll-disk-{i},bus={controller}.{port}",
        ])
    vm = VM("scroll", [*usb("stick-scroll"), *many_drives])
    vms.append(vm)
    vm.wait_ui("scroll-before")
    vm.hold((0.10, 0.26), 0.2)
    try:
        vm.child.expect("TOUCH: selected", timeout=2)
        raise RuntimeError("touching the gap between disks selected a disk")
    except pexpect.TIMEOUT:
        pass
    vm.hold((0.10, 0.20), 0.2)
    vm.child.expect(r"TOUCH: selected (/dev/sd[a-z]+)", timeout=30)
    first_disk = vm.child.match.group(1)
    time.sleep(2)
    vm.move((0.10, 0.36))
    vm.button(True)
    time.sleep(0.2)
    vm.move((0.10, 0.22))
    time.sleep(0.2)
    vm.button(False)
    vm.shot("scroll-after")
    vm.hold((0.10, 0.20), 0.2)
    vm.child.expect(r"TOUCH: selected (/dev/sd[a-z]+)", timeout=30)
    if vm.child.match.group(1) == first_disk:
        raise RuntimeError("disk list swipe did not expose a different disk")
    time.sleep(1)
    vm.hold(EXIT, 1.8)
    vm.child.expect("cancelled on the touchscreen", timeout=30)
    vm.quit()
    print("PASS swipe disk list and select another disk", flush=True)

    stick = usb("stick-d")
    target = disk("d")
    other = WORK / "other.qcow2"
    subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", str(other), "64G"], check=True)
    other_drive = ["-drive", f"if=none,id=other,format=qcow2,file={other}",
                   "-device", "ide-hd,drive=other,bus=ahci-test.1,serial=VMOTHERDISK"]
    vm = VM("install", [*stick, *target, *other_drive])
    vms.append(vm)
    vm.wait_ui("install-ui")
    check_slots(vm.shot("two-disk-slots"), [SELECTED_COLOR, EMPTY_COLOR, EMPTY_COLOR])
    vm.hold((0.85, 0.36), 0.2)
    expect_no_selection(vm)
    vm.hold((0.10, 0.26), 0.2)
    try:
        vm.child.expect("TOUCH: selected", timeout=2)
        raise RuntimeError("touching the gap between large disk buttons selected a disk")
    except pexpect.TIMEOUT:
        pass
    vm.hold(INSTALL, 1.5, shot="holding")  # released early
    vm.hold((0.5, 0.10), 4)                # outside both buttons
    vm.move((0.5, 0.10))                   # slide into the button while pressed
    vm.button(True)
    vm.move(INSTALL)
    time.sleep(4)
    vm.button(False)
    vm.move(INSTALL)                       # slide off before the bar is full
    vm.button(True)
    time.sleep(1)
    vm.move((0.5, 0.10))
    time.sleep(4)
    vm.button(False)
    try:
        vm.child.expect("Confirmed on the touchscreen", timeout=8)
        raise RuntimeError("installation started without a full hold")
    except pexpect.TIMEOUT:
        print("PASS short, outside and sliding presses ignored", flush=True)
    vm.shot("after-misses")
    vm.hold(SECOND_DISK, 0.2)
    time.sleep(2)
    vm.shot("selected-disk")
    vm.hold(INSTALL, 3.8)
    vm.child.expect("Confirmed on the touchscreen", timeout=30)
    vm.child.expect("Target requested: /dev/sdb")
    vm.child.expect("Model: QEMU HARDDISK")
    vm.child.expect("Installation completed on /dev/sdb", timeout=1200)
    vm.child.expect("source filesystems unmounted; safe to remove the USB disk", timeout=60)
    vm.wait_ui("done-ui")
    vm.hold(INSTALL, 0.2)
    vm.child.expect("remove the USB disk before restarting", timeout=30)
    vm.wait_ui("done-still-connected")
    vm.qmp({"execute": "device_del", "arguments": {"id": "install-usb"}})
    time.sleep(2)
    vm.hold(INSTALL, 0.2)
    vm.child.expect(pexpect.EOF, timeout=60)
    print("PASS restart requires USB removal; tap restarts the VM", flush=True)
    extents = json.loads(subprocess.check_output(
        ["qemu-img", "map", "--output=json", str(WORK / "d.qcow2")], text=True))
    if any(extent["data"] for extent in extents):
        raise RuntimeError("unselected first virtual disk was modified")
    print("PASS selected second disk; first disk unchanged", flush=True)
    if args.expected_data_gb is not None:
        mbr = WORK / "installed-mbr.bin"
        subprocess.run(["qemu-img", "dd", "-f", "qcow2", f"if={other}",
                        f"of={mbr}", "bs=512", "count=1"], check=True)
        table = mbr.read_bytes()
        start, sectors = struct.unpack_from("<II", table, 446 + 3 * 16 + 8)
        capacity = json.loads(subprocess.check_output(
            ["qemu-img", "info", "--output=json", str(other)], text=True))["virtual-size"]
        if (table[510:512] != b"\x55\xaa" or table[446 + 3 * 16 + 4] != 0x83
                or sectors * 512 != args.expected_data_gb * 1000000000
                or (start + sectors) * 512 >= capacity):
            raise RuntimeError("installed data partition capacity or unallocated space is wrong")
        print(f"PASS p4 is {args.expected_data_gb} GB; remaining space unallocated", flush=True)

    vm = VM("installed", attach(other))
    vms.append(vm)
    vm.child.expect(pexpect.TIMEOUT, timeout=90)
    vm.shot("installed-90")
    vm.quit()
    print("SHOT installed-90", flush=True)
finally:
    for vm in vms:
        vm.child.close(force=True)
    for path in SOCKETS.iterdir():
        path.unlink()
    SOCKETS.rmdir()
