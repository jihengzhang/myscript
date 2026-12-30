#!/bin/sh
set -eu

[ "$#" = 4 ] || { printf 'Usage: ab-menu.sh A-UUID B-UUID DATA-UUID A|B\n' >&2; exit 1; }
a=$1 b=$2 data=$3 preferred=$4
for uuid in "$a" "$b" "$data"; do
  case "$uuid" in
    ''|*[!0-9a-f-]*) printf 'Invalid filesystem UUID\n' >&2; exit 1 ;;
  esac
  [ "${#uuid}" = 36 ] || { printf 'Invalid UUID length\n' >&2; exit 1; }
done
[ "$a" != "$b" ] && [ "$a" != "$data" ] && [ "$b" != "$data" ] \
  || { printf 'Duplicate filesystem UUIDs\n' >&2; exit 1; }
case "$preferred" in
  A) main=$a backup=$b other=B ;;
  B) main=$b backup=$a other=A ;;
  *) printf 'Invalid preferred slot\n' >&2; exit 1 ;;
esac
cat <<EOF
# GLU_AB_V1
# SLOT_A $a
# SLOT_B $b
# DATA $data
# DEFAULT $preferred
set default=0
set timeout=5
insmod part_msdos
insmod ext2
insmod linux
insmod search_fs_uuid
menuentry "GLU Main (OS-$preferred)" {
  search --no-floppy --fs-uuid --set=root $main
  set gfxpayload=keep
  linux /boot/bzImage root=UUID=$main readonlyroot reboot=acpi rootdelay=1 rootwait intel_idle.max_cstate=1 intel_pstate=disable console=tty0
  initrd /boot/wrl-initramfs-3.10.62.cpio.gz
}
menuentry "GLU Backup (OS-$other)" {
  search --no-floppy --fs-uuid --set=root $backup
  set gfxpayload=keep
  linux /boot/bzImage root=UUID=$backup readonlyroot reboot=acpi rootdelay=1 rootwait intel_idle.max_cstate=1 intel_pstate=disable console=tty0
  initrd /boot/wrl-initramfs-3.10.62.cpio.gz
}
EOF
