#!/usr/bin/env bash
# Build the validated GLU R6 installer image without changing the source.
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
expected=b80a887a5097bd011ce3333790ee3a1ba0f6fa3a6b3095f10b624443634630f8
diag_busybox=${DIAG_BUSYBOX:-$root/../GLU_Diagnosis/src/busybox/busybox-i386}
expected_busybox=cd060f1a38810f59493218a0f6a63852893f3f66c496fad1210fcf7c95077f0f
work=
loop=
root_mounted=0
g_mounted=0
esp_mounted=0

cleanup() {
  local status=$? failed=0
  trap - EXIT
  if (( esp_mounted )); then umount "$work/esp" || failed=1; fi
  if (( g_mounted )); then umount "$work/root/usr/g" || failed=1; fi
  if (( root_mounted )); then umount "$work/root" || failed=1; fi
  if (( ! failed )) && [[ -n $loop ]]; then losetup -d "$loop" || failed=1; fi
  if (( failed )); then
    printf 'ERROR: cleanup failed; retain %s and loop %s for manual recovery.\n' "$work" "$loop" >&2
    exit 1
  fi
  if [[ -n $work ]]; then rm -rf -- "$work"; fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
status() { printf 'STATUS %s\n' "$*"; }

[[ ( $# == 3 || ( $# == 4 && $4 == debug-ui ) ) && ( $3 == fbdev || $3 == original ) ]] ||
  die "Usage: $0 SOURCE.img NEW-OUTPUT.img fbdev|original [debug-ui]"
(( EUID == 0 )) || die "Run as root, e.g. sudo -A $0 SOURCE.img NEW-OUTPUT.img fbdev"
for cmd in sha256sum realpath cp truncate sfdisk losetup e2fsck dumpe2fs mount umount \
  mkfs.vfat fsck.vfat chroot cpio gzip find mknod patch blkid findmnt sync; do
  command -v "$cmd" >/dev/null || die "Missing required command: $cmd"
done
[[ -f $diag_busybox && -r $diag_busybox ]] || die "Diagnostic BusyBox is missing: $diag_busybox"
[[ $(sha256sum -- "$diag_busybox" | cut -d ' ' -f 1) == "$expected_busybox" ]] ||
  die "Diagnostic BusyBox checksum does not match the archived binary."
[[ -f $1 && -r $1 ]] || die "Source must be a readable regular file."
source=$(realpath -e -- "$1")
parent=$(realpath -e -- "$(dirname -- "$2")") || die "Output directory does not exist."
name=$(basename -- "$2")
[[ $name != . && $name != .. && $name == *.img ]] || die "Output must have an .img filename."
output=$parent/$name
[[ ! -e $output && ! -L $output ]] || die "Output already exists; refusing to overwrite."
[[ $source != "$output" ]] || die "Source and output must be different files."

status "检查原始 GLU R6 镜像 SHA-256（只支持已验证的版本）"
[[ $(sha256sum -- "$source" | cut -d ' ' -f 1) == "$expected" ]] ||
  die "Unsupported or modified source image; SHA-256 does not match the validated GLU R6 image."
work=$(mktemp -d "$parent/.glu-installer.XXXXXXXX")
chmod 700 "$work"
mkdir "$work/root" "$work/esp"
status "复制原始镜像到独立工作文件"
cp --reflink=auto -- "$source" "$work/image.img"
[[ $(sha256sum -- "$work/image.img" | cut -d ' ' -f 1) == "$expected" ]] ||
  die "The copied image does not match the validated source."

# The input hash pins the MBR layout and both filesystem UUIDs to the tested image.
truncate -s $(((8097792 + 262144) * 512)) "$work/image.img"
printf 'start=7835648, size=262144, type=ef\nstart=8097792, size=262144, type=c\n' |
  sfdisk --append --no-reread "$work/image.img"
loop=$(losetup --find --show --partscan "$work/image.img")
for part in 1 2 3 4; do
  [[ -b ${loop}p$part ]] || die "Loop partition missing: ${loop}p$part"
done
status "仅在副本上恢复 ext3 日志并检查文件系统"
for part in 1 2; do
  result=0
  e2fsck -p "${loop}p$part" || result=$?
  (( result == 0 || result == 1 )) || die "Filesystem repair failed on partition $part (status $result)."
  e2fsck -fn "${loop}p$part" || die "Filesystem check failed on partition $part."
  features=$(dumpe2fs -h "${loop}p$part" 2>/dev/null) || die "Cannot inspect filesystem features."
  [[ $features != *needs_recovery* ]] || die "Partition $part still needs journal recovery."
done

if [[ $3 == fbdev ]]; then
  status "在副本中应用单屏 fbdev 配置并备份原文件"
  mount -t ext3 "${loop}p1" "$work/root"
  root_mounted=1
  config=$work/root/etc/X11/xorg.conf
  [[ -f $config && ! -e $config.pre-glu-r6-fbdev ]] || die "Xorg configuration or backup state is unexpected."
  cp -p -- "$config" "$config.pre-glu-r6-fbdev"
  patch --batch --forward "$config" "$root/../xorg-fbdev.patch"
  sync
  umount "$work/root"
  root_mounted=0
  e2fsck -fn "${loop}p1" || die "Modified root filesystem failed validation."
fi

status "在副本中应用无网卡免等待和 CJ 机型识别补丁"
mount -t ext3 "${loop}p2" "$work/root"
root_mounted=1
for script in deviceinit.sh applinit.sh; do
  target=$work/root/device/scripts/$script
  [[ -f $target && ! -L $target && ! -e $target.pre-glu ]] ||
    die "Unexpected script or backup state: $script"
  cp -p -- "$target" "$target.pre-glu"
done
patch --batch --forward --fuzz=0 -d "$work/root" -p1 -i "$root/../glu-no-host.patch"
# patch silently drops hunks that follow a malformed one, so confirm each change.
scripts=$work/root/device/scripts
for expected in 'deviceinit.sh:-o -z "$RESOLUTION"' 'applinit.sh:-a -z "$GLC_NO_NIC"' \
  'applinit.sh:[ -n "$GLC_NO_NIC" ] && break' 'applinit.sh:[ -z "$GLC_NO_NIC" ] &&'; do
  grep -qF -- "${expected#*:}" "$scripts/${expected%%:*}" ||
    die "Patch was not fully applied: $expected"
done
if [[ ${4:-} == debug-ui ]]; then
  status "在副本中启用 GLC_DEBUG 独立调试模式（跳过版本匹配检查，仅用于测试）"
  appl=$work/root/device/appl
  [[ -d $appl && ! -L $appl && ! -e $appl/GLC_DEBUG && ! -L $appl/GLC_DEBUG ]] ||
    die "Application directory or GLC_DEBUG state is unexpected."
  install -m 644 /dev/null "$appl/GLC_DEBUG"
fi
sync
umount "$work/root"
root_mounted=0
e2fsck -fn "${loop}p2" || die "Modified /usr/g filesystem failed validation."

status "从副本构建正常启动和安装 initramfs"
mount -t ext3 -o ro "${loop}p1" "$work/root"
root_mounted=1
mount -t ext3 -o ro "${loop}p2" "$work/root/usr/g"
g_mounted=1
SOURCE_ROOT="$work/root" OUTPUT="$work/normal.gz" \
  /bin/sh "$root/build-initramfs.sh"
SOURCE_ROOT="$work/root" NORMAL_INITRAMFS="$work/normal.gz" OUTPUT="$work/install.gz" \
  /bin/sh "$root/build-install-initramfs.sh"
gzip -t "$work/normal.gz" "$work/install.gz"
umount "$work/root/usr/g"
g_mounted=0
umount "$work/root"
root_mounted=0

status "创建 EFI 分区并写入启动文件"
mkfs.vfat -F 32 -n GLUBOOT "${loop}p3"
mkfs.vfat -F 32 -n GLULOG "${loop}p4"
fsck.vfat -n "${loop}p4"
mount -t vfat "${loop}p3" "$work/esp"
esp_mounted=1
mkdir -p "$work/esp/EFI/BOOT"
cp "$root/BOOT/BOOTX64.EFI" "$work/esp/EFI/BOOT/BOOTX64.EFI"
cp "$root/grub-glu-5332268-5r6.cfg" "$work/esp/EFI/BOOT/grub.cfg"
cp "$work/normal.gz" "$work/esp/EFI/BOOT/wrl-initramfs-3.10.62.cpio.gz"
cp "$work/install.gz" "$work/esp/EFI/BOOT/wrl-install-initramfs-3.10.62.cpio.gz"
sync
umount "$work/esp"
esp_mounted=0
fsck.vfat -n "${loop}p3"
mount -t vfat -o ro "${loop}p3" "$work/esp"
esp_mounted=1
cmp "$root/BOOT/BOOTX64.EFI" "$work/esp/EFI/BOOT/BOOTX64.EFI"
cmp "$root/grub-glu-5332268-5r6.cfg" "$work/esp/EFI/BOOT/grub.cfg"
cmp "$work/normal.gz" "$work/esp/EFI/BOOT/wrl-initramfs-3.10.62.cpio.gz"
cmp "$work/install.gz" "$work/esp/EFI/BOOT/wrl-install-initramfs-3.10.62.cpio.gz"
umount "$work/esp"
esp_mounted=0
for part in 1 2; do
  e2fsck -fn "${loop}p$part" || die "Final filesystem check failed on partition $part."
  features=$(dumpe2fs -h "${loop}p$part" 2>/dev/null) || die "Cannot inspect filesystem features."
  [[ $features != *needs_recovery* ]] || die "Partition $part needs journal recovery."
done
losetup -d "$loop"
loop=

status "计算完成镜像的 SHA-256"
hash=$(sha256sum -- "$work/image.img" | cut -d ' ' -f 1)
if [[ ${PKEXEC_UID:-${SUDO_UID:-0}} != 0 ]]; then
  owner=${PKEXEC_UID:-$SUDO_UID}
  [[ $owner =~ ^[0-9]+$ ]] || die "Invalid invoking user ID."
  chown "$owner:$(id -g "$owner")" "$work/image.img"
fi
chmod 600 "$work/image.img"
# link fails atomically if another process created the destination meanwhile.
ln -- "$work/image.img" "$output" || die "Cannot publish output without overwriting an existing file."
printf 'SHA-256: %s\n' "$hash"
printf 'Created: %s\n' "$output"
