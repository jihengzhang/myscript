#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SOURCE_ROOT=${SOURCE_ROOT:-}
BUILD_DIR=$ROOT/.build
OUTPUT=${OUTPUT:-$BUILD_DIR/wrl-initramfs-3.10.62.cpio.gz}
INIT_SCRIPT=${INIT_SCRIPT:-$ROOT/../initramfs/init}
INSTALLER_SCRIPT=${INSTALLER_SCRIPT:-}
EFI_PAYLOAD_DIR=${EFI_PAYLOAD_DIR:-}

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
  for command in '[' printf cp mkdir umount; do
    case "$command" in
      '['|printf) source_command="/usr/bin/$command" ;;
      *) source_command="/bin/$command" ;;
    esac
    chroot "$SOURCE_ROOT" /bin/cat "$source_command" > "$STAGE/bin/$command"
    chmod 0755 "$STAGE/bin/$command"
  done
fi
cp "$INIT_SCRIPT" "$STAGE/init"
chmod 0755 "$STAGE/init"
if [ -n "$INSTALLER_SCRIPT" ]; then
  cp "$INSTALLER_SCRIPT" "$STAGE/install-to-local-disk.sh"
  chmod 0755 "$STAGE/install-to-local-disk.sh"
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
  minor=$((minor + 16))
done

(
  cd "$STAGE"
  find . -print0 | cpio --null --create --format=newc --quiet | gzip -n -9 > "$OUTPUT"
)

printf 'Created %s (%s bytes)\n' "$OUTPUT" "$(stat -c %s "$OUTPUT")"
