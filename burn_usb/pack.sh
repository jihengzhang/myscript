#!/usr/bin/env bash
# 把界面和后端打包成一个可复制到其他机器运行的文件。用法：bash pack.sh [输出文件]
set -euo pipefail

dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
output=${1:-$dir/dist/img-writer.bin}
mkdir -p -- "$(dirname -- "$output")"
# 先写临时文件再改名：bash 边执行边读脚本，原地覆盖会让正在运行的旧包读到错乱内容。
temp=$(mktemp "$output.XXXXXX")
trap 'rm -f -- "$temp"' EXIT

{
  cat <<'EOF'
#!/usr/bin/env bash
# IMG 烧录工具（单文件版，由 pack.sh 生成）。版权所有 © 2026 GE Healthcare
set -eu
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

[[ $# -eq 0 ]] || { echo '此工具不接受命令行参数。' >&2; exit 1; }
missing=()
for command in wish pkexec lsblk blkid sfdisk wipefs base64; do
  command -v "$command" >/dev/null 2>&1 || missing+=("$command")
done
if (( ${#missing[@]} )); then
  echo "缺少程序：${missing[*]}" >&2
  echo 'Ubuntu/Debian：sudo apt install tk fdisk util-linux（pkexec 在 policykit-1 或 pkexec 包）' >&2
  echo 'Fedora/RHEL：sudo dnf install tk polkit util-linux' >&2
  exit 1
fi
lsblk -dno MOUNTPOINTS >/dev/null 2>&1 || {
  echo '此系统的 util-linux 版本过旧（需要 2.37 或更新）。' >&2; exit 1;
}

work=$(mktemp -d "${TMPDIR:-/tmp}/img-writer.XXXXXX") || exit 1
trap 'rm -rf -- "$work"' EXIT
EOF
  for name in gui.tcl img-writer.sh; do
    printf 'cat > "$work/%s" <<'\''__IMG_WRITER_EOF__'\''\n' "$name"
    cat -- "$dir/$name"
    printf '__IMG_WRITER_EOF__\n'
  done
  for name in EFI/build-install-image.sh EFI/build-initramfs.sh EFI/build-install-initramfs.sh \
    EFI/install-to-local-disk.sh EFI/update_os.sh EFI/ab-menu.sh \
    EFI/grub-glu-5332268-5r6.cfg EFI/installer-version \
    initramfs/init initramfs/install-init; do
    printf 'mkdir -p -- "$work/GLU_DCU_OS/%s"\n' "$(dirname -- "$name")"
    printf 'cat > "$work/GLU_DCU_OS/%s" <<'\''__IMG_WRITER_EOF__'\''\n' "$name"
    cat -- "$dir/../GLU_DCU_OS/$name"
    printf '__IMG_WRITER_EOF__\n'
  done
  for name in EFI/BOOT/BOOTX64.EFI xorg-fbdev.patch glu-no-host.patch \
    GLU_Diagnosis/src/busybox/busybox-i386 touch/glu-touch; do
    printf 'mkdir -p -- "$work/GLU_DCU_OS/%s"\n' "$(dirname -- "$name")"
    printf 'base64 -d > "$work/GLU_DCU_OS/%s" <<'\''__IMG_WRITER_EOF__'\''\n' "$name"
    base64 "$dir/../GLU_DCU_OS/$name"
    printf '__IMG_WRITER_EOF__\n'
  done
  printf 'chmod 755 "$work/GLU_DCU_OS/EFI/build-initramfs.sh"\n'
  printf 'bash "$work/img-writer.sh"; exit\n'
} > "$temp"
chmod 755 -- "$temp"
mv -f -- "$temp" "$output"
printf '已生成 %s\n' "$output"
