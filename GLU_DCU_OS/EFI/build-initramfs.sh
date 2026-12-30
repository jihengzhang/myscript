#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SOURCE_ROOT=${SOURCE_ROOT:-}
BUILD_DIR=$ROOT/.build
OUTPUT=${OUTPUT:-$BUILD_DIR/wrl-initramfs-3.10.62.cpio.gz}
INIT_SCRIPT=${INIT_SCRIPT:-$ROOT/../initramfs/init}
INSTALLER_SCRIPT=${INSTALLER_SCRIPT:-}
EFI_PAYLOAD_DIR=${EFI_PAYLOAD_DIR:-}
TOUCH_HELPER=${TOUCH_HELPER:-$ROOT/../touch/glu-touch}
DIAG_BUSYBOX=${DIAG_BUSYBOX:-$ROOT/../GLU_Diagnosis/src/busybox/busybox-i386}

if [ "$(id -u)" -ne 0 ]; then
  printf 'Run as root to create initramfs device nodes (for example: sudo -A env SOURCE_ROOT=... %s).\n' "$0" >&2
  exit 1
fi

if [ -z "$SOURCE_ROOT" ] || [ ! -d "$SOURCE_ROOT" ]; then
  printf 'Set SOURCE_ROOT to the mounted Wind River root filesystem.\n' >&2
  exit 1
fi
SOURCE_ROOT=$(realpath "$SOURCE_ROOT")

if [ -n "$INSTALLER_SCRIPT" ] || [ -n "$EFI_PAYLOAD_DIR" ]; then
  if [ -z "$INSTALLER_SCRIPT" ] || [ ! -f "$INSTALLER_SCRIPT" ]; then
    printf 'INSTALLER_SCRIPT must name an existing installer script.\n' >&2
    exit 1
  fi
  if [ -z "$EFI_PAYLOAD_DIR" ] || [ ! -d "$EFI_PAYLOAD_DIR" ]; then
    printf 'EFI_PAYLOAD_DIR must name an existing EFI payload directory.\n' >&2
    exit 1
  fi
fi

if [ -n "$INSTALLER_SCRIPT" ] && [ ! -f "$TOUCH_HELPER" ]; then
  printf 'Touch helper not found (see GLU_DCU_OS/touch/build.sh): %s\n' "$TOUCH_HELPER" >&2
  exit 1
fi

if [ ! -f "$INIT_SCRIPT" ]; then
  printf 'Init script not found: %s\n' "$INIT_SCRIPT" >&2
  exit 1
fi

for path in \
  bin/busybox.nosuid \
  bin/mount.util-linux \
  bin/sleep.coreutils \
  usr/sbin/findfs \
  lib/ld-linux.so.2 \
  lib/libc.so.6 \
  lib/libblkid.so.1 \
  lib/libmount.so.1 \
  lib/libuuid.so.1
do
  if [ ! -e "$SOURCE_ROOT/$path" ]; then
    printf 'Required Wind River file missing: %s\n' "$SOURCE_ROOT/$path" >&2
    exit 1
  fi
done

mkdir -p "$BUILD_DIR" "$(dirname "$OUTPUT")"
STAGE=$(mktemp -d "$BUILD_DIR/initramfs.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
trap 'exit 1' HUP INT TERM

mkdir -p "$STAGE/bin" "$STAGE/dev" "$STAGE/etc" "$STAGE/newroot" \
  "$STAGE/proc" "$STAGE/sbin" "$STAGE/sys"
cp -a "$SOURCE_ROOT/lib" "$STAGE/"
cp "$SOURCE_ROOT/bin/busybox.nosuid" "$STAGE/bin/busybox"
cp "$SOURCE_ROOT/bin/mount.util-linux" "$STAGE/bin/mount"
cp "$SOURCE_ROOT/bin/sleep.coreutils" "$STAGE/bin/sleep"
cp "$SOURCE_ROOT/usr/sbin/findfs" "$STAGE/sbin/findfs"
if [ -n "$INSTALLER_SCRIPT" ]; then
  if [ ! -f "$DIAG_BUSYBOX" ] || \
    [ "$(sha256sum "$DIAG_BUSYBOX" | cut -d ' ' -f 1)" != "cd060f1a38810f59493218a0f6a63852893f3f66c496fad1210fcf7c95077f0f" ]; then
    printf 'Diagnostic BusyBox is missing or does not match the archived i386 binary: %s\n' "$DIAG_BUSYBOX" >&2
    exit 1
  fi
  if ! chroot "$SOURCE_ROOT" /bin/sh -c 'test -x /sbin/e2fsck'; then
    printf 'Required Wind River file missing: %s\n' "$SOURCE_ROOT/sbin/e2fsck" >&2
    exit 1
  fi
  if ! chroot "$SOURCE_ROOT" /bin/sh -c 'test -x /usr/sbin/chroot'; then
    printf 'Required Wind River file missing: %s\n' "$SOURCE_ROOT/usr/sbin/chroot" >&2
    exit 1
  fi
  chroot "$SOURCE_ROOT" /bin/cat /sbin/e2fsck > "$STAGE/sbin/e2fsck"
  chroot "$SOURCE_ROOT" /bin/cat /sbin/dumpe2fs > "$STAGE/sbin/dumpe2fs"
  chroot "$SOURCE_ROOT" /bin/cat /usr/sbin/chroot > "$STAGE/sbin/chroot"
  chmod 0755 "$STAGE/sbin/e2fsck" "$STAGE/sbin/dumpe2fs" "$STAGE/sbin/chroot"
  for command in '[' printf cp mkdir umount cat dmesg sync readlink mkfifo mktemp; do
    case "$command" in
      '['|printf) source_command="/usr/bin/$command" ;;
      readlink|mkfifo) source_command="/usr/bin/$command" ;;
      *) source_command="/bin/$command" ;;
    esac
    chroot "$SOURCE_ROOT" /bin/cat "$source_command" > "$STAGE/bin/$command"
    chmod 0755 "$STAGE/bin/$command"
  done
  mkdir -p "$STAGE/diag" "$STAGE/usr/lib" "$STAGE/usr/share"
  cp "$DIAG_BUSYBOX" "$STAGE/diag/busybox"
  chmod 0755 "$STAGE/diag/busybox"
  "$STAGE/diag/busybox" --list > "$STAGE/.diagnostic-applets"
  while IFS= read -r applet; do
    case "$applet" in
      busybox) continue ;;
      ''|.|..|*/*) printf 'Invalid diagnostic BusyBox applet name: %s\n' "$applet" >&2; exit 1 ;;
    esac
    ln -s busybox "$STAGE/diag/$applet"
  done < "$STAGE/.diagnostic-applets"
  rm "$STAGE/.diagnostic-applets"
  for command in lsusb lsblk lspci ethtool; do
    case "$command" in
      lsusb|lsblk) source_command="/usr/bin/$command" ;;
      *) source_command="/usr/sbin/$command" ;;
    esac
    if ! chroot "$SOURCE_ROOT" /bin/sh -c 'test -x "$1"' sh "$source_command"; then
      printf 'Required Wind River diagnostic tool missing: %s\n' "$source_command" >&2
      exit 1
    fi
    [ ! -e "$STAGE/diag/$command" ] || {
      printf 'Diagnostic tool conflicts with a BusyBox applet: %s\n' "$command" >&2
      exit 1
    }
    chroot "$SOURCE_ROOT" /bin/cat "$source_command" > "$STAGE/diag/$command"
    chmod 0755 "$STAGE/diag/$command"
  done
  for path in usr/lib/libpci.so.3 usr/share/pci.ids.gz usr/share/usb.ids.gz; do
    chroot "$SOURCE_ROOT" /bin/cat "/$path" > "$STAGE/$path"
  done
fi
cp "$INIT_SCRIPT" "$STAGE/init"
chmod 0755 "$STAGE/init"
if [ -n "$INSTALLER_SCRIPT" ]; then
  cp "$INSTALLER_SCRIPT" "$STAGE/install-to-local-disk.sh"
  chmod 0755 "$STAGE/install-to-local-disk.sh"
  cp "$TOUCH_HELPER" "$STAGE/glu-touch"
  chmod 0755 "$STAGE/glu-touch"
  kernel_version=3.10.62-ltsi-WR6.0.0.18_standard
  touch_module="lib/modules/$kernel_version/kernel/drivers/hid/hid-multitouch.ko"
  [ -f "$SOURCE_ROOT/$touch_module" ] || {
    printf 'Required touch module missing: %s\n' "$SOURCE_ROOT/$touch_module" >&2
    exit 1
  }
  mkdir -p "$STAGE/$(dirname "$touch_module")"
  cp "$SOURCE_ROOT/$touch_module" "$STAGE/$touch_module"
  cp -a "$EFI_PAYLOAD_DIR" "$STAGE/installer-payload"
fi
ln -s busybox "$STAGE/bin/sh"
ln -s /proc/mounts "$STAGE/etc/mtab"

mknod -m 0600 "$STAGE/dev/console" c 5 1
mknod -m 0666 "$STAGE/dev/null" c 1 3
mknod -m 0666 "$STAGE/dev/tty" c 5 0
minor=1
for letter in a b c d e f g h i j k l m n o p q r s t u v w x y z; do
  mknod -m 0600 "$STAGE/dev/sd${letter}1" b 8 "$minor"
  if [ -n "$INSTALLER_SCRIPT" ]; then
    mknod -m 0600 "$STAGE/dev/sd${letter}2" b 8 "$((minor + 1))"
    mknod -m 0600 "$STAGE/dev/sd${letter}4" b 8 "$((minor + 3))"
  fi
  minor=$((minor + 16))
done

(
  cd "$STAGE"
  find . -print0 | cpio --null --create --format=newc --quiet | gzip -n -9 > "$OUTPUT"
)

printf 'Created %s (%s bytes)\n' "$OUTPUT" "$(stat -c %s "$OUTPUT")"
