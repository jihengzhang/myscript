"""Exercise updates on a disposable disk prepared by prepare-ab-test.sh."""
import argparse
import json
import re
import shutil
import socket
import tempfile
import time
from pathlib import Path

import pexpect
from PIL import Image

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--work-dir", type=Path, required=True)
parser.add_argument("--boot-only", action="store_true", help="only repeat EFI boot checks after updates")
args = parser.parse_args()
work = args.work_dir.resolve(strict=True)
if not (work / "disk.img").is_file() or not (work / "test.gz").is_file():
    parser.error("use prepare-ab-test.sh first")
if "," in str(work):
    parser.error("work directory must not contain commas")
menu = (work / "initial-grub.cfg").read_text()
a, b, data = [re.search(rf"^# {key} ([0-9a-f-]+)$", menu, re.M).group(1)
              for key in ("SLOT_A", "SLOT_B", "DATA")]
sockets = Path(tempfile.mkdtemp(prefix="glu-ab-"))


class VM:
    def __init__(self, name, uuid=None):
        self.monitor = sockets / f"{name}.sock"
        params = ["-machine", "q35,accel=kvm", "-cpu", "host", "-m", "2048",
                  "-device", "ahci,id=disk",
                  "-drive", f"if=none,id=os,format=raw,file={work / 'disk.img'}",
                  "-device", "ide-hd,drive=os,bus=disk.0",
                  "-net", "none", "-display", "none", "-serial", "stdio",
                  "-qmp", f"unix:{self.monitor},server=on,wait=off", "-no-reboot"]
        if uuid:
            params += ["-kernel", str(work / "kernel"), "-initrd", str(work / "test.gz"),
                       "-append", f"root=UUID={uuid} ab_test_data=UUID={data} console=ttyS0,115200"]
        else:
            variables = work / f"{name}-vars.fd"
            shutil.copyfile("/usr/share/OVMF/OVMF_VARS.fd", variables)
            params += ["-drive", "if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE.fd",
                       "-drive", f"if=pflash,format=raw,file={variables}"]
        self.child = pexpect.spawn("qemu-system-x86_64", params, encoding="utf-8",
                                   codec_errors="replace", timeout=180)
        self.log = open(work / f"{name}.log", "w")
        self.child.logfile_read = self.log
        if uuid:
            try:
                self.child.expect("AB_TEST_READY")
                self.child.expect("# ")
            except (pexpect.TIMEOUT, pexpect.EOF):
                self.child.close(force=True)
                self.log.close()
                raise

    def qmp(self, command):
        with socket.socket(socket.AF_UNIX) as client:
            client.settimeout(30)
            client.connect(str(self.monitor))
            stream = client.makefile("rw")
            stream.readline()
            for item in ({"execute": "qmp_capabilities"}, command):
                stream.write(json.dumps(item) + "\n")
                stream.flush()
                while True:
                    result = json.loads(stream.readline())
                    if "error" in result:
                        raise RuntimeError(result)
                    if "return" in result:
                        break

    def command(self, command, ok=True, timeout=300):
        self.child.sendline(command + "; rc=$?; printf '\\nAB_RESULT=%s\\n' \"$rc\"")
        self.child.expect(r"\r*\nAB_RESULT=(\d+)\r*\n", timeout=timeout)
        result = int(self.child.match.group(1))
        output = self.child.before
        self.child.expect("# ")
        if (result == 0) != ok:
            raise RuntimeError(f"command exit {result}: {command}\n{output}")
        return output

    def quit(self):
        self.qmp({"execute": "quit"})
        self.child.expect(pexpect.EOF, timeout=30)
        self.child.close()
        self.log.close()


vm = None
try:
    if not args.boot_only:
        vm = VM("update-a", a)
    else:
        vm = None
    if vm:
        vm.command("export PATH=$PATH:/usr/g/update/tools; cd /usr/g/update; cp boot/grub.cfg original.cfg; "
               "sha256sum /boot/bzImage /bin/tar /etc/fstab /etc/X11/xorg.conf "
               "/usr/g/device/scripts/applinit.sh data-sentinel > preserved.sha256")
        vm.command("cp package.tar.bz2.sha256 good.sha256; "
               "printf '%064d\\n' 0 > package.tar.bz2.sha256")
        output = vm.command("sh update_os.sh ./package.tar.bz2", ok=False)
        if "package checksum mismatch" not in output:
            raise RuntimeError(f"unexpected checksum failure: {output}")
        vm.command("cmp boot/grub.cfg original.cfg && sha256sum -c preserved.sha256")
        vm.command("mv good.sha256 package.tar.bz2.sha256")
        print("PASS bad checksum preserves Main and data", flush=True)
        vm.command("tar -cjf incomplete.tar.bz2 -C / "
               "./boot/bzImage-3.10.62-ltsi-WR6.0.0.18_standard "
               "./lib/modules/3.10.62-ltsi-WR6.0.0.18_standard; "
               "sha256sum incomplete.tar.bz2 > incomplete.tar.bz2.sha256")
        output = vm.command("sh update_os.sh ./incomplete.tar.bz2", ok=False)
        if "new OS cannot execute its required startup programs" not in output:
            raise RuntimeError(f"unexpected incomplete-OS failure: {output}")
        vm.command("cmp boot/grub.cfg original.cfg && sha256sum -c preserved.sha256")
        print("PASS incomplete OS fails after extraction without changing boot selection", flush=True)
        output = vm.command("sh update_os.sh ./package.tar.bz2", timeout=600)
        if "OS-B is now Main" not in output:
            raise RuntimeError("OS-B was not committed")
        vm.command("sha256sum -c preserved.sha256 && grep -qx '# DEFAULT B' boot/grub.cfg && sync")
        vm.quit()
        vm = None
        print("PASS full compiler package updates OS-B; OS-A and data preserved", flush=True)
        vm = VM("update-b", b)
        vm.command('export PATH=$PATH:/usr/g/update/tools; test "$(readlink /tmp)" = /var/tmp')
        vm.command(f"export PATH=$PATH:/usr/g/update/tools; "
                   f"grep 'UUID={b}' /etc/fstab && "
               "cd /usr/g/update; sha256sum /boot/bzImage /bin/tar /etc/fstab "
               "/etc/X11/xorg.conf /usr/g/device/scripts/applinit.sh data-sentinel > preserved-b.sha256")
        output = vm.command("sh update_os.sh ./package.tar.bz2", timeout=600)
        if "OS-A is now Main" not in output:
            raise RuntimeError("OS-A was not committed")
        vm.command("sha256sum -c preserved-b.sha256 && grep -qx '# DEFAULT A' boot/grub.cfg && sync")
        vm.quit()
        vm = None
        print("PASS OS-B boots and can update OS-A", flush=True)
    for name, backup in (("efi-main", False), ("efi-backup", True)):
        vm = VM(name)
        vm.child.expect("GLU Main", timeout=90)
        if backup:
            vm.qmp({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "down"}]}})
            vm.child.expect(r"\*GLU Backup \(OS-B\)", timeout=30)
            vm.qmp({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "ret"}]}})
        else:
            vm.child.expect(r"Booting .GLU Main \(OS-A\)", timeout=60)
        vm.child.expect(pexpect.TIMEOUT, timeout=90)
        ppm = work / f"{name}.ppm"
        vm.qmp({"execute": "screendump", "arguments": {"filename": str(ppm)}})
        with Image.open(ppm) as image:
            colors = image.convert("RGB").getcolors(1 << 20)
            if colors is None:
                raise RuntimeError(f"{name}: unexpected screenshot color count")
            green = sum(n for n, (r, g, b) in colors if g > 180 and r < 100 and b < 100)
            gray = sum(n for n, (r, g, b) in colors
                       if max(r, g, b) - min(r, g, b) < 20 and 100 < r < 220)
            image.save(ppm.with_suffix(".png"))
            if green < 100 or gray < 100000:
                raise RuntimeError(f"{name}: application screen absent; inspect saved screenshot")
        ppm.unlink()
        vm.quit()
        vm = None
        print(f"PASS {name} selected; inspect application screenshot", flush=True)
finally:
    if vm:
        vm.child.close(force=True)
        vm.log.close()
    for path in sockets.iterdir():
        path.unlink()
    sockets.rmdir()
