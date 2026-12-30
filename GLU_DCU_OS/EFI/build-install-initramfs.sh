#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SOURCE_ROOT=${SOURCE_ROOT:-}
GRUB_MENU=${GRUB_MENU:-$ROOT/grub-glu-5332268-5r6.cfg}
NORMAL_INITRAMFS=${NORMAL_INITRAMFS:-$ROOT/.build/wrl-initramfs-3.10.62.cpio.gz}
OUTPUT=${OUTPUT:-$ROOT/.build/wrl-install-initramfs-3.10.62.cpio.gz}

if [ "$(id -u)" -ne 0 ]; then
  printf 'Run as root to create initramfs device nodes (for example: sudo -A env SOURCE_ROOT=... %s).\n' "$0" >&2
  exit 1
fi

if [ -z "$SOURCE_ROOT" ] || [ ! -d "$SOURCE_ROOT" ]; then
  printf 'Set SOURCE_ROOT to the mounted Wind River root filesystem.\n' >&2
  exit 1
fi
SOURCE_ROOT=$(realpath "$SOURCE_ROOT")
[ "$SOURCE_ROOT" != / ] || {
  printf 'Refusing to use the host root filesystem as SOURCE_ROOT.\n' >&2
  exit 1
}

for host_command in blkid findmnt; do
  if ! command -v "$host_command" >/dev/null 2>&1; then
    printf 'Host command required to verify source filesystems: %s\n' "$host_command" >&2
    exit 1
  fi
done

source_root_device=$(findmnt -n -o SOURCE -M "$SOURCE_ROOT") || {
  printf 'SOURCE_ROOT must be an exact, mounted filesystem mount point.\n' >&2
  exit 1
}
source_g_mount="$SOURCE_ROOT/usr/g"
source_g_device=$(findmnt -n -o SOURCE -M "$source_g_mount") || {
  printf 'Mount the source /usr/g filesystem at %s before building.\n' "$source_g_mount" >&2
  exit 1
}
source_root_options=$(findmnt -n -o OPTIONS -M "$SOURCE_ROOT")
source_g_options=$(findmnt -n -o OPTIONS -M "$source_g_mount")
source_root_type=$(findmnt -n -o FSTYPE -M "$SOURCE_ROOT")
source_g_type=$(findmnt -n -o FSTYPE -M "$source_g_mount")
case ",$source_root_options," in
  *,ro,*) ;;
  *) printf 'SOURCE_ROOT must be mounted read-only.\n' >&2; exit 1 ;;
esac
case ",$source_g_options," in
  *,ro,*) ;;
  *) printf 'Source /usr/g must be mounted read-only.\n' >&2; exit 1 ;;
esac

if [ "$source_root_type" != ext3 ] || [ "$source_g_type" != ext3 ]; then
  printf 'Both source filesystems must be ext3 (found root=%s, /usr/g=%s).\n' \
    "$source_root_type" "$source_g_type" >&2
  exit 1
fi

actual_root_uuid=$(blkid -s UUID -o value "$source_root_device") || {
  printf 'Cannot read the source root filesystem UUID.\n' >&2
  exit 1
}
actual_g_uuid=$(blkid -s UUID -o value "$source_g_device") || {
  printf 'Cannot read the source /usr/g filesystem UUID.\n' >&2
  exit 1
}

if [ ! -f "$GRUB_MENU" ]; then
  printf 'GLU GRUB menu not found: %s\n' "$GRUB_MENU" >&2
  exit 1
fi
if [ ! -s "$NORMAL_INITRAMFS" ]; then
  printf 'Build the normal initramfs first: %s\n' "$NORMAL_INITRAMFS" >&2
  exit 1
fi
if [ ! -s "$ROOT/BOOT/BOOTX64.EFI" ]; then
  printf 'GRUB EFI loader not found: %s\n' "$ROOT/BOOT/BOOTX64.EFI" >&2
  exit 1
fi

root_uuid=$(sed -n 's/.*root=UUID=\([0-9a-fA-F-][0-9a-fA-F-]*\).*/\1/p' "$GRUB_MENU" | head -n 1)
g_uuid=$(sed -n 's/.*source_g=UUID=\([0-9a-fA-F-][0-9a-fA-F-]*\).*/\1/p' "$GRUB_MENU" | head -n 1)
if [ -z "$root_uuid" ] || [ -z "$g_uuid" ]; then
  printf 'GRUB menu must specify root=UUID= and source_g=UUID=.\n' >&2
  exit 1
fi
if [ "$root_uuid" != "$actual_root_uuid" ] || [ "$g_uuid" != "$actual_g_uuid" ]; then
  printf 'GRUB menu UUIDs do not match the mounted source filesystems.\n' >&2
  printf '  menu root: %s; mounted root: %s\n' "$root_uuid" "$actual_root_uuid" >&2
  printf '  menu /usr/g: %s; mounted /usr/g: %s\n' "$g_uuid" "$actual_g_uuid" >&2
  exit 1
fi
if ! grep -F 'menuentry "Install to local disk' "$GRUB_MENU" >/dev/null; then
  printf 'GRUB menu does not contain the install menu entry.\n' >&2
  exit 1
fi

for required in \
  usr/sbin/sfdisk \
  usr/sbin/partprobe \
  usr/sbin/chroot \
  usr/sbin/mkfs.vfat \
  sbin/mkfs.ext3 \
  sbin/e2fsck \
  sbin/dumpe2fs \
  sbin/blockdev \
  bin/tar
do
  if ! chroot "$SOURCE_ROOT" /bin/sh -c 'test -x "$1"' sh "/$required"; then
    printf 'Required WR6 installer utility is missing: %s\n' "$SOURCE_ROOT/$required" >&2
    exit 1
  fi
done

if ! chroot "$SOURCE_ROOT" /bin/sh -c 'test -x /bin/mount || test -x /bin/mount.util-linux'; then
  printf 'Required WR6 mount command is missing from %s.\n' "$SOURCE_ROOT/bin" >&2
  exit 1
fi

for utility in awk basename cat chown chmod cp dumpe2fs grep mkdir mkfifo \
  mkfs.ext3 mkfs.vfat mountpoint mv partprobe readlink rm sed sfdisk sleep sync tar umount
do
  found=no
  for directory in bin sbin usr/bin usr/sbin; do
    if chroot "$SOURCE_ROOT" /bin/sh -c 'test -x "$1"' sh "/$directory/$utility"; then
      found=yes
      break
    fi
  done
  if [ "$found" != yes ]; then
    printf 'Required WR6 installer command is missing: %s\n' "$utility" >&2
    exit 1
  fi
done

mkdir -p "$ROOT/.build"
WORK=$(mktemp -d "$ROOT/.build/install-payload.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$WORK/payload"
cp "$ROOT/BOOT/BOOTX64.EFI" "$WORK/payload/BOOTX64.EFI"
cp "$NORMAL_INITRAMFS" "$WORK/payload/wrl-initramfs-3.10.62.cpio.gz"
cp "$GRUB_MENU" "$WORK/payload/grub.cfg"
cp "$ROOT/update_os.sh" "$ROOT/ab-menu.sh" "$WORK/payload/"
cp "$ROOT/../GLU_Diagnosis/src/busybox/busybox-i386" "$WORK/payload/update-busybox"

INIT_SCRIPT="$ROOT/../initramfs/install-init" \
INSTALLER_SCRIPT="$ROOT/install-to-local-disk.sh" \
EFI_PAYLOAD_DIR="$WORK/payload" \
SOURCE_ROOT="$SOURCE_ROOT" \
OUTPUT="$OUTPUT" \
  "$ROOT/build-initramfs.sh"

printf 'Created installer initramfs: %s (%s bytes)\n' \
  "$OUTPUT" "$(stat -c %s "$OUTPUT")"
