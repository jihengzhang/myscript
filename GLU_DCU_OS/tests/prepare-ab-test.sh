#!/bin/bash
# Prepare only a new virtual-disk copy; never accept a physical device.
set -euo pipefail
[[ $# = 3 && $EUID = 0 ]] || { echo 'Usage: sudo -A bash prepare-ab-test.sh INSTALLED.qcow2 PACKAGE.tar.bz2 NEW-DIRECTORY' >&2; exit 1; }
source_disk=$(realpath -e "$1")
package=$(realpath -e "$2")
[[ -f $source_disk && -f $package ]] || { echo 'Inputs must be regular files.' >&2; exit 1; }
work=$(realpath -m "$3")
[[ ! -e $work && $work != *','* ]] || { echo 'Work directory must be new, without commas.' >&2; exit 1; }
fixture=$(dirname "$(realpath "$0")")/ab-test-init
project=$(dirname "$(dirname "$(realpath "$0")")")
mkdir -m 700 "$work"
loop= root_mounted=0 data_mounted=0
cleanup() {
  local status=$?
  trap - EXIT
  if [[ $data_mounted = 1 ]]; then umount "$work/root/usr/g" || exit 1; fi
  if [[ $root_mounted = 1 ]]; then umount "$work/root" || exit 1; fi
  if [[ -n $loop ]]; then losetup -d "$loop" || exit 1; fi
  exit "$status"
}
trap cleanup EXIT
qemu-img convert -f qcow2 -O raw "$source_disk" "$work/disk.img"
loop=$(losetup --find --show --partscan "$work/disk.img")
[[ $(sfdisk -d "$loop" | grep -c 'type=') = 4 ]] || { echo 'Expected four A/B partitions.' >&2; exit 1; }
mkdir "$work/root" "$work/initramfs"
mount -o ro "${loop}p2" "$work/root"
root_mounted=1
mount "${loop}p4" "$work/root/usr/g"
data_mounted=1
cp "$work/root/boot/bzImage" "$work/kernel"
cp "$work/root/boot/wrl-initramfs-3.10.62.cpio.gz" "$work/normal.gz"
cp "$work/root/usr/g/update/boot/grub.cfg" "$work/initial-grub.cfg"
# Test the current working scripts on the disposable copy, before rebuilding the installer.
cp "$project/EFI/update_os.sh" "$project/EFI/ab-menu.sh" "$work/root/usr/g/update/"
mkdir -p "$work/root/usr/g/update/tools"
cp "$project/GLU_Diagnosis/src/busybox/busybox-i386" "$work/root/usr/g/update/tools/busybox"
chmod 0755 "$work/root/usr/g/update/tools/busybox"
"$work/root/usr/g/update/tools/busybox" --list > "$work/applets"
while IFS= read -r applet; do
  case "$applet" in busybox) continue ;; ''|.|..|*/*) exit 1 ;; esac
  ln -sf busybox "$work/root/usr/g/update/tools/$applet"
done < "$work/applets"
cp "$package" "$work/root/usr/g/update/package.tar.bz2"
sha256sum "$work/root/usr/g/update/package.tar.bz2" | cut -d ' ' -f 1 \
  > "$work/root/usr/g/update/package.tar.bz2.sha256"
printf 'preserve shared data\n' > "$work/root/usr/g/update/data-sentinel"
sync
umount "$work/root/usr/g"
data_mounted=0
umount "$work/root"
root_mounted=0
losetup -d "$loop"
loop=
(
  cd "$work/initramfs"
  gzip -dc "$work/normal.gz" | cpio -id --quiet --no-absolute-filenames
  cp "$fixture" init
  chmod 0755 init
  find . -print0 | cpio --null -o -H newc --quiet | gzip -1 > "$work/test.gz"
)
printf 'Prepared virtual disk and test-only initramfs in %s\n' "$work"
