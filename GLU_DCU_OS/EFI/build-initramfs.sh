#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SOURCE_ROOT=${SOURCE_ROOT:-}
BUILD_DIR=$ROOT/.build
OUTPUT=${OUTPUT:-$BUILD_DIR/wrl-initramfs-3.10.62.cpio.gz}

if [ "$(id -u)" -ne 0 ]; then
  printf 'Run as root to create initramfs device nodes (for example: sudo -A env SOURCE_ROOT=... %s).\n' "$0" >&2
  exit 1
fi

if [ -z "$SOURCE_ROOT" ] || [ ! -d "$SOURCE_ROOT" ]; then
  printf 'Set SOURCE_ROOT to the mounted Wind River root filesystem.\n' >&2
  exit 1
fi
SOURCE_ROOT=$(realpath "$SOURCE_ROOT")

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
trap 'rm -rf "$STAGE"' EXIT HUP INT TERM

mkdir -p "$STAGE/bin" "$STAGE/dev" "$STAGE/etc" "$STAGE/newroot" \
  "$STAGE/proc" "$STAGE/sbin" "$STAGE/sys"
cp -a "$SOURCE_ROOT/lib" "$STAGE/"
cp "$SOURCE_ROOT/bin/busybox.nosuid" "$STAGE/bin/busybox"
cp "$SOURCE_ROOT/bin/mount.util-linux" "$STAGE/bin/mount"
cp "$SOURCE_ROOT/bin/sleep.coreutils" "$STAGE/bin/sleep"
cp "$SOURCE_ROOT/usr/sbin/findfs" "$STAGE/sbin/findfs"
cp "$ROOT/../initramfs/init" "$STAGE/init"
chmod 0755 "$STAGE/init"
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
