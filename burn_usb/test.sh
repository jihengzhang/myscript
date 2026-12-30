#!/usr/bin/env bash
# 非破坏性测试：只使用临时文件和模拟设备，不打开任何块设备。
set -euo pipefail

dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$dir/img-writer.sh"
set +u
check_commands truncate mkfs.vfat sfdisk blkid
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT

die() { echo "FAIL: $*" >&2; exit 1; }

truncate -s 16M "$test_dir/filesystem.img" "$test_dir/disk.img"
mkfs.vfat "$test_dir/filesystem.img" >/dev/null
printf 'label: dos\nunit: sectors\nstart=2048,size=8192,type=c\n' | sfdisk "$test_dir/disk.img" >/dev/null
check_filesystem_image "$test_dir/filesystem.img"
if check_filesystem_image "$test_dir/disk.img" 2>/dev/null; then die '分区模式接受了整盘镜像'; fi
echo 'PASS: 分区模式只接受文件系统镜像'

mkfs.vfat --offset 2048 -n BOOTPART "$test_dir/disk.img" 4096 >/dev/null 2>&1
described=$(describe_image "$test_dir/disk.img")
[[ $described =~ ^$'IMAGE\ttable\tdos\t16777216\nPART\t1\t1048576\t4194304\tc\tvfat\tFAT12\tBOOTPART\t'[0-9A-F]{4}-[0-9A-F]{4}$'\tW95 FAT32 (LBA)'$ ]] ||
  die "整盘镜像分析错误：$described"
[[ $(describe_image "$test_dir/filesystem.img") == $'IMAGE\tfilesystem\t\t16777216\nPART\t0\t0\t16777216\t\tvfat\t'* ]] ||
  die '文件系统镜像分析错误'
truncate -s 1M "$test_dir/blank.img"
[[ $(describe_image "$test_dir/blank.img") == $'IMAGE\tunknown\t\t1048576' ]] || die '空白镜像分析错误'
echo 'PASS: 镜像内部结构分析'

# 裁剪后的 GPT 镜像应能重建出同样的分区表和引导代码。
truncate -s 64M "$test_dir/gpt.img"
printf 'label: gpt\nstart=2048,size=8192,name="EFI",type=U\nstart=10240,size=8193,name="data"\n' |
  sfdisk -q "$test_dir/gpt.img"
printf 'BOOTCODE' | dd of="$test_dir/gpt.img" conv=notrunc status=none
original=$(sfdisk -d "$test_dir/gpt.img" | sed '/^last-lba:/d')
length=$(( (10240 + 8193) * 512 ))
truncate -s "$length" "$test_dir/gpt.img"
rebuild_table "$test_dir/gpt.img" 67108864 "$length" 512 >/dev/null
[[ $(stat -c %s "$test_dir/gpt.img") == 10485760 ]] || die '裁剪后的 GPT 镜像大小错误'
[[ $(sfdisk -d "$test_dir/gpt.img" 2>&1 | sed '/^last-lba:/d') == "$original" ]] || die 'GPT 分区表未保持一致'
[[ $(head -c 8 "$test_dir/gpt.img") == BOOTCODE ]] || die '引导代码丢失'
echo 'PASS: 裁剪 GPT 镜像后重建分区表'

# 只含部分分区的镜像：分区表只保留选中的分区号和原位置。
for label in dos gpt; do
  image=$test_dir/multi-$label.img
  truncate -s 64M "$image"
  printf 'label: %s\nstart=2048,size=2048\nstart=4096,size=2048\nstart=6144,size=2048\n' "$label" |
    sfdisk -q "$image"
  kept=$(sfdisk -d "$image" | grep -E '[13] : start=' | sed 's/.*: //')
  truncate -s 4M "$image"
  rebuild_table "$image" 67108864 4194304 512 '1 3' >/dev/null
  [[ $(sfdisk -d "$image" 2>/dev/null | grep ' : start=' | sed 's/.*: //') == "$kept" &&
     $(sfdisk -d "$image" 2>/dev/null | grep -c 'img3 : start=') == 1 ]] || die "$label 分区过滤错误"
done
echo 'PASS: 只保留选中分区的分区表'

# 新分区规划：首个放得下的空位、指定或最小空号、MBR 限制、整批失败。
dump=$'label: dos\n/dev/x1 : start=2048, size=2048, type=c\n/dev/x2 : start=8192, size=2048, type=83'
[[ $(plan_partitions "$dump" 512 32768 dos 0 1048576 c 0 4194304 L) == $'3 4096 2048 c\n4 10240 8192 L' ]] ||
  die '新分区位置或编号错误'
! plan_partitions "$dump" 512 32768 dos 2 1048576 c >/dev/null 2>&1 || die '已占用的分区号未拒绝'
! plan_partitions "$dump" 512 32768 dos 0 1048576 c 0 1048576 c 0 1048576 c >/dev/null 2>&1 || die 'MBR 超过 4 个分区未拒绝'
! plan_partitions "$dump" 512 32768 dos 0 16777216 c >/dev/null 2>&1 || die '空间不足未拒绝'
! plan_partitions $'/dev/x1 : start=2048, size=2, type=5' 512 32768 dos 0 1048576 c >/dev/null 2>&1 || die '扩展分区盘未拒绝'
[[ -z $(plan_partitions $'last-lba: 32734' 512 32768 gpt 0 15728640 L 2>/dev/null) ]] || die 'GPT 尾部备份区被占用'
[[ $(plan_partitions '' 512 32768 gpt 2 14680064 L) == '2 2048 28672 L' ]] || die '空 GPT 盘规划错误'
[[ $(region_from=12288 region_to=16384 plan_partitions "$dump" 512 32768 dos 0 1048576 c) == '3 12288 2048 c' ]] ||
  die '未建在所选空闲区域'
! region_from=4096 region_to=8192 plan_partitions "$dump" 512 32768 dos 0 3145728 c >/dev/null 2>&1 || die '超出所选空闲区域未拒绝'
echo 'PASS: 新建分区规划'

progress=$(printf '1+0 records in\n1+0 records out\n50 bytes copied, 1 s\r100 bytes (100 B) copied, 2 s\n' |
  report_progress 100 2>&1)
[[ $progress == $'PROGRESS 50\nPROGRESS 100' ]] || die "进度解析错误：$progress"
echo 'PASS: dd 进度解析'

# 单文件包解出的脚本应与源文件一致。
bash "$dir/pack.sh" "$test_dir/packed.bin" >/dev/null
# 重新打包须换成新文件，不能原地改写正在运行的旧包；启动脚本运行后立即退出。
exec 9< "$test_dir/packed.bin"
bash "$dir/pack.sh" "$test_dir/packed.bin" >/dev/null
[[ ! /proc/self/fd/9 -ef $test_dir/packed.bin ]] || die '重新打包原地覆盖了旧文件'
exec 9<&-
[[ $(tail -n 1 "$test_dir/packed.bin") == *'; exit' ]] || die '启动脚本运行后未立即退出'
mkdir "$test_dir/extracted"
sed "s|^bash \"\$work/img-writer.sh\"; exit\$|cp -a \"\$work\"/. \"$test_dir/extracted\"|" \
  "$test_dir/packed.bin" > "$test_dir/extract.sh"
if bash "$test_dir/extract.sh" 2>/dev/null; then
  cmp "$dir/gui.tcl" "$test_dir/extracted/gui.tcl" &&
    cmp "$dir/img-writer.sh" "$test_dir/extracted/img-writer.sh" || die '打包内容不一致'
  for name in EFI/build-install-image.sh EFI/build-initramfs.sh EFI/build-install-initramfs.sh \
    EFI/install-to-local-disk.sh EFI/update_os.sh EFI/ab-menu.sh \
    EFI/grub-glu-5332268-5r6.cfg EFI/BOOT/BOOTX64.EFI \
    initramfs/init initramfs/install-init xorg-fbdev.patch EFI/installer-version glu-no-host.patch \
    GLU_Diagnosis/src/busybox/busybox-i386 touch/glu-touch; do
    cmp "$dir/../GLU_DCU_OS/$name" "$test_dir/extracted/GLU_DCU_OS/$name" || die "构建素材不一致：$name"
  done
  [[ -x $test_dir/extracted/GLU_DCU_OS/EFI/build-initramfs.sh ]] || die '打包后构建脚本不可执行'
  echo 'PASS: 单文件打包'
else
  echo 'SKIP: 缺少运行依赖，未测试单文件打包'
fi

for mount in / /boot/efi /home /usr '[SWAP]' /run/live/medium; do
  is_system_mount "$mount" || die "$mount 未识别为系统挂载点"
done
for mount in /media/u/GLUBOOT '/run/media/u/My Disk' /mnt/usb /home/u/usb; do
  ! is_system_mount "$mount" || die "$mount 被误判为系统挂载点"
done

mounted='/media/u/My\x20Disk\x0a/media/u/My\x20Disk/nested'
: > "$test_dir/umount.log"
lsblk() { printf '%s\n' "$mounted"; }
umount() {
  printf '%s\n' "$2" >> "$test_dir/umount.log"
  [[ $2 != */My\ Disk ]] || mounted=
}
unmount_target /dev/fake >/dev/null
[[ $(<"$test_dir/umount.log") == $'/media/u/My Disk/nested\n/media/u/My Disk' ]] || die '卸载顺序或路径错误'
mounted=/media/u/busy
umount() { return 32; }
if unmount_target /dev/fake >/dev/null 2>&1; then die '卸载失败未报错'; fi
mounted=/boot
umount() { die '尝试卸载系统挂载点'; }
if unmount_target /dev/fake >/dev/null 2>&1; then die '系统挂载点未拒绝'; fi
unset -f lsblk umount
echo 'PASS: 卸载顺序、卸载失败和系统挂载点保护'

(
  inspect_disk() { disk_serial=SERIAL; }
  lsblk() { [[ ${*: -1} == /dev/other1 ]] && echo other || echo fake; }
  state=$test_dir/state
  mounts_of() { cat "$state"; }
  udisksctl() {
    printf '%s %s\n' "$1" "$3" >> "$test_dir/udisks.log"
    if [[ $1 == mount ]]; then echo /media/u/a > "$state"; else sed -i 1d "$state"; fi
  }
  : > "$state"
  volume_action mount /dev/fake SERIAL /dev/fake1
  volume_action mount /dev/fake SERIAL /dev/fake1
  printf '/media/u/a\n/media/u/b\n' > "$state"
  volume_action unmount /dev/fake SERIAL /dev/fake1
  ! volume_action unmount /dev/fake CHANGED /dev/fake1 2>/dev/null || die '序列号变化未拒绝'
  ! volume_action mount /dev/fake SERIAL /dev/other1 2>/dev/null || die '其他磁盘的分区未拒绝'
  [[ $(<"$test_dir/udisks.log") == $'mount /dev/fake1\nunmount /dev/fake1\nunmount /dev/fake1' ]] ||
    die "udisks 调用错误：$(<"$test_dir/udisks.log")"
)
echo 'PASS: 挂载、多处卸载和目标身份检查'

(
  inspect_disk() { disk_serial=SERIAL; }
  lsblk() {
    if [[ $2 == NAME ]]; then printf '/dev/fake\n/dev/fake1\n'; else echo fake; fi
  }
  mounts_of() { cat "$test_dir/state.${1##*/}" 2>/dev/null || true; }
  sleep() { :; }
  sync() { :; }
  udisksctl() {
    echo "$1 $3" >> "$test_dir/eject.log"
    if [[ $1 == unmount ]]; then : > "$test_dir/state.${3##*/}"; return 0; fi
    # 第一次断电前模拟桌面自动重新挂载。
    [[ -e $test_dir/retried ]] && return 0
    : > "$test_dir/retried"
    echo /media/u/a > "$test_dir/state.fake1"
    return 1
  }
  echo /media/u/a > "$test_dir/state.fake1"
  eject_disk /dev/fake SERIAL || die '弹出失败'
  [[ $(<"$test_dir/eject.log") == $'unmount /dev/fake1\npower-off /dev/fake\nunmount /dev/fake1\npower-off /dev/fake' ]] ||
    die "弹出调用错误：$(<"$test_dir/eject.log")"
  : > "$test_dir/eject.log"
  ! eject_disk /dev/fake CHANGED >/dev/null 2>&1 || die '序列号变化时不应弹出'
  [[ ! -s $test_dir/eject.log ]] || die '序列号变化时不应操作设备'
)
echo 'PASS: 安全弹出：卸载、重试和身份检查'

if [[ -z ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]] || ! command -v wish >/dev/null; then
  echo 'SKIP: 没有图形会话或 wish，未测试界面'
  exit 0
fi

# 界面使用假设备和假 pkexec；--save 仍执行真实脚本。
cp "$dir/gui.tcl" "$test_dir/"
cp "$dir/img-writer.sh" "$test_dir/real.sh"
cat > "$test_dir/img-writer.sh" <<'EOF'
if [[ $1 == --image ]]; then
  exec bash "$(dirname "$0")/real.sh" "$@"
fi
if [[ $1 == --eject ]]; then
  echo "$2 $3" >> "$(dirname "$0")/ejected.log"
  [[ ! -e $(dirname "$0")/busy ]] || { echo 'device is busy' >&2; exit 1; }
  exit 0
fi
if [[ $1 == --volume ]]; then
  shift
  echo "$*" >> "$(dirname "$0")/volume.log"
  [[ $1 != unmount ]] || { echo 'target is busy' >&2; exit 1; }
  exit 0
fi
if [[ $1 == --save || $1 == --save-multi ]]; then
  # 真实脚本会重置 PATH，这里在 source 之后再放入假 pkexec。
  source "$(dirname "$0")/real.sh"
  PATH="$(dirname "$0"):$PATH"
  main "$@"
  exit
fi
printf '错误：/dev/fakeB 设备没有可用序列号\n' >&2
printf 'TARGET\t/dev/fake\t/dev/fake\tSERIAL\t/sys/fake\t1048576000\t512\t1\t1048576000\tdisk\tdisk\tTest Disk\t/media/u/My Disk\n'
printf 'INFO\t/dev/fake\t\t\t\t\t\t\tdos\t0\n'
printf 'TARGET\t/dev/fake2\t/dev/fake\tSERIAL\t/sys/fake\t1048576000\t512\t1\t1048576\t1048576\tuuid-2\tTest Disk\t\n'
printf 'INFO\t/dev/fake2\tvfat\tFAT32\tGLUDIAG\tAAAA-0002\t0xc\tW95 FAT32 (LBA)\tdos\t1048576\n'
printf 'TARGET\t/dev/fake1\t/dev/fake\tSERIAL\t/sys/fake\t1048576000\t512\t1\t134217728\t2048\tuuid-1\tTest Disk\t/media/u/My Disk\n'
printf 'INFO\t/dev/fake1\tvfat\tFAT32\tGLUBOOT\tAAAA-0001\t0xef\tEFI (FAT-12/16/32)\tdos\t2048\n'
printf 'TARGET\t/dev/other\t/dev/other\tSERIAL2\t/sys/other\t1048576\t512\t2\t1048576\tdisk\tdisk\tOther Disk\t\n'
EOF
cat > "$test_dir/pkexec" <<EOF
#!/bin/sh
printf '%s\n' "\$@" > "$test_dir/args"
[ -e "$test_dir/deny" ] && { echo 'authorization declined' >&2; exit 126; }
if [ "\$2" = "$test_dir/mock-builder.sh" ] && [ ! -e "$test_dir/no-output" ]; then
  cp "\$3" "\$4"
fi
case "\$3" in
--read-multi)
  cat "$test_dir/multisrc.img"
  echo "READ-SHA-256: \$(sha256sum < "$test_dir/multisrc.img" | cut -d' ' -f1)" >&2 ;;
--read)
  head -c 1048576 /dev/zero
  echo "READ-SHA-256: \$(head -c 1048576 /dev/zero | sha256sum | cut -d' ' -f1)" >&2 ;;
*)
  echo 'STATUS mock writing'
  echo 'PROGRESS 40'
  printf 'SHA-256: %064d\n' 0 ;;
esac
EOF
chmod +x "$test_dir/pkexec"
truncate -s 512K "$test_dir/small.img"
truncate -s 16M "$test_dir/twopart.img"
printf 'label: dos\nunit: sectors\nstart=2048,size=2048,type=c\nstart=4096,size=16384,type=83\n' |
  sfdisk "$test_dir/twopart.img" >/dev/null
# 长度等于模拟分区 /dev/fake2 的末尾。
cp "$test_dir/twopart.img" "$test_dir/multisrc.img"
truncate -s 537919488 "$test_dir/multisrc.img"
truncate -s 1M "$test_dir/same.img"
mkfs.vfat "$test_dir/same.img" >/dev/null
cat > "$test_dir/driver.tcl" <<'EOF'
set dir [lindex $argv 0]
source -encoding utf-8 [file join $dir gui.tcl]
wm withdraw .
set boxes {}
proc tk_messageBox {args} {
    lappend ::boxes $args
    return [expr {[dict exists $args -type] ? $::answer : "ok"}]
}
proc check {condition message} {
    if {![uplevel 1 [list expr $condition]]} { puts "FAIL: $message"; exit 1 }
}
proc run {} {
    set ::boxes {}
    start
    while {$::busy} { vwait busy }
}
proc mapText {} {
    set result {}
    foreach id [.f.map find all] {
        if {[.f.map type $id] eq "text"} { lappend result [.f.map itemcget $id -text] }
    }
    return $result
}
proc details {} {
    set result ""
    for {set row 0} {$row < 6} {incr row} {
        append result "[.f.details.name$row cget -text]=[.f.details.value$row get];"
    }
    return $result
}
check {[.f.device current] == 0} "启动时未选中第一个磁盘"
.f.device set ""
refresh
check {[.f.device current] == -1} "运行中有多个磁盘时不应自动挑选"
.f.device current 0
chooseDisk
set answerImage [file join $dir disk.img]
proc tk_getSaveFile {args} { return $::answerImage }
chooseImage
set imagePath ""
restoreImage
check {$imagePath eq $answerImage && [string match "整盘镜像*" [.f.imageInfo cget -text]]} "未恢复上次打开的镜像"
check {[string match "*挂载=已挂载于 /media/u/My Disk*分区表*" [details]] || [string match "*分区表=MBR*挂载=已挂载于 /media/u/My Disk*" [details]]} "整盘信息错误"
check {[llength [mapText]] == 4} "分区图应有两个分区和两段空闲空间"
check {[string match "GLUBOOT*分区 1*已挂载" [lindex [mapText] 0]] && [string match "GLUDIAG*分区 2*" [lindex [mapText] 2]]} "分区未按起始位置排列"
set mode partition
showSelection
check {[selectedTarget] eq {}} "未点选分区时不应有目标"
selectPartition /dev/fake2
check {[string match "*设备=/dev/fake2;*卷标=GLUDIAG;UUID=AAAA-0002;分区类型=W95 FAT32 (LBA);*" [details]]} "分区信息错误"
refresh
check {[dict get [selectedTarget] target] eq "/dev/fake2" && [dict get [selectedTarget] uuid] eq "uuid-2"} "刷新后分区选择丢失"
set mode disk
showSelection
# 挂载/卸载按钮：整盘模式处理全部分区，分区模式只处理选中项。
proc volume {action} {
    .f.volume.$action invoke
    while {$::busy} { vwait busy }
}
proc enabled {action} { expr {![.f.volume.$action instate disabled]} }
check {[enabled mount] && [enabled unmount]} "整盘模式应可挂载和卸载"
volume mount
selectPartition /dev/fake2
check {[enabled mount] && ![enabled unmount]} "未挂载分区的按钮状态错误"
selectPartition /dev/fake1
check {![enabled mount] && [enabled unmount]} "已挂载分区的按钮状态错误"
volume unmount
check {[string trim [exec cat [file join $dir volume.log]]] eq "mount /dev/fake SERIAL /dev/fake2\nunmount /dev/fake SERIAL /dev/fake1"} "挂载/卸载目标错误"
check {$statusText eq "卸载失败" && [string match "*target is busy*" [lindex $boxes end]]} "卸载失败未提示原因"
set mode disk
showSelection
check {[string match "*没有可用序列号*" [.f.log get 1.0 end]]} "未说明被跳过的磁盘"
set imagePath [file join $dir disk.img]
analyzeImage
check {[string match "整盘镜像*MBR*1 个分区*" [.f.imageInfo cget -text]]} "整盘镜像说明错误"
set imagePath [file join $dir filesystem.img]
analyzeImage
check {[string match "单个文件系统镜像*" [.f.imageInfo cget -text]] && $imageKind eq "filesystem"} "文件系统镜像说明错误"
set imagePath [file join $dir small.img]
analyzeImage

set answer no
run
check {![file exists [file join $dir args]]} "取消确认后仍启动了写入"
check {[string match "*将先卸载*" [lindex $boxes 0]]} "确认框未提示卸载"

set answer yes
run
check {[dict get [lindex $boxes end] -icon] eq "info"} "成功时未显示完成框"
check {[string match "*已安全弹出，可以拔出*" [lindex $boxes end]] && [string trim [exec cat [file join $dir ejected.log]]] eq "/dev/fake SERIAL"} "写入后未安全弹出"
close [open [file join $dir busy] w]
run
check {[dict get [lindex $boxes end] -icon] eq "warning" && [string match "*弹出失败*device is busy*" [lindex $boxes end]]} "弹出失败未提示"
file delete [file join $dir busy]
check {[llength [split [string trim [exec cat [file join $dir args]]] \n]] == 17} "写入参数数量错误"

# 从双分区镜像中选取一个分区写到 1 MiB 的目标分区。
loadImage [file join $dir twopart.img]
selectPartition /dev/fake2
check {$imagePart eq ""} "多分区镜像不应自动选择来源"
set boxes {}
file delete [file join $dir args]
start
check {[string match "*点选要写入的分区*" [lindex $boxes end]]} "未提示选择来源分区"
selectImagePart 2
check {[string match "*分区 2，起始于*" [.f.imageDetails.value0 get]] && [.f.imageDetails.value5 get] eq "Linux"} "镜像分区信息错误"
start
check {[string match "*镜像分区 2*大于目标*无法写入*" [lindex $boxes end]] && ![file exists [file join $dir args]]} "超大分区未拒绝"
selectImagePart 1
run
check {[string match "*/dev/fake2\n*\n1048576\n1048576" [string trim [exec cat [file join $dir args]]]]} "分区偏移或长度错误"

# 单击替换选择，Ctrl 单击增减；多个分区按分区号对应。
selectPartition /dev/fake1 1
check {[llength [selectedPartitions]] == 2 && [string match "*已选=2 个分区*" [details]]} "Ctrl 未能多选设备分区"
set boxes {}
file delete [file join $dir args]
start
check {[string match "*相同的分区号*" [lindex $boxes end]]} "分区号不一致未拒绝"
selectImagePart 2 1
check {$imagePart eq {1 2} && [.f.imageDetails.value0 get] eq "镜像分区 1、2"} "Ctrl 未能多选镜像分区"
start
check {[string match "*未写入任何数据*大于目标*" [lindex $boxes end]] && ![file exists [file join $dir args]]} "超大分区应整批拒绝"
selectImagePart 2 1
selectImagePart 1 1
check {$imagePart eq ""} "Ctrl 未能取消选择"
selectPartition /dev/fake2
check {[selectedPartitions] ne {} && [llength [selectedPartitions]] == 1} "单击应只保留一个分区"
set mode disk
loadImage [file join $dir small.img]

close [open [file join $dir deny] w]
file delete [file join $dir ejected.log]
run
check {[dict get [lindex $boxes end] -icon] eq "error"} "授权被拒绝时未报错"
check {$statusText eq "失败"} "授权被拒绝时状态错误"

# 读取：假 pkexec 向 stdout 输出数据，走真实的 --save 流程。
file delete [file join $dir deny]
set output [file join $dir backup.img]
proc tk_getSaveFile {args} { return $::output }
set answer yes
set boxes {}
selectPartition /dev/fake2
# 指定尚不存在的文件：空白分区图，只能读取。
chooseImage
check {$imagePath eq $output && $imageKind eq "new" && ![file exists $output]} "未能指定新文件"
check {[.f.buttons.start instate disabled] && ![.f.buttons.read instate disabled]} "新文件时应只能读取"
check {[.f.imageMap itemcget [lindex [.f.imageMap find all] end] -text] eq "空白文件"} "未显示空白文件分区图"
proc tk_getSaveFile {args} { error "已指定文件，不应再弹框" }
startRead
while {$busy} { vwait busy }
check {$imageKind ne "new" && ![.f.buttons.start instate disabled] && [recall $lastImageFile] eq $output} "读取后未载入新镜像"
check {[dict get [lindex $boxes end] -icon] eq "info"} "读取成功时未显示完成框"
check {![file exists [file join $dir ejected.log]]} "读取或授权失败后不应弹出"
check {[recall $lastSaveFile] eq $dir} "未记住读取保存目录"
check {[file size $output] == 1048576} "镜像文件大小错误"
check {[string match "*--read\npartition\n/dev/fake\n/dev/fake2\n*" [exec cat [file join $dir args]]]} "未读取点选的分区"

close [open [file join $dir deny] w]
file delete $output
loadImage $output
startRead
while {$busy} { vwait busy }
check {$statusText eq "失败"} "读取授权被拒绝时状态错误"
check {![file exists $output] && [llength [glob -nocomplain $output.*]] == 0} "读取失败后残留文件"

# 已有文件：结构不一致要求改名；一致则提示覆盖。
file delete [file join $dir deny]
loadImage [file join $dir twopart.img]
set names [list [file join $dir same.img]]
proc tk_getSaveFile {args} {
    set ::names [lassign $::names name]
    return $name
}
selectPartition /dev/fake2
set boxes {}
set answer no
startRead
check {[string match "*结构与 /dev/fake2 不一致*更改文件名*" [lindex $boxes 0]]} "结构不一致时未要求改名"
check {[string match "*确认覆盖文件*" [lindex $boxes end]] && !$busy} "结构一致时未提示覆盖"
check {[file size [file join $dir twopart.img]] == 16777216} "原文件被改动"
set answer yes
startRead
while {$busy} { vwait busy }
check {[dict get [lindex $boxes end] -icon] eq "info"} "覆盖读取失败"
set mode disk
check {![sameLayout [file join $dir same.img] [selectedTarget]]} "单分区文件不应匹配整盘"
check {[trimLength [selectedTarget]] == 1048576 * 512 + 1048576} "裁剪长度应为最后一个分区末尾"
set trim 0
check {[trimLength [selectedTarget]] == 0} "未勾选时应读取整盘"

# 多选读取：一个带分区表的镜像。
set mode partition
selectPartition /dev/fake1
selectPartition /dev/fake2 1
set imagePath ""
set output [file join $dir multi.img]
proc tk_getSaveFile {args} { return $::output }
set boxes {}
startRead
while {$busy} { vwait busy }
check {[dict get [lindex $boxes end] -icon] eq "info" && [file exists $output]} "多分区读取失败"
check {[file size $output] == 537919488 && [llength $imageParts] == 2} "多分区镜像内容错误"
check {[string match "*--read-multi\n/dev/fake\n*\n/dev/fake1\n134217728\n2048\nuuid-1\n/dev/fake2\n1048576\n1048576\nuuid-2" [string trim [exec cat [file join $dir args]]]]} "多分区读取参数错误"

# 删除和新建：确认后以正确参数调用后端。
proc runArgs {command} {
    file delete [file join $::dir args]
    set ::boxes {}
    $command
    while {$::busy} { vwait busy }
    if {![file exists [file join $::dir args]]} { return "" }
    return [string trim [exec cat [file join $::dir args]]]
}
set mode partition
selectPartition /dev/fake2
set answer no
check {[runArgs deletePartitions] eq ""} "取消后仍删除了分区"
set answer yes
check {[string match "*--delete\n/dev/fake\n*\n/dev/fake2\n1048576\n1048576\nuuid-2" [runArgs deletePartitions]]} "删除参数错误"
set mode disk
showSelection
check {[.f.volume.delete instate disabled] && [.f.volume.create instate disabled]} "整盘模式的分区按钮状态错误"
selectPartition /dev/fake2
check {[.f.volume.create instate disabled]} "选中分区时不应可新建"
selectGap 135266304 536870912
check {![.f.volume.create instate disabled] && [.f.volume.delete instate disabled] && [string match "已选=空闲空间;*" [details]]} "选中空闲空间后应可新建"
loadImage [file join $dir twopart.img]
selectImagePart 2
set asked {}
proc askSize {default minimum} { set ::asked [list $default $minimum]; return $default }
# fake 盘已有分区 1、2，沿用不了编号 2 时自动取空号。
check {[string match "*--create\n/dev/fake\n*\ndos\n135266304\n536870912\n0\n8388608\n83" [runArgs createPartitions]] && $asked eq {8 8}} "新建参数错误"
selectImagePart 1 1
selectGap 135266304 536870912
check {[runArgs createPartitions] eq "" && [string match "*编号已被占用*" [lindex $boxes end]]} "批量新建编号冲突未拒绝"
puts "PASS: 界面的烧录和读取流程，取消、成功和授权失败处理正确"

# 构建入口传递源文件、输出路径和显示选项，不连接任何真实设备。
set installerBuilder [file join $dir mock-builder.sh]
close [open $installerBuilder w]
set stream [open [file join $dir installer-version] w]; puts $stream 8; close $stream
loadImage [file join $dir small.img]
set buildSource $imagePath
set output [file join $dir installer.img]
proc tk_getSaveFile {args} { set ::initialName [dict get $args -initialfile]; return $::output }
set answer yes
set args [runArgs buildInstaller]
check {$initialName eq "small_install_debugui_v8.img"} "默认文件名未带版本号"
check {[string match "*/bin/bash\n$installerBuilder\n$buildSource\n$output\nfbdev\ndebug-ui" $args]} "构建参数错误"
check {$statusText eq "完成：已生成镜像" && [dict get [lindex $boxes end] -icon] eq "info"} "构建完成状态错误"
check {$imagePath eq $output && $mode eq "disk" && [file exists $output]} "构建完成未选中新镜像和整盘模式"
check {[string trim [exec cat $lastImageFile]] eq $output} "构建完成未记住新镜像"
check {[dict get [lindex $boxes 2] -title] eq "构建 GLU v8 安装测试镜像" &&
       [string match "*OS-A（Main）*OS-B（Backup）*10 GB*剩余硬盘空间不分配*" [dict get [lindex $boxes 2] -detail]]} "构建确认未说明版本和 A/B 布局"
file delete $output
loadImage $buildSource
set answer no
check {[runArgs buildInstaller] eq ""} "取消构建确认后仍启动进程"
close [open $output w]
set answer yes
check {[runArgs buildInstaller] eq "" && [string match "*输出文件已存在*" [lindex $boxes end]]} "构建时未拒绝已有输出"
file delete $output
set debugAnswer no
proc tk_messageBox {args} {
    lappend ::boxes $args
    if {[dict get $args -title] eq "UI 调试模式"} { return $::debugAnswer }
    return [expr {[dict exists $args -type] ? $::answer : "ok"}]
}
set args [runArgs buildInstaller]
check {$initialName eq "small_install_v8.img" &&
       [string match "*/bin/bash\n$installerBuilder\n$buildSource\n$output\nfbdev" $args]} "正常 v8 构建参数错误"
file delete $output
loadImage $buildSource
close [open [file join $dir no-output] w]
runArgs buildInstaller
check {$statusText eq "失败" && $imagePath eq $buildSource &&
       [string match "*未生成输出镜像*" [.f.log get 1.0 end]]} "未生成镜像时错误报告成功或改变来源"
file delete [file join $dir no-output]
close [open [file join $dir deny] w]
runArgs buildInstaller
check {$statusText eq "失败" && [dict get [lindex $boxes end] -icon] eq "error"} "构建授权失败未提示"
puts "PASS: 安装镜像构建入口、取消和授权失败"
exit 0
EOF
XDG_CONFIG_HOME="$test_dir/config" PATH="$test_dir:$PATH" timeout 60 wish -encoding utf-8 "$test_dir/driver.tcl" "$test_dir"
