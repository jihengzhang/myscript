#!/usr/bin/env python3
"""Build a UEFI diagnostic disk image without writing to a physical disk."""

import argparse
import gzip
import shutil
import struct
import subprocess
import tempfile
import uuid
from pathlib import Path

from pyfatfs.PyFatFS import PyFatFS

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
SECTOR = 512
BOOT_START = 2048
BOOT_SECTORS = 262144
TEST_START = BOOT_START + BOOT_SECTORS
TEST_SECTORS = 131072


def run(*args, **kwargs):
    subprocess.run([str(arg) for arg in args], check=True, **kwargs)


def put(fs, source, destination):
    with open(source, "rb") as src, fs.openbin(destination, "w") as dst:
        shutil.copyfileobj(src, dst)


def partition_entry(start, length, kind):
    return struct.pack("<B3sB3sII", 0, b"\xfe\xff\xff", kind, b"\xfe\xff\xff", start, length)


def add_wr6_tools(root, stage):
    files = {
        "usr/bin/lsusb": "bin/lsusb",
        "usr/bin/lsblk": "bin/lsblk",
        "usr/sbin/lspci": "bin/lspci",
        "usr/sbin/ethtool": "bin/ethtool",
        "usr/lib/libpci.so.3": "lib/libpci.so.3",
    }
    for name in (
        "ld-linux.so.2", "libc.so.6", "libusb-1.0.so.0", "libz.so.1",
        "libresolv.so.2", "libkmod.so.2", "libm.so.6", "libblkid.so.1",
        "libmount.so.1", "libuuid.so.1", "librt.so.1", "libpthread.so.0",
    ):
        files[f"lib/{name}"] = f"lib/{name}"

    for source, destination in files.items():
        src = root / source
        with src.open("rb") as stream:
            header = stream.read(20)
        if (len(header) != 20 or header[:6] != b"\x7fELF\x01\x01"
                or struct.unpack_from("<H", header, 18)[0] != 3):
            raise RuntimeError(f"Expected a 32-bit x86 ELF file: {src}")
        dst = stage / destination
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, dst)
        dst.chmod(0o755)
    for name in ("usb.ids.gz", "pci.ids.gz"):
        dst = stage / "usr/share" / name
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root / "usr/share" / name, dst)


def update_fat_free_count(path):
    # pyfatfs updates the FAT but does not refresh the FAT32 FSInfo counters.
    with path.open("r+b") as disk:
        boot = disk.read(SECTOR)
        bytes_per_sector = struct.unpack_from("<H", boot, 11)[0]
        sectors_per_cluster = boot[13]
        reserved = struct.unpack_from("<H", boot, 14)[0]
        fat_count = boot[16]
        total_sectors = struct.unpack_from("<I", boot, 32)[0]
        fat_sectors = struct.unpack_from("<I", boot, 36)[0]
        info, backup = struct.unpack_from("<HH", boot, 48)
        if (bytes_per_sector != SECTOR or not sectors_per_cluster or not fat_count
                or not fat_sectors or backup + info >= reserved):
            raise RuntimeError(f"Unexpected FAT32 layout: {path}")
        cluster_count = (total_sectors - reserved - fat_count * fat_sectors) // sectors_per_cluster
        disk.seek(reserved * SECTOR)
        fat = disk.read(fat_sectors * SECTOR)
        if cluster_count < 1 or len(fat) < (cluster_count + 2) * 4:
            raise RuntimeError(f"Invalid FAT32 cluster count: {path}")
        free_count = 0
        next_free = 0xFFFFFFFF
        for index, (entry,) in enumerate(struct.iter_unpack("<I", fat)):
            if 2 <= index < cluster_count + 2 and entry & 0x0FFFFFFF == 0:
                free_count += 1
                if next_free == 0xFFFFFFFF:
                    next_free = index
        for sector in (info, backup + info):
            disk.seek(sector * SECTOR)
            data = disk.read(SECTOR)
            if (struct.unpack_from("<I", data, 0)[0] != 0x41615252
                    or struct.unpack_from("<I", data, 484)[0] != 0x61417272
                    or struct.unpack_from("<I", data, 508)[0] != 0xAA550000):
                raise RuntimeError(f"Invalid FAT32 FSInfo sector: {path}")
            disk.seek(sector * SECTOR + 488)
            disk.write(struct.pack("<II", free_count, next_free))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    kernel_source = parser.add_mutually_exclusive_group(required=True)
    kernel_source.add_argument("--source", type=Path, help="R6 disk image (read only)")
    kernel_source.add_argument(
        "--diagnostic-image", type=Path,
        help="uncompressed diagnostic disk image to reuse its kernel (read only)",
    )
    parser.add_argument("--busybox", type=Path, required=True, help="static 32-bit BusyBox")
    parser.add_argument("--wr6-rootfs", type=Path,
                        help="extracted matching 32-bit WR6 rootfs, for hardware utilities")
    parser.add_argument("--output", type=Path, required=True, help="new image file, never a device")
    parser.add_argument("--grub-build", type=Path, default=ROOT / ".build/grub-2.12/build")
    args = parser.parse_args()
    source = (args.source or args.diagnostic_image).resolve(strict=True)
    busybox = args.busybox.resolve(strict=True)
    output = args.output.resolve()
    if not source.is_file() or not busybox.is_file():
        parser.error("source and BusyBox must be regular files")
    if output.exists():
        parser.error("output already exists; choose a new image path")
    output.parent.mkdir(parents=True, exist_ok=True)
    tool = args.grub_build / "grub-mkstandalone"
    if "2.12" not in subprocess.check_output([str(tool), "--version"], text=True):
        parser.error("GRUB 2.12 is required")
    marker = str(uuid.uuid4())

    with tempfile.TemporaryDirectory(prefix="glu-diag-", dir=output.parent) as temp:
        work = Path(temp)
        kernel = work / "bzImage"
        if args.source:
            rootpart = work / "root.ext3"
            run("dd", f"if={source}", f"of={rootpart}", "bs=4M",
                "iflag=skip_bytes,count_bytes", "skip=512", f"count={6265349 * SECTOR}",
                "status=none")
            run("debugfs", "-R",
                f"dump /boot/bzImage-3.10.62-ltsi-WR6.0.0.18_standard {kernel}", rootpart)
            rootpart.unlink()
        else:
            with source.open("rb") as disk:
                mbr = disk.read(SECTOR)
            if (len(mbr) != SECTOR or mbr[510:512] != b"\x55\xaa"
                    or mbr[450] != 0xEF
                    or struct.unpack_from("<I", mbr, 454)[0] != BOOT_START):
                raise RuntimeError("unexpected diagnostic image partition layout")
            fs = PyFatFS(str(source), offset=BOOT_START * SECTOR, read_only=True)
            try:
                with fs.openbin("EFI/GLUDIAG/bzImage", "r") as src, kernel.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
            finally:
                fs.close()
        if kernel.stat().st_size != 6742256:
            raise RuntimeError("extracted kernel has unexpected size")

        stage = work / "root"
        for directory in ("bin", "dev", "etc", "proc", "sys", "tmp", "run", "mnt"):
            (stage / directory).mkdir(parents=True, exist_ok=True)
        shutil.copyfile(busybox, stage / "bin/busybox")
        (stage / "bin/busybox").chmod(0o755)
        (stage / "bin/sh").symlink_to("busybox")
        for name, destination in (
            ("init", "init"), ("diag", "bin/diag"), ("diag-usb", "bin/diag-usb"),
            ("diag-net", "bin/diag-net"), ("udhcpc.script", "etc/udhcpc.script"),
        ):
            shutil.copyfile(HERE / name, stage / destination)
            (stage / destination).chmod(0o755)
        if args.wr6_rootfs:
            add_wr6_tools(args.wr6_rootfs.resolve(strict=True), stage)
        (stage / "etc/diag-id").write_text(marker + "\n")
        archive = work / "initramfs.cpio"
        with archive.open("wb") as stream:
            run("fakeroot", "sh", "-c",
                "mknod -m 600 dev/console c 5 1 && find . -print0 | cpio --null -o -H newc --quiet",
                cwd=stage, stdout=stream)
        initramfs = work / "initramfs.gz"
        with archive.open("rb") as src, initramfs.open("wb") as raw:
            with gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as dst:
                shutil.copyfileobj(src, dst)

        stub = work / "embedded.cfg"
        stub.write_text(
            "insmod part_msdos\ninsmod fat\ninsmod search\n"
            "insmod search_fs_file\ninsmod all_video\ninsmod serial\n"
            "serial --unit=0 --speed=115200\n"
            "terminal_input console serial\nterminal_output console serial\n"
            "search --no-floppy --file --set=root /EFI/GLUDIAG/grub.cfg\n"
            "configfile /EFI/GLUDIAG/grub.cfg\n"
        )
        efi = work / "BOOTX64.EFI"
        run(tool, "-d", args.grub_build / "grub-core", "-O", "x86_64-efi",
            "--modules=part_msdos fat linux search search_fs_file configfile serial efi_gop efi_uga video video_fb all_video",
            "--locales=", "--fonts=", "--themes=", "-o", efi,
            f"/boot/grub/grub.cfg={stub}")
        cfg = work / "grub.cfg"
        cfg.write_text(
            "set default=0\nset timeout=3\n"
            'menuentry "GLU diagnostic (screen)" {\n'
            "  set gfxpayload=keep\n"
            "  linux /EFI/GLUDIAG/bzImage intel_idle.max_cstate=1 intel_pstate=disable console=tty0\n"
            "  initrd /EFI/GLUDIAG/initramfs.gz\n}\n"
            'menuentry "GLU diagnostic (serial)" {\n'
            "  set gfxpayload=keep\n"
            "  linux /EFI/GLUDIAG/bzImage intel_idle.max_cstate=1 intel_pstate=disable console=tty0 console=ttyS0,115200\n"
            "  initrd /EFI/GLUDIAG/initramfs.gz\n}\n"
        )
        markerfile = work / "GLUDIAG.ID"
        markerfile.write_text(marker + "\n")
        boot = work / "boot.fat"
        test = work / "test.fat"
        for path, sectors, label in ((boot, BOOT_SECTORS, "GLUBOOT"), (test, TEST_SECTORS, "GLUDIAG")):
            with path.open("wb") as stream:
                stream.truncate(sectors * SECTOR)
            run("mkfs.vfat", "-F", "32", "-n", label, path)

        fs = PyFatFS(str(boot))
        try:
            fs.makedirs("EFI/BOOT")
            fs.makedirs("EFI/GLUDIAG")
            for sourcefile, dest in ((efi, "EFI/BOOT/BOOTX64.EFI"), (cfg, "EFI/GLUDIAG/grub.cfg"),
                                     (kernel, "EFI/GLUDIAG/bzImage"), (initramfs, "EFI/GLUDIAG/initramfs.gz")):
                put(fs, sourcefile, dest)
        finally:
            fs.close()
        fs = PyFatFS(str(test))
        try:
            put(fs, markerfile, "GLUDIAG.ID")
        finally:
            fs.close()

        for partition in (boot, test):
            update_fat_free_count(partition)
            run("fsck.vfat", "-n", partition)

        mbr = bytearray(SECTOR)
        mbr[446:462] = partition_entry(BOOT_START, BOOT_SECTORS, 0xEF)
        mbr[462:478] = partition_entry(TEST_START, TEST_SECTORS, 0x0C)
        mbr[510:512] = b"\x55\xaa"
        # Exclusive creation prevents accidental replacement of existing files.
        with output.open("xb") as disk:
            disk.truncate((TEST_START + TEST_SECTORS) * SECTOR)
            disk.seek(0)
            disk.write(mbr)
            for offset, partition in ((BOOT_START, boot), (TEST_START, test)):
                disk.seek(offset * SECTOR)
                with partition.open("rb") as stream:
                    shutil.copyfileobj(stream, disk)
        print(f"Created {output}")
        print(f"Diagnostic marker: {marker}")


if __name__ == "__main__":
    main()
