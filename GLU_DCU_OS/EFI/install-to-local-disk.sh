#!/bin/sh
set -eu

PATH=/sbin:/bin:/usr/sbin:/usr/bin
LC_ALL=C
export PATH LC_ALL

SOURCE_ROOT_DEVICE=${WR6_SOURCE_ROOT_DEVICE:-}
SOURCE_G_DEVICE=${WR6_SOURCE_G_DEVICE:-}
SOURCE_ROOT_UUID=${WR6_SOURCE_ROOT_UUID:-}
SOURCE_G_UUID=${WR6_SOURCE_G_UUID:-}
G_MOUNTPOINT=${WR6_G_MOUNTPOINT:-/usr/g}
PAYLOAD=${WR6_INSTALL_PAYLOAD:-/installer-payload}
NORMAL_INITRAMFS=wrl-initramfs-3.10.62.cpio.gz
ESP_START_512=2048
ESP_SIZE_512=1048576
G_SIZE_512=19531250 # 10 GB in 512-byte sectors.
MIN_DISK_SECTORS=100000000

say()
{
  printf '%s\n' "$*"
}

fail()
{
  say "Installer error: $*" >&2
  exit 1
}

cancel()
{
  say "Installation cancelled; continuing with the USB system."
  exit 10
}

require_command()
{
  command -v "$1" >/dev/null 2>&1 || fail "required command not found: $1"
}

block_parent()
{
  resolved=$(readlink -f "$1") || return 1
  name=${resolved##*/}
  sys_path=$(readlink -f "/sys/class/block/$name") || return 1
  if [ -f "$sys_path/partition" ]; then
    basename "$(dirname "$sys_path")"
  else
    basename "$sys_path"
  fi
}

check_not_mounted()
{
  target_name=$1
  while read -r source mountpoint rest; do
    case "$source" in
      /dev/*)
        if parent=$(block_parent "$source" 2>/dev/null) && [ "$parent" = "$target_name" ]; then
          fail "target disk has a mounted filesystem: $source on $mountpoint"
        fi
        ;;
    esac
  done < /proc/mounts
}

check_no_holders()
{
  for slave in "$target_sys/slaves/"*; do
    [ -e "$slave" ] || continue
    fail "target is backed by another block device: ${slave##*/}"
  done
  for holder in "$target_sys/holders/"*; do
    [ -e "$holder" ] || continue
    fail "target disk is in use by stacked storage: ${holder##*/}"
  done
  for partition_sys in "/sys/class/block/$target_name/"*; do
    [ -f "$partition_sys/partition" ] || continue
    for holder in "$partition_sys/holders/"*; do
      [ -e "$holder" ] || continue
      fail "target partition is in use by stacked storage: ${partition_sys##*/}"
    done
  done
  while read -r swap_device rest; do
    case "$swap_device" in
      /dev/*)
        if parent=$(block_parent "$swap_device" 2>/dev/null) && [ "$parent" = "$target_name" ]; then
          fail "target disk has active swap: $swap_device"
        fi
        ;;
    esac
  done < /proc/swaps
}

copy_tree()
{
  source_dir=$1
  target_dir=$2
  exclude_root=$3
  fifo="$WORK/archive.fifo"
  rm -f "$fifo"
  mkfifo "$fifo"

  if [ "$exclude_root" = yes ]; then
    (
      cd "$source_dir"
      tar --numeric-owner --one-file-system \
        --exclude=./dev --exclude=./proc --exclude=./sys \
        --exclude=./run --exclude=./tmp --exclude=./mnt \
        --exclude=./media --exclude=./lost+found \
        --exclude=".$G_MOUNTPOINT" \
        -cpf "$fifo" .
    ) &
  else
    (
      cd "$source_dir"
      tar --numeric-owner --one-file-system -cpf "$fifo" .
    ) &
  fi
  writer_pid=$!

  say "Copy activity: each dot represents another 10 MiB of archive data."
  if tar --checkpoint=1024 --checkpoint-action=dot \
    --numeric-owner --same-owner --same-permissions -xpf "$fifo" -C "$target_dir"; then
    extract_status=0
  else
    extract_status=$?
  fi
  printf '\n'
  if wait "$writer_pid"; then
    create_status=0
  else
    create_status=$?
  fi
  rm -f "$fifo"
  [ "$extract_status" -eq 0 ] || fail "extracting files into $target_dir failed"
  [ "$create_status" -eq 0 ] || fail "reading source files from $source_dir failed"
}

cleanup()
{
  cleanup_failed=0
  for mount_dir in "$WORK/esp" "$WORK/root/usr/g" "$WORK/root" "$WORK/backup"; do
    if mountpoint -q "$mount_dir"; then
      if ! umount "$mount_dir"; then
        say "WARNING: could not unmount $mount_dir" >&2
        cleanup_failed=1
      fi
    fi
  done
  if [ "$cleanup_failed" -ne 0 ]; then
    say "ERROR: leaving $WORK in place because a target filesystem is still mounted." >&2
    trap - EXIT
    exit 1
  fi
  if [ -n "${WORK:-}" ] && [ -d "$WORK" ]; then
    rm -rf "$WORK" || {
      say "ERROR: could not remove temporary directory $WORK" >&2
      trap - EXIT
      exit 1
    }
  fi
}

for command_name in awk basename blockdev cat chown chmod cp dumpe2fs e2fsck \
  grep ln mkdir mkfifo mkfs.ext3 mkfs.vfat mount mountpoint mv partprobe readlink rm \
  sfdisk sed sleep sync tar umount
do
  require_command "$command_name"
done
tar_version=$(tar --version 2>&1) || fail "cannot query tar capabilities"
case "$tar_version" in
  *"GNU tar"*) ;;
  *) fail "GNU tar is required for metadata-preserving file copy" ;;
esac
tar_help=$(tar --help) || fail "cannot query tar options"
case "$tar_help" in
  *--checkpoint-action*) ;;
  *) fail "GNU tar checkpoint support is required for copy activity" ;;
esac

[ -b "$SOURCE_ROOT_DEVICE" ] || fail "source root device is not a block device"
[ -b "$SOURCE_G_DEVICE" ] || fail "source /usr/g device is not a block device"
[ "$SOURCE_ROOT_DEVICE" != "$SOURCE_G_DEVICE" ] || fail "source root and /usr/g resolve to the same device"
[ "$G_MOUNTPOINT" = /usr/g ] || fail "only the documented /usr/g mount point is supported"
SOURCE_ROOT_NAME=${SOURCE_ROOT_DEVICE##*/}
SOURCE_ROOT_SYS=$(readlink -f "/sys/class/block/$SOURCE_ROOT_NAME") \
  || fail "source root device is missing from sysfs"
[ -f "$SOURCE_ROOT_SYS/partition" ] || fail "source root must be a disk partition"
SOURCE_G_NAME=${SOURCE_G_DEVICE##*/}
SOURCE_G_SYS=$(readlink -f "/sys/class/block/$SOURCE_G_NAME") \
  || fail "source /usr/g device is missing from sysfs"
[ -f "$SOURCE_G_SYS/partition" ] || fail "source /usr/g must be a disk partition"
[ -f "$PAYLOAD/BOOTX64.EFI" ] || fail "missing EFI loader in installer payload"
[ -f "$PAYLOAD/$NORMAL_INITRAMFS" ] || fail "missing normal initramfs in installer payload"
[ -f "$PAYLOAD/grub.cfg" ] || fail "missing GLU GRUB menu template in installer payload"
[ -f /etc/fstab ] || fail "source /etc/fstab is missing"

[ -n "$SOURCE_ROOT_UUID" ] || fail "could not identify the source root filesystem UUID"
[ -n "$SOURCE_G_UUID" ] || fail "could not identify the source /usr/g filesystem UUID"

root_fstab_count=$(awk '$0 !~ /^[[:space:]]*#/ && NF >= 2 && $2 == "/" { n++ } END { print n+0 }' /etc/fstab)
g_fstab_count=$(awk -v m="$G_MOUNTPOINT" '$0 !~ /^[[:space:]]*#/ && NF >= 2 && $2 == m { n++ } END { print n+0 }' /etc/fstab)
[ "$root_fstab_count" -eq 1 ] || fail "/etc/fstab must contain exactly one root mount"
[ "$g_fstab_count" -eq 1 ] || fail "/etc/fstab must contain exactly one $G_MOUNTPOINT mount"

say ""
say "Wind River Linux local-disk installer"
say "Source root: $SOURCE_ROOT_DEVICE (UUID $SOURCE_ROOT_UUID)"
say "Source /usr/g: $SOURCE_G_DEVICE (UUID $SOURCE_G_UUID)"
say ""
# Set by the installer initramfs once the on-screen install button has been held.
TOUCH_TARGET=${WR6_TOUCH_TARGET:-}
if [ -n "$TOUCH_TARGET" ]; then
  action=2
  target_input=$TOUCH_TARGET
  say "Confirmed on the touchscreen."
else
  say "1) Preview the target-disk layout"
  say "2) Install WR6 and /usr/g to a local disk (ERASES the selected disk)"
  say "3) Exit and continue booting from USB"
  say 'Select 1, 2, or 3:'
  IFS= read -r action || cancel
  say "Selected action: $action"
  case "$action" in
    1|2) ;;
    3) cancel ;;
    *) fail "invalid menu selection" ;;
  esac

  say 'Target whole-disk device (example: /dev/sda):'
  IFS= read -r target_input || cancel
fi
say "Target requested: $target_input"
case "$target_input" in
  /dev/*) ;;
  *) fail "enter an absolute /dev path for the whole disk" ;;
esac
[ -b "$target_input" ] || fail "target is not a block device: $target_input"
target=$(readlink -f "$target_input") || fail "cannot resolve target device"
target_name=${target##*/}
case "$target_name" in
  loop*|dm-*|md*|ram*|zram*) fail "select a physical disk, not a virtual or stacked block device" ;;
esac
target_sys=$(readlink -f "/sys/class/block/$target_name") || fail "target is missing from sysfs"
[ ! -f "$target_sys/partition" ] || fail "select a whole disk, not a partition"

sectors=$(blockdev --getsz "$target") || fail "cannot read target disk size"
case "$sectors" in
  ''|*[!0-9]*) fail "invalid target size reported by blockdev" ;;
esac
[ "$sectors" -ge "$MIN_DISK_SECTORS" ] || fail "target is smaller than the 64GB-class minimum"

sector_size=$(blockdev --getss "$target") || fail "cannot read target logical sector size"
case "$sector_size" in
  ''|*[!0-9]*) fail "invalid logical sector size reported by blockdev" ;;
esac
[ "$sector_size" -ge 512 ] && [ $((sector_size % 512)) -eq 0 ] \
  || fail "unsupported target logical sector size: $sector_size"
sector_scale=$((sector_size / 512))
[ $((ESP_START_512 % sector_scale)) -eq 0 ] \
  && [ $((ESP_SIZE_512 % sector_scale)) -eq 0 ] \
  || fail "target logical sectors cannot represent the planned 1MiB-aligned layout"

ESP_START=$((ESP_START_512 / sector_scale))
ESP_SIZE=$((ESP_SIZE_512 / sector_scale))
ROOT_START=$((ESP_START + ESP_SIZE))
source_root_sectors=$(blockdev --getsz "$SOURCE_ROOT_DEVICE") \
  || fail "cannot read source root partition size"
case "$source_root_sectors" in
  ''|*[!0-9]*) fail "invalid source root partition size" ;;
esac
ROOT_SIZE=$(((source_root_sectors + sector_scale - 1) / sector_scale))
alignment=$((ESP_START_512 / sector_scale))
BACKUP_START=$(((ROOT_START + ROOT_SIZE + alignment - 1) / alignment * alignment))
G_START=$(((BACKUP_START + ROOT_SIZE + alignment - 1) / alignment * alignment))
G_SIZE=$(((G_SIZE_512 + sector_scale - 1) / sector_scale))
[ $((sectors / sector_scale)) -ge $((G_START + G_SIZE)) ] \
  || fail "target is too small for the planned partitions"

root_parent=$(block_parent "$SOURCE_ROOT_DEVICE") || fail "cannot identify the source root disk"
g_parent=$(block_parent "$SOURCE_G_DEVICE") || fail "cannot identify the source /usr/g disk"
[ "$target_name" != "$root_parent" ] || fail "target disk contains the running USB root filesystem"
[ "$target_name" != "$g_parent" ] || fail "target disk contains the running USB /usr/g filesystem"
check_not_mounted "$target_name"
check_no_holders

model_file="$target_sys/device/model"
serial_file="$target_sys/device/serial"
if [ -r "$model_file" ]; then
  model=$(cat "$model_file")
else
  model=unknown
fi
if [ -r "$serial_file" ]; then
  serial=$(cat "$serial_file")
else
  serial=unavailable
fi

say ""
say "Selected disk: $target"
say "Model: $model"
say "Serial: $serial"
say "Capacity: $sectors 512-byte sectors; logical sector size: $sector_size bytes"
say "Planned MBR layout:"
say "  p1: EFI FAT32, type 0xEF, 512 MiB"
say "  p2: OS-A ext3, type 0x83, source root capacity ($source_root_sectors 512-byte sectors)"
say "  p3: OS-B ext3, type 0x83, same capacity as OS-A"
say "  p4: shared /usr/g ext3, type 0x83, 10 GB ($G_SIZE logical sectors)"
say "  Remaining disk space is left unallocated."

if [ "$action" = 2 ]; then
  sfdisk_help=$(sfdisk --help 2>&1) || fail "cannot query sfdisk capabilities"
  case "$sfdisk_help" in
    *--wipe*) partitioner=modern ;;
    *)
      sfdisk_version=$(sfdisk --version 2>&1) || fail "cannot query sfdisk version"
      [ "$sfdisk_version" = "sfdisk from util-linux 2.23.2" ] \
        || fail "unsupported sfdisk version; refusing to alter the disk"
      [ "$sector_size" -eq 512 ] || fail "the WR6 sfdisk requires 512-byte logical sectors"
      require_command wipefs
      wipefs_help=$(wipefs --help 2>&1) || fail "cannot query wipefs capabilities"
      case "$wipefs_help" in
        *--all*--force*) ;;
        *) fail "wipefs lacks required --all and --force support" ;;
      esac
      partitioner=legacy
      ;;
  esac
  for required_path in "$PAYLOAD/BOOTX64.EFI" "$PAYLOAD/$NORMAL_INITRAMFS" \
    "$PAYLOAD/grub.cfg" "$PAYLOAD/ab-menu.sh" "$PAYLOAD/update_os.sh" "$PAYLOAD/update-busybox"
  do
    [ -s "$required_path" ] || fail "installer payload is empty: $required_path"
  done
  grep -F "root=UUID=$SOURCE_ROOT_UUID" "$PAYLOAD/grub.cfg" >/dev/null \
    || fail "GRUB menu template does not match the source root UUID"
fi

if [ "$action" = 1 ]; then
  say "Preview only; no disk changes were made."
  exit 0
fi

say ""
say "This will destroy every partition and file on $target."
if [ -z "$TOUCH_TARGET" ]; then
  say "To proceed, type exactly ERASE $target:"
  IFS= read -r confirmation || cancel
  [ "$confirmation" = "ERASE $target" ] || cancel
else
  [ "$target_sys" = "${WR6_TOUCH_SYSPATH:-}" ] \
    || fail "touch-confirmed disk path changed; refusing to write"
  [ "$(cat "$target_sys/dev")" = "${WR6_TOUCH_DEVNUM:-}" ] \
    || fail "touch-confirmed disk device number changed; refusing to write"
  [ "$(blockdev --getsz "$target")" = "${WR6_TOUCH_SECTORS:-}" ] \
    || fail "touch-confirmed disk size changed; refusing to write"
  [ "$model" = "${WR6_TOUCH_MODEL-}" ] \
    || fail "touch-confirmed disk model changed; refusing to write"
  [ "$serial" = "${WR6_TOUCH_SERIAL-}" ] \
    || fail "touch-confirmed disk serial changed; refusing to write"
fi

WORK=/tmp/wrl-install.$$
mkdir -m 700 "$WORK" || fail "cannot create temporary work directory"
mkdir "$WORK/root" "$WORK/backup" "$WORK/g" "$WORK/esp"
trap cleanup EXIT
trap 'say "Installer interrupted." >&2; exit 1' HUP INT TERM

say "Writing MBR partition table..."
if [ "$partitioner" = legacy ]; then
  wipefs --all --force "$target" || fail "cannot remove old disk signatures"
  sfdisk -uS "$target" <<EOF
$ESP_START,$ESP_SIZE,ef,*
$ROOT_START,$ROOT_SIZE,83
$BACKUP_START,$ROOT_SIZE,83
$G_START,$G_SIZE,83
EOF
else
  sfdisk --wipe always "$target" <<EOF
label: dos
unit: sectors

start=$ESP_START, size=$ESP_SIZE, type=ef, bootable
start=$ROOT_START, size=$ROOT_SIZE, type=83
start=$BACKUP_START, size=$ROOT_SIZE, type=83
start=$G_START, size=$G_SIZE, type=83
EOF
fi
blockdev --rereadpt "$target" || fail "kernel could not reread the target partition table"
partprobe "$target" || fail "partprobe could not notify the kernel about the new layout"
sleep 2

case "$target_name" in
  *[0-9]) part_prefix="${target}p" ;;
  *) part_prefix="$target" ;;
esac
esp_part="${part_prefix}1"
root_part="${part_prefix}2"
backup_part="${part_prefix}3"
g_part="${part_prefix}4"
for partition in "$esp_part" "$root_part" "$backup_part" "$g_part"; do
  [ -b "$partition" ] || fail "partition device did not appear: $partition"
done

say "Creating filesystems..."
mkfs.vfat -F 32 -n EFI "$esp_part"
mkfs.ext3 -F -L glu-os-a "$root_part"
mkfs.ext3 -F -L glu-os-b "$backup_part"
mkfs.ext3 -F -L /usr/g "$g_part"
target_root_uuid=$(dumpe2fs -h "$root_part" 2>/dev/null | awk -F: '$1 == "Filesystem UUID" { gsub(/[[:space:]]/, "", $2); print $2 }')
target_g_uuid=$(dumpe2fs -h "$g_part" 2>/dev/null | awk -F: '$1 == "Filesystem UUID" { gsub(/[[:space:]]/, "", $2); print $2 }')
target_backup_uuid=$(dumpe2fs -h "$backup_part" 2>/dev/null | awk -F: '$1 == "Filesystem UUID" { gsub(/[[:space:]]/, "", $2); print $2 }')
[ -n "$target_root_uuid" ] || fail "could not read the new root UUID"
[ -n "$target_g_uuid" ] || fail "could not read the new /usr/g UUID"
[ -n "$target_backup_uuid" ] || fail "could not read the new OS-B UUID"

mount -t ext3 "$root_part" "$WORK/root"
mkdir -p "$WORK/root/usr/g" "$WORK/root/dev" "$WORK/root/proc" \
  "$WORK/root/sys" "$WORK/root/run" "$WORK/root/mnt" \
  "$WORK/root/media"
mount -t ext3 "$g_part" "$WORK/root/usr/g"

say "Copying the source root filesystem (read-only source)..."
copy_tree / "$WORK/root" yes
if [ -L /tmp ]; then
  cp -P /tmp "$WORK/root/tmp"
else
  mkdir -m 1777 "$WORK/root/tmp"
fi
say "Copying the source /usr/g filesystem (read-only source)..."
copy_tree /usr/g "$WORK/root/usr/g" no
mkdir -p "$WORK/root/usr/g/update/boot" "$WORK/root/usr/g/update/tools"
cp "$PAYLOAD/update_os.sh" "$PAYLOAD/ab-menu.sh" "$WORK/root/usr/g/update/"
chmod 0755 "$WORK/root/usr/g/update/update_os.sh" "$WORK/root/usr/g/update/ab-menu.sh"
cp "$PAYLOAD/update-busybox" "$WORK/root/usr/g/update/tools/busybox"
chmod 0755 "$WORK/root/usr/g/update/tools/busybox"
"$WORK/root/usr/g/update/tools/busybox" --list > "$WORK/applets" || fail "cannot list update tools"
while IFS= read -r applet; do
  case "$applet" in
    busybox) continue ;;
    ''|.|..|*/*) fail "invalid update applet name" ;;
  esac
  ln -s busybox "$WORK/root/usr/g/update/tools/$applet"
done < "$WORK/applets"
sh "$PAYLOAD/ab-menu.sh" "$target_root_uuid" "$target_backup_uuid" "$target_g_uuid" A \
  > "$WORK/root/usr/g/update/boot/grub.cfg" || fail "cannot generate the A/B boot menu"
cp "$PAYLOAD/$NORMAL_INITRAMFS" "$WORK/root/boot/$NORMAL_INITRAMFS"

say "Updating the installed /etc/fstab..."
if [ -e "$WORK/root/etc/fstab.pre-local-install" ]; then
  fail "source already contains /etc/fstab.pre-local-install; refusing to overwrite it"
fi
cp -p "$WORK/root/etc/fstab" "$WORK/root/etc/fstab.pre-local-install"
awk -v root_uuid="$target_root_uuid" -v g_uuid="$target_g_uuid" \
  -v g_mount="$G_MOUNTPOINT" '
  /^[[:space:]]*#/ || NF < 2 { print; next }
  $2 == "/" { $1 = "UUID=" root_uuid; roots++; print; next }
  $2 == g_mount { $1 = "UUID=" g_uuid; gs++; print; next }
  { print }
  END { if (roots != 1 || gs != 1) exit 1 }
' "$WORK/root/etc/fstab" > "$WORK/root/etc/fstab.new" \
  || fail "could not rewrite root and /usr/g entries in /etc/fstab"
chown 0:0 "$WORK/root/etc/fstab.new"
chmod 0644 "$WORK/root/etc/fstab.new"
mv "$WORK/root/etc/fstab.new" "$WORK/root/etc/fstab"

umount "$WORK/root/usr/g"
mount -t ext3 "$backup_part" "$WORK/backup"
say "Copying OS-A to the initial OS-B backup..."
copy_tree "$WORK/root" "$WORK/backup" yes
if [ -L "$WORK/root/tmp" ]; then
  cp -P "$WORK/root/tmp" "$WORK/backup/tmp"
else
  mkdir -m 1777 "$WORK/backup/tmp"
fi
sed "s/$target_root_uuid/$target_backup_uuid/g" "$WORK/backup/etc/fstab" \
  > "$WORK/backup/etc/fstab.new" || fail "cannot generate OS-B fstab"
chown 0:0 "$WORK/backup/etc/fstab.new"
chmod 0644 "$WORK/backup/etc/fstab.new"
mv "$WORK/backup/etc/fstab.new" "$WORK/backup/etc/fstab"
umount "$WORK/backup"

say "Checking the copied filesystems..."
umount "$WORK/root"
e2fsck -fn "$root_part"
e2fsck -fn "$backup_part"
e2fsck -fn "$g_part"

say "Installing the EFI loader, target menu, and normal initramfs..."
mount -t vfat "$esp_part" "$WORK/esp"
mkdir -p "$WORK/esp/EFI/BOOT"
cp "$PAYLOAD/BOOTX64.EFI" "$WORK/esp/EFI/BOOT/BOOTX64.EFI"
cat > "$WORK/esp/EFI/BOOT/grub.cfg" <<EOF
insmod part_msdos
insmod ext2
insmod search_fs_uuid
search --no-floppy --fs-uuid --set=data $target_g_uuid
if [ -f (\$data)/update/boot/grub.cfg ]; then
  configfile (\$data)/update/boot/grub.cfg
fi
EOF
sh "$PAYLOAD/ab-menu.sh" "$target_root_uuid" "$target_backup_uuid" "$target_g_uuid" A \
  >> "$WORK/esp/EFI/BOOT/grub.cfg" || fail "cannot generate fallback boot entries"
grep -F "root=UUID=$target_root_uuid" "$WORK/esp/EFI/BOOT/grub.cfg" \
  >/dev/null || fail "generated target GRUB menu does not reference the target root UUID"
if grep -F 'Install to local disk' "$WORK/esp/EFI/BOOT/grub.cfg" >/dev/null; then
  fail "installer menu entry was not removed from the target GRUB menu"
fi
sync
umount "$WORK/esp"

say ""
say "Installation completed on $target."
say "Power off, remove the USB drive, and test booting from the local disk."
say "Do not boot the USB source and local clone together until UUID conflicts are assessed."
if [ -z "$TOUCH_TARGET" ]; then
  say 'Press Enter to return to the USB system:'
  IFS= read -r unused || :
fi
exit 0
