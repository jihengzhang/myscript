#!/bin/sh
set -eu
PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/g/update/tools
LC_ALL=C
export PATH LC_ALL

fail()
{
  printf 'OS update error: %s\n' "$*" >&2
  exit 1
}

uuid_of()
{
  dumpe2fs -h "$1" 2>/dev/null | awk -F: '
    $1 == "Filesystem UUID" { gsub(/[[:space:]]/, "", $2); print $2 }
  '
}

unoccupied()
{
  name=${1##*/}
  while read -r device mountpoint rest; do
    case "$device" in
      /dev/*)
        resolved=$(readlink -f "$device") || fail "cannot resolve mounted device"
        [ "$resolved" != "$1" ] || fail "$1 is mounted on $mountpoint"
        ;;
    esac
  done < /proc/mounts
  while read -r device rest; do
    [ "$device" != "$1" ] || fail "$1 is used as swap"
  done < /proc/swaps
  for holder in "/sys/class/block/$name/holders/"*; do
    [ ! -e "$holder" ] || fail "$1 has a storage holder"
  done
}

cleanup()
{
  status=$?
  trap - EXIT HUP INT TERM
  if [ "$mounted" = 1 ]; then
    if ! umount "$work/root"; then
      printf 'OS update error: cannot unmount %s; retaining work directory and lock.\n' "$work/root" >&2
      exit 1
    fi
  fi
  if [ -n "$work" ]; then
    rm -rf -- "$work" || exit 1
  fi
  rmdir "$base/.update-lock" || exit 1
  exit "$status"
}

[ "$#" = 1 ] || fail "usage: update_os.sh ./intel-x86-32-glibc-std-sato-standard-dist.tar.bz2"
[ "$(id -u)" = 0 ] || fail "run as root"
for command in awk basename blockdev bzip2 cat chmod chown chroot cmp cp \
  dumpe2fs e2fsck findfs grep mkdir mkfs.ext3 mktemp mount mv readlink rm rmdir \
  sed sha256sum sync tar umount; do
  command -v "$command" >/dev/null 2>&1 || fail "required command missing: $command"
done
case "$(tar --version)" in *"GNU tar"*) ;; *) fail "GNU tar is required" ;; esac
base=/usr/g/update
menu=$base/boot/grub.cfg
[ -f "$menu" ] && [ ! -L "$menu" ] && [ -f "$base/ab-menu.sh" ] \
  || fail "this is not a new A/B installation; do not repartition a running single-OS system"
grep -qx '# GLU_AB_V1' "$menu" || fail "unsupported boot configuration"
a=$(sed -n 's/^# SLOT_A //p' "$menu")
b=$(sed -n 's/^# SLOT_B //p' "$menu")
g=$(sed -n 's/^# DATA //p' "$menu")
preferred=$(sed -n 's/^# DEFAULT //p' "$menu")
sh "$base/ab-menu.sh" "$a" "$b" "$g" "$preferred" >/dev/null \
  || fail "invalid A/B configuration"
root_uuid=
read -r cmdline < /proc/cmdline
for arg in $cmdline; do
  case "$arg" in root=UUID=*) root_uuid=${arg#root=UUID=} ;; esac
done
case "$root_uuid" in
  "$a") active=A next=B inactive_uuid=$b ;;
  "$b") active=B next=A inactive_uuid=$a ;;
  *) fail "running root is not one of the configured OS slots" ;;
esac
[ "$preferred" = "$active" ] \
  || fail "booted Backup rather than Main; restore Main selection before another update"
current=$(readlink -f "$(findfs "UUID=$root_uuid")") || fail "cannot resolve active OS"
target=$(readlink -f "$(findfs "UUID=$inactive_uuid")") || fail "cannot resolve inactive OS"
data=$(readlink -f "$(findfs "UUID=$g")") || fail "cannot resolve shared data"
for device in "$current" "$target" "$data"; do
  [ -b "$device" ] || fail "configured device is not a block device"
done
[ "$target" != "$current" ] && [ "$target" != "$data" ] \
  || fail "inactive slot overlaps active OS or data"
current_sys=$(readlink -f "/sys/class/block/${current##*/}")
target_sys=$(readlink -f "/sys/class/block/${target##*/}")
data_sys=$(readlink -f "/sys/class/block/${data##*/}")
[ "${current_sys%/*}" = "${target_sys%/*}" ] \
  && [ "${current_sys%/*}" = "${data_sys%/*}" ] || fail "slots are not on the same disk"
[ "$(cat "$data_sys/partition")" = 4 ] || fail "data is not partition 4"
case "$active" in
  A) current_number=2 target_number=3 ;;
  B) current_number=3 target_number=2 ;;
esac
[ "$(cat "$current_sys/partition")" = "$current_number" ] \
  && [ "$(cat "$target_sys/partition")" = "$target_number" ] || fail "unexpected slot layout"
awk -v root="$current" -v data="$data" '
  $2 == "/" && $1 == root && $3 == "ext3" { r++ }
  $2 == "/usr/g" && $1 == data && $3 == "ext3" && $4 ~ /(^|,)rw(,|$)/ { g++ }
  END { exit !(r == 1 && g == 1) }
' /proc/mounts || fail "active root or writable /usr/g mount does not match A/B configuration"
unoccupied "$target"
archive=$(readlink -f "$1") || fail "cannot resolve package"
[ -f "$archive" ] || fail "package must be a regular file"
[ -f "$archive.sha256" ] || fail "missing package.sha256 integrity file"
read -r expected checksum_name < "$archive.sha256" || fail "cannot read checksum"
case "$expected" in ''|*[!0-9a-f]*) fail "invalid SHA-256" ;; esac
[ "${#expected}" = 64 ] || fail "invalid SHA-256 length"
mkdir "$base/.update-lock" || fail "another update or stale update lock exists"
work= mounted=0
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
work=$(mktemp -d "$base/.update-work.XXXXXX") || fail "cannot create private work directory"
chmod 0700 "$work"
cp "$archive" "$work/package.tar.bz2" || fail "cannot snapshot package; check free data space"
actual=$(sha256sum "$work/package.tar.bz2")
[ "${actual%% *}" = "$expected" ] || fail "package checksum mismatch; boot selection unchanged"
bzip2 -t "$work/package.tar.bz2" || fail "compressed package is corrupt"
tar -tjf "$work/package.tar.bz2" > "$work/members" || fail "cannot list package"
while IFS= read -r member; do
  case "$member" in
    /*|../*|*/../*|*/..|..) fail "unsafe archive member: $member" ;;
    .|./) ;;
    ./*) ;;
    *) fail "package must use ./relative member paths" ;;
  esac
done < "$work/members"
kernel=boot/bzImage-3.10.62-ltsi-WR6.0.0.18_standard
grep -qx "./$kernel" "$work/members" || fail "package kernel version is unsupported"
grep -qx './lib/modules/3.10.62-ltsi-WR6.0.0.18_standard/' "$work/members" \
  || fail "package lacks matching kernel modules"
tar -xOjf "$work/package.tar.bz2" "./$kernel" > "$work/kernel" \
  || fail "cannot read package kernel"
[ -s "$work/kernel" ] && cmp -s "$work/kernel" /boot/bzImage \
  || fail "kernel differs from current kernel; a matching initramfs is required"
[ -s /boot/wrl-initramfs-3.10.62.cpio.gz ] || fail "active initramfs is missing"
cp /boot/wrl-initramfs-3.10.62.cpio.gz "$work/initramfs"
cp -p /etc/fstab "$work/fstab"
if [ -L /tmp ]; then
  cp -P /tmp "$work/tmp"
fi
if [ -f /etc/X11/xorg.conf ]; then
  cp -p /etc/X11/xorg.conf "$work/xorg.conf"
fi
cp "$menu" "$work/old-menu"
printf 'Updating inactive OS-%s (%s). OS-%s and shared /usr/g are preserved.\n' "$next" "$target" "$active"
printf 'Copy activity is not a percentage; each dot represents 10 MiB of extracted archive.\n'
[ "$(uuid_of "$target")" = "$inactive_uuid" ] \
  && [ "$(readlink -f "/sys/class/block/${target##*/}")" = "$target_sys" ] \
  || fail "inactive slot identity changed"
unoccupied "$target"
mkfs.ext3 -F -U "$inactive_uuid" -L "glu-os-$next" "$target" \
  || fail "cannot create inactive OS filesystem"
mkdir "$work/root"
mount -t ext3 "$target" "$work/root" || fail "cannot mount inactive OS"
mounted=1
tar --checkpoint=1024 --checkpoint-action=dot --numeric-owner \
  --same-owner --same-permissions --exclude=./usr/g --exclude=./dev \
  --exclude=./proc --exclude=./sys --exclude=./run --exclude=./mnt \
  --exclude=./media --exclude=./tmp -xpjf "$work/package.tar.bz2" -C "$work/root" \
  || fail "package extraction failed; boot selection unchanged"
printf '\n'
cmp "$work/kernel" "$work/root/$kernel" || fail "extracted kernel differs"
for directory in boot etc etc/X11 usr usr/g dev proc sys run mnt media; do
  [ ! -L "$work/root/$directory" ] || fail "unexpected symlink directory: $directory"
  mkdir -p "$work/root/$directory"
done
if [ -L "$work/tmp" ]; then
  cp -P "$work/tmp" "$work/root/tmp"
else
  mkdir -m 1777 "$work/root/tmp"
fi
# The new root's links may be absolute; validate them inside the new root, not the host.
chroot "$work/root" /bin/sh -c 'test -x /sbin/init && test -x /bin/mount && test -x /bin/sh' \
  || fail "new OS cannot execute its required startup programs"
rm -f "$work/root/boot/wrl-initramfs-3.10.62.cpio.gz" "$work/root/etc/fstab"
cp "$work/initramfs" "$work/root/boot/wrl-initramfs-3.10.62.cpio.gz"
awk -v root="$inactive_uuid" -v data="$g" '
  /^[[:space:]]*#/ || NF < 2 { print; next }
  $2 == "/" { $1 = "UUID=" root; r++; print; next }
  $2 == "/usr/g" { $1 = "UUID=" data; g++; print; next }
  { print }
  END { if (r != 1 || g != 1) exit 1 }
' "$work/fstab" > "$work/root/etc/fstab" || fail "cannot configure new OS mounts"
chmod 0644 "$work/root/etc/fstab"
chown 0:0 "$work/root/etc/fstab"
if [ -f "$work/xorg.conf" ]; then
  rm -f "$work/root/etc/X11/xorg.conf"
  cp -p "$work/xorg.conf" "$work/root/etc/X11/xorg.conf"
fi
sync
umount "$work/root" || fail "cannot unmount updated OS"
mounted=0
e2fsck -fn "$target" || fail "updated OS failed filesystem validation"
features=$(dumpe2fs -h "$target" 2>/dev/null) || fail "cannot inspect updated OS"
case "$features" in *needs_recovery*) fail "updated OS still needs journal recovery" ;; esac
[ "$(uuid_of "$target")" = "$inactive_uuid" ] || fail "updated UUID changed"
sh "$base/ab-menu.sh" "$a" "$b" "$g" "$next" > "$work/new-menu" \
  || fail "cannot generate new boot menu"
cmp "$menu" "$work/old-menu" || fail "boot configuration changed during update"
mkdir -p "$base/history"
cp "$work/old-menu" "$base/history/before-$expected.cfg" \
  || fail "cannot preserve previous boot menu"
printf 'Package: %s\nSHA-256: %s\nActive: %s\nNew: %s\n' \
  "$archive" "$expected" "$active" "$next" > "$base/history/last-update.txt"
chmod 0644 "$work/new-menu"
sync
# Rename on the shared ext3 filesystem commits the selector only after OS validation.
mv "$work/new-menu" "$menu" || fail "cannot switch boot preference"
sync
printf 'OS-%s is now Main; OS-%s is Backup. Reboot manually and verify the application.\n' "$next" "$active"
