#!/usr/bin/env bash
# 无参数：启动图形界面；--list / --image / --volume / --write[-multi] / --save[-multi] / --delete / --create 供界面调用，--read[-multi] 供保存时提权调用。
set -uo pipefail

PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

fail() {
  printf '错误：%s\n' "$*" >&2
  return 1
}

check_commands() {
  local command
  for command in "$@"; do
    command -v "$command" >/dev/null 2>&1 || {
      fail "缺少必要程序：$command"
      return 1
    }
  done
}

# 每行输出一个挂载点（交换分区为 [SWAP]），并还原 lsblk 的 \x20 等转义。
mounts_of() {
  local raw line
  raw=$(lsblk -nrpo MOUNTPOINTS -- "$1") || return 1
  while IFS= read -r line; do
    [[ -z $line ]] || printf '%b\n' "$line"
  done <<< "$raw"
}

# 系统在用的挂载点：所在磁盘一律不能写，更不能自动卸载。
is_system_mount() {
  case $1 in
    /|/usr|/usr/*|/boot|/boot/*|/var|/var/*|/home|/etc|/nix|/nix/*) return 0 ;;
    /cdrom|/run/live/*|/run/initramfs/*|'[SWAP]') return 0 ;;
    *) return 1 ;;
  esac
}

inspect_disk() {
  local device=$1 name ro type transport types mount
  [[ $device =~ ^/dev/[a-zA-Z0-9._-]+$ && -b $device ]] || {
    fail "设备不存在或不是整个块设备：$device"; return 1;
  }
  name=${device#/dev/}
  type=$(lsblk -dnro TYPE -- "$device") || { fail "无法读取设备类型：$device"; return 1; }
  transport=$(lsblk -dnro TRAN -- "$device") || { fail "无法读取设备接口：$device"; return 1; }
  ro=$(lsblk -dnro RO -- "$device") || { fail "无法读取设备的只读状态：$device"; return 1; }
  [[ $type == disk && $transport == usb && $ro == 0 ]] || {
    fail "仅支持可写的 USB 整盘：$device"; return 1;
  }
  disk_serial=$(lsblk -dnro SERIAL -- "$device") || { fail "无法读取设备序列号：$device"; return 1; }
  [[ -n $disk_serial ]] || { fail "设备没有可用序列号，无法安全确认身份：$device"; return 1; }
  disk_model=$(lsblk -dno MODEL -- "$device") || { fail "无法读取设备型号：$device"; return 1; }
  disk_model=${disk_model%"${disk_model##*[![:space:]]}"}
  disk_size=$(lsblk -bdnro SIZE -- "$device") || { fail "无法读取设备容量：$device"; return 1; }
  [[ $disk_size =~ ^[0-9]+$ && $disk_size -gt 0 ]] || {
    fail "设备容量无效（读卡器可能没有插卡）：$device"; return 1;
  }
  disk_path=$(readlink -f "/sys/class/block/$name/device") || {
    fail "无法读取设备拓扑：$device"; return 1;
  }
  disk_sector=$(<"/sys/class/block/$name/queue/logical_block_size") || {
    fail "无法读取设备扇区大小：$device"; return 1;
  }
  [[ $disk_sector =~ ^[0-9]+$ && $disk_sector -gt 0 ]] || {
    fail "设备扇区大小无效：$device"; return 1;
  }
  if [[ -r /sys/class/block/$name/diskseq ]]; then
    disk_seq=$(<"/sys/class/block/$name/diskseq")
  else
    disk_seq=unavailable
  fi
  types=$(lsblk -nro TYPE -- "$device") || { fail "无法检查设备的子设备：$device"; return 1; }
  while IFS= read -r type; do
    [[ $type == disk || $type == part ]] || {
      fail "$device 上有正在使用的映射设备（$type），请先关闭加密卷、LVM 或 RAID。"; return 1;
    }
  done <<< "$types"
  disk_mounts=$(mounts_of "$device") || { fail "无法检查设备挂载状态：$device"; return 1; }
  while IFS= read -r mount; do
    if is_system_mount "$mount"; then
      fail "$device 正被系统使用（$mount），禁止写入。"; return 1
    fi
  done <<< "$disk_mounts"
}

check_same_disk() {
  local device=$1 expected_serial=$2 expected_path=$3 expected_size=$4
  local expected_sector=$5 expected_seq=$6
  inspect_disk "$device" || return 1
  [[ $disk_serial == "$expected_serial" && $disk_path == "$expected_path" &&
     $disk_size == "$expected_size" && $disk_sector == "$expected_sector" &&
     $disk_seq == "$expected_seq" ]] || {
    fail "U 盘身份或状态已变化，停止操作：$device"; return 1;
  }
}

inspect_target() {
  local mode=$1 device=$2 target=$3 name type parent ro
  if [[ $mode == disk && $target == "$device" ]]; then
    target_size=$disk_size
    target_start=disk
    target_uuid=disk
    return 0
  fi
  [[ $mode == partition && $target =~ ^/dev/[a-zA-Z0-9._-]+$ && -b $target ]] || {
    fail "目标分区无效：$target"; return 1;
  }
  name=${target#/dev/}
  type=$(lsblk -dnro TYPE -- "$target") || { fail "无法读取分区类型：$target"; return 1; }
  parent=$(lsblk -dnro PKNAME -- "$target") || { fail "无法读取分区所属磁盘：$target"; return 1; }
  ro=$(lsblk -dnro RO -- "$target") || { fail "无法读取分区只读状态：$target"; return 1; }
  [[ $type == part && /dev/$parent == "$device" && $ro == 0 ]] || {
    fail "目标不是该 USB 磁盘上的可写分区：$target"; return 1;
  }
  target_size=$(lsblk -bdnro SIZE -- "$target") || { fail "无法读取分区大小：$target"; return 1; }
  target_uuid=$(lsblk -dnro PARTUUID -- "$target") || { fail "无法读取分区标识：$target"; return 1; }
  target_start=$(<"/sys/class/block/$name/start") || { fail "无法读取分区起始位置：$target"; return 1; }
  [[ $target_size =~ ^[0-9]+$ && $target_size -gt 0 && $target_start =~ ^[0-9]+$ ]] || {
    fail "分区大小或起始位置无效：$target"; return 1;
  }
}

check_same_target() {
  local mode=$1 device=$2 target=$3 expected_size=$4 expected_start=$5 expected_uuid=$6
  inspect_target "$mode" "$device" "$target" || return 1
  [[ $target_size == "$expected_size" && $target_start == "$expected_start" &&
     $target_uuid == "$expected_uuid" ]] || {
    fail "目标分区身份或大小已变化，停止操作：$target"; return 1;
  }
}

check_unmounted() {
  local mounts
  mounts=$(mounts_of "$1") || { fail "无法检查挂载状态：$1"; return 1; }
  [[ -z $mounts ]] || { fail "$1 仍处于挂载状态：${mounts//$'\n'/, }"; return 1; }
}

# 整盘目标会卸载全部分区；分区目标只卸载该分区。不使用强制或延迟卸载。
unmount_target() {
  local target=$1 mounts mount
  mounts=$(mounts_of "$target") || { fail "无法检查挂载状态：$target"; return 1; }
  [[ -n $mounts ]] || return 0
  # 倒序处理，保证嵌套挂载点先卸载。
  while IFS= read -r mount; do
    if is_system_mount "$mount"; then
      fail "拒绝卸载系统挂载点：$mount"; return 1
    fi
    printf 'STATUS 正在卸载 %s\n' "$mount"
    umount -- "$mount" || {
      fail "无法卸载 $mount。请关闭正在使用它的文件、终端或程序（镜像文件不能放在目标盘上）。"
      return 1
    }
  done <<< "$(printf '%s\n' "$mounts" | LC_ALL=C sort -r)"
  check_unmounted "$target"
}

# 读取镜像（或其中一段）的文件系统标识；识别不到时各变量为空。
probe_image() {
  local probe line
  fs_type= fs_version= fs_label= fs_uuid= fs_usage= fs_table=
  probe=$(blkid -p -o export "${@:2}" -- "$1" 2>/dev/null) || return 0
  while IFS= read -r line; do
    case $line in
      TYPE=*) fs_type=${line#TYPE=} ;;
      VERSION=*) fs_version=${line#VERSION=} ;;
      LABEL=*) fs_label=${line#LABEL=}; fs_label=${fs_label//\\/}; fs_label=${fs_label//$'\t'/ } ;;
      USAGE=*) fs_usage=${line#USAGE=} ;;
      UUID=*) fs_uuid=${line#UUID=} ;;
      PTTYPE=*) fs_table=${line#PTTYPE=} ;;
    esac
  done <<< "$probe"
}

# 供界面显示镜像内部结构：一行 IMAGE，随后每个分区一行 PART（位置和大小以字节为单位）。
describe_image() {
  local image=$1 size dump line sector=512 number start length type types begin
  local -A type_names=()
  [[ -f $image && -r $image ]] || { fail "镜像不是可读的普通文件：$image"; return 1; }
  size=$(stat -Lc '%s' -- "$image") || return 1
  probe_image "$image"
  if [[ $fs_usage == filesystem && -z $fs_table ]]; then
    printf 'IMAGE\tfilesystem\t\t%s\n' "$size"
    printf 'PART\t0\t0\t%s\t\t%s\t%s\t%s\t%s\t\n' "$size" "$fs_type" "$fs_version" "$fs_label" "$fs_uuid"
    return 0
  fi
  if [[ -z $fs_table ]] || ! dump=$(LC_ALL=C sfdisk -d -- "$image" 2>/dev/null); then
    printf 'IMAGE\tunknown\t\t%s\n' "$size"
    return 0
  fi
  printf 'IMAGE\ttable\t%s\t%s\n' "$fs_table" "$size"
  # 分区类型的可读名称，按起始扇区对应。
  types=$(LC_ALL=C sfdisk -l -o Start,Type -- "$image" 2>/dev/null)
  while read -r begin type; do
    [[ $begin =~ ^[0-9]+$ ]] && type_names[$begin]=$type
  done <<< "$types"
  while IFS= read -r line; do
    if [[ $line =~ ^sector-size:\ *([0-9]+) ]]; then sector=${BASH_REMATCH[1]}; fi
    [[ $line =~ ([0-9]+)\ :\ start=\ *([0-9]+),\ size=\ *([0-9]+),\ type=([^,]+) ]] || continue
    number=${BASH_REMATCH[1]} type=${BASH_REMATCH[4]}
    begin=${BASH_REMATCH[2]}
    start=$((begin * sector)) length=$((BASH_REMATCH[3] * sector))
    # 扩展分区只是逻辑分区的容器。
    [[ $type != @(5|f|85) ]] || continue
    probe_image "$image" -O "$start" -S "$length"
    printf 'PART\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$number" "$start" "$length" "$type" "$fs_type" "$fs_version" "$fs_label" "$fs_uuid" "${type_names[$begin]:-}"
  done <<< "$dump"
}

check_filesystem_image() {
  local probe line usage= type= table=
  probe=$(blkid -p -o export -- "$1") || {
    fail "无法识别镜像中的文件系统；分区模式仅支持可识别的文件系统镜像。"; return 1;
  }
  while IFS= read -r line; do
    case $line in
      USAGE=*) usage=${line#USAGE=} ;;
      TYPE=*) type=${line#TYPE=} ;;
      PTTYPE=*) table=${line#PTTYPE=} ;;
    esac
  done <<< "$probe"
  [[ $usage == filesystem && -n $type && -z $table ]] || {
    fail "分区模式仅接受不含分区表的可识别文件系统镜像；整盘镜像请选择整盘模式。"
    return 1
  }
}

# 挂载或卸载指定分区（或无分区表的整盘文件系统）。通过 udisks，以桌面用户身份运行。
volume_action() {
  local action=$1 device=$2 serial=$3 target parent mounts remaining status=0
  shift 3
  (( EUID != 0 )) || { fail "请以普通桌面用户运行。"; return 1; }
  [[ $action == mount || $action == unmount ]] || { fail "未知操作：$action"; return 1; }
  # 系统盘和非 USB 盘在此被拒绝。
  inspect_disk "$device" || return 1
  [[ $disk_serial == "$serial" ]] || { fail "U 盘身份已变化，停止操作：$device"; return 1; }
  for target; do
    if [[ $target != "$device" ]]; then
      parent=$(lsblk -dnro PKNAME -- "$target") && [[ /dev/$parent == "$device" ]] || {
        fail "目标不是 $device 上的分区：$target"; status=1; continue;
      }
    fi
    mounts=$(mounts_of "$target") || { fail "无法检查挂载状态：$target"; status=1; continue; }
    if [[ $action == mount ]]; then
      [[ -n $mounts ]] || udisksctl mount -b "$target" || status=1
      continue
    fi
    # 同一分区可能挂载在多处，逐个卸载。
    while [[ -n $mounts ]]; do
      udisksctl unmount -b "$target" || { status=1; break; }
      remaining=$(mounts_of "$target") && [[ $remaining != "$mounts" ]] || {
        fail "卸载后状态未变化：$target"; status=1; break;
      }
      mounts=$remaining
    done
  done
  return "$status"
}

# 安全弹出：卸载全部分区后给 U 盘断电。桌面可能刚自动重新挂载，因此失败时重试。
eject_disk() {
  local device=$1 serial=$2 names name attempt
  local -a nodes
  for attempt in 1 2 3; do
    names=$(lsblk -nrpo NAME -- "$device") || { fail "无法枚举 $device 的分区。"; return 1; }
    nodes=()
    # 倒序：分区在前，磁盘本身最后。
    while IFS= read -r name; do nodes=("$name" "${nodes[@]}"); done <<< "$names"
    if volume_action unmount "$device" "$serial" "${nodes[@]}" &&
       sync && udisksctl power-off -b "$device"; then
      return 0
    fi
    (( attempt == 3 )) || sleep 1
  done
  return 1
}

# 删除所选分区（只改分区表）。改分区表前须卸载整盘。
delete_partitions() {
  local device=$1 i number numbers
  local -a disk_identity=("${@:1:6}") groups=("${@:7}")
  (( EUID == 0 )) || { fail "修改分区表需要管理员授权。"; return 1; }
  check_same_disk "${disk_identity[@]}" || return 1
  for (( i = 0; i < ${#groups[@]}; i += 4 )); do
    check_same_target partition "$device" "${groups[i]}" "${groups[@]:i+1:3}" || return 1
  done
  unmount_target "$device" || return 1
  check_same_disk "${disk_identity[@]}" || return 1
  # 从大到小删除：删掉逻辑分区后，后面的编号会前移。
  numbers=$(for (( i = 0; i < ${#groups[@]}; i += 4 )); do echo "${groups[i]##*[!0-9]}"; done | sort -rn)
  printf 'STATUS 正在删除分区 %s…\n' "${numbers//$'\n'/、}"
  # shellcheck disable=SC2086
  sfdisk --delete "$device" $numbers || { fail "删除分区失败。"; return 1; }
  udevadm settle 2>/dev/null
  printf 'STATUS 分区已删除。\n'
}

# 在已用区间之外找第一个放得下的位置（扇区，1 MiB 对齐）。
# 参数：需要的扇区数、对齐、上限，其后是已用区间 "起点 长度"。
find_gap() {
  local need=$1 align=$2 limit=$3 cursor=$2 start size
  shift 3
  while read -r start size; do
    [[ -n $start ]] || continue
    (( start - cursor >= need )) && break
    (( start + size > cursor )) && cursor=$(( (start + size + align - 1) / align * align ))
  done <<< "$(printf '%s\n' "$@" | sort -n)"
  (( cursor + need <= limit )) || return 1
  printf '%s\n' "$cursor"
}

# 按 "编号 字节数 类型" 规划新分区，输出 "编号 起始扇区 扇区数 类型"。
# 编号 0 表示取最小的空号。任何一个放不下则整体失败。
plan_partitions() {
  local dump=$1 sector=$2 sectors=$3 label=$4 line number bytes type need start limit=$3 maximum=128
  shift 4
  local -a used=()
  local -A taken=()
  while IFS= read -r line; do
    if [[ $line =~ ^last-lba:\ *([0-9]+) ]]; then limit=$((BASH_REMATCH[1] + 1)); fi
    [[ $line =~ ([0-9]+)\ :\ start=\ *([0-9]+),\ size=\ *([0-9]+),\ type=([^,]+) ]] || continue
    [[ $label != dos || ${BASH_REMATCH[4]} != @(5|f|85) ]] || {
      fail "暂不支持在含扩展分区的磁盘上新建分区。"; return 1;
    }
    taken[${BASH_REMATCH[1]}]=1
    used+=("${BASH_REMATCH[2]} ${BASH_REMATCH[3]}")
  done <<< "$dump"
  if [[ $label == dos ]]; then
    maximum=4
  elif (( limit == sectors )); then
    limit=$((sectors - 33))
  fi
  # 调用方用 region_from/region_to（扇区）限定在所选的空闲区域内。
  (( ${region_from:-0} == 0 )) || used+=("0 $region_from")
  (( ${region_to:-limit} >= limit )) || limit=$region_to
  while (( $# )); do
    number=$1 bytes=$2 type=$3; shift 3
    [[ $number =~ ^[0-9]+$ && $bytes =~ ^[1-9][0-9]*$ && $type =~ ^([0-9A-Fa-f-]+|U|L)$ ]] ||
      { fail "新分区参数无效。"; return 1; }
    if (( number == 0 )); then
      for (( number = 1; number <= maximum; number++ )); do [[ -n ${taken[$number]:-} ]] || break; done
    fi
    (( number <= maximum )) && [[ -z ${taken[$number]:-} ]] || {
      fail "没有可用的分区号（MBR 最多 4 个主分区）。"; return 1;
    }
    need=$(( (bytes + sector - 1) / sector ))
    start=$(find_gap "$need" $((1048576 / sector)) "$limit" "${used[@]}") || {
      fail "没有足够大的连续空闲空间（需要 $bytes 字节）。"; return 1;
    }
    taken[$number]=1
    used+=("$start $need")
    printf '%s %s %s %s\n' "$number" "$start" "$need" "$type"
  done
}

# 参数：device serial path size sector seq label from to (编号 字节数 类型)...
# label 仅在磁盘没有分区表时用于新建分区表；from/to 是所选空闲区域的字节范围。
create_partitions() {
  local device=$1 label=$7 from=$8 to=$9 dump plan number start count type node
  local -a disk_identity=("${@:1:6}") requests=("${@:10}")
  (( EUID == 0 )) || { fail "修改分区表需要管理员授权。"; return 1; }
  [[ $from =~ ^[0-9]+$ && $to =~ ^[1-9][0-9]*$ ]] || { fail "空闲区域参数无效。"; return 1; }
  [[ $label == dos || $label == gpt ]] || { fail "分区表类型无效。"; return 1; }
  check_same_disk "${disk_identity[@]}" || return 1
  unmount_target "$device" || return 1
  probe_image "$device"
  [[ $fs_usage != filesystem || -n $fs_table ]] || {
    fail "整只磁盘是一个 $fs_type 文件系统（没有分区表）。请改用整盘烧录。"; return 1;
  }
  local blank=0 sectors=$((disk_size / disk_sector))
  if [[ -z $fs_table ]]; then
    blank=1 dump=
  else
    dump=$(LC_ALL=C sfdisk -d -- "$device") || { fail "无法读取分区表。"; return 1; }
    [[ $dump =~ label:\ *(dos|gpt) ]] || { fail "仅支持 MBR 和 GPT 分区表。"; return 1; }
    label=${BASH_REMATCH[1]}
  fi
  local region_from=$(( (from + disk_sector - 1) / disk_sector )) region_to=$((to / disk_sector))
  plan=$(plan_partitions "$dump" "$disk_sector" "$sectors" "$label" "${requests[@]}") || return 1
  check_same_disk "${disk_identity[@]}" || return 1
  if (( blank )); then
    printf 'STATUS 正在新建 %s 分区表…\n' "$label"
    printf 'label: %s\n' "$label" | sfdisk -q "$device" || { fail "新建分区表失败。"; return 1; }
    udevadm settle 2>/dev/null
  fi
  while read -r number start count type; do
    # 桌面可能在上一步后自动挂载其他分区。
    unmount_target "$device" || return 1
    printf 'STATUS 正在新建分区 %s…\n' "$number"
    # 脚本行中的设备名决定分区号（-N 在空表上会忽略编号）。
    node=$device
    [[ $node != *[0-9] ]] || node+=p
    node+=$number
    printf '%s : start=%s, size=%s, type=%s\n' "$node" "$start" "$count" "$type" |
      sfdisk -q --append "$device" || { fail "新建分区 $number 失败。"; return 1; }
    udevadm settle 2>/dev/null
    [[ $(<"/sys/class/block/${node#/dev/}/start") == $((start * disk_sector / 512)) ]] 2>/dev/null || {
      fail "新建后未找到分区：$node"; return 1;
    }
    # 原位置残留的旧文件系统会被桌面自动挂载。
    unmount_target "$node" || return 1
    wipefs -a -q "$node" || { fail "无法清除 $node 上的旧文件系统标识。"; return 1; }
  done <<< "$plan"
  udevadm settle 2>/dev/null
  printf 'STATUS 分区已新建。\n'
}

# 把 LC_ALL=C 下 dd status=progress 的输出转换为百分比，其余信息原样转到 stderr。
report_progress() {
  local total=$1 chunk line
  while IFS= read -r -d $'\r' chunk || [[ -n $chunk ]]; do
    while IFS= read -r line; do
      if [[ $line =~ ^([0-9]+)\ bytes? ]]; then
        printf 'PROGRESS %d\n' $((BASH_REMATCH[1] * 100 / total))
      elif [[ -n $line && ! $line =~ records\ (in|out)$ ]]; then
        printf '%s\n' "$line" >&2
      fi
    done <<< "$chunk"
  done
}

write_image() {
  local image=$1 mode=$2 device=$3 target=$4 expected_serial=$5 expected_path=$6 expected_size=$7
  local expected_sector=$8 expected_seq=$9 expected_target_size=${10} expected_start=${11} expected_uuid=${12}
  # 可选：只写镜像中的一个分区（字节）。长度为 0 表示整个文件。
  local offset=${13:-0} length=${14:-0}
  local image_size layout source_line source_hash source_after_line target_hash hash_dir
  local -a disk_identity=("$device" "$expected_serial" "$expected_path" "$expected_size" "$expected_sector" "$expected_seq")
  local -a target_identity=("$mode" "$device" "$target" "$expected_target_size" "$expected_start" "$expected_uuid")
  (( EUID == 0 )) || { fail "写入操作需要管理员授权。"; return 1; }
  trap '' PIPE
  [[ -f $image && -r $image ]] || { fail "镜像不是可读的普通文件：$image"; return 1; }
  exec 3< "$image" || { fail "无法打开镜像：$image"; return 1; }
  image_size=$(stat -Lc '%s' /proc/self/fd/3) || { fail "无法读取镜像大小。"; return 1; }
  [[ $image_size =~ ^[0-9]+$ && $image_size -gt 0 ]] || {
    fail "镜像为空或大小无效。"; return 1;
  }
  check_same_disk "${disk_identity[@]}" || return 1
  check_same_target "${target_identity[@]}" || return 1
  [[ $offset =~ ^[0-9]+$ && $length =~ ^[0-9]+$ ]] || { fail "镜像分区参数无效。"; return 1; }
  if (( length > 0 )); then
    [[ $mode == partition ]] || { fail "只有分区模式可以选取镜像中的分区。"; return 1; }
    layout=$(describe_image /proc/self/fd/3) || return 1
    [[ $layout == $'IMAGE\ttable\t'* && $layout == *$'\t'"$offset"$'\t'"$length"$'\t'* ]] &&
      (( offset + length <= image_size )) || {
      fail "所选镜像分区不存在或超出镜像末尾。"; return 1;
    }
    image_size=$length
  else
    (( offset == 0 )) || { fail "镜像分区参数无效。"; return 1; }
    if [[ $mode == partition ]]; then check_filesystem_image /proc/self/fd/3 || return 1; fi
  fi
  (( image_size <= target_size && image_size % disk_sector == 0 )) || {
    fail "镜像大于目标，或镜像大小未按目标逻辑扇区对齐。"; return 1;
  }
  # 待写入的数据；此后 image_size 即写入长度。
  source_data() {
    dd if=/proc/self/fd/3 bs=4M iflag=skip_bytes,count_bytes,fullblock \
      skip="$offset" count="$image_size" status=none
  }

  printf 'STATUS 正在计算源镜像 SHA-256…\n'
  source_line=$(source_data | sha256sum) || { fail "计算源镜像哈希失败。"; return 1; }
  source_hash=${source_line%% *}
  check_same_disk "${disk_identity[@]}" || return 1
  check_same_target "${target_identity[@]}" || return 1
  unmount_target "$target" || return 1

  # 写入和回读期间一直持有可写描述符：关闭它会触发 udev 重新扫描，
  # 桌面随即自动挂载并改动数据，导致校验失败。
  exec 4<> "$target" || { fail "无法打开目标：$target"; return 1; }
  check_same_disk "${disk_identity[@]}" || return 1
  check_same_target "${target_identity[@]}" || return 1
  check_unmounted "$target" || return 1

  printf 'STATUS 正在写入，请勿拔出 U 盘…\n'
  # 必须用已打开的描述符 4 作为标准输出，不能让 dd 另行打开目标。
  if ! source_data | LC_ALL=C dd bs=4M iflag=fullblock oflag=direct conv=fsync status=progress 2>&1 >&4 |
      report_progress "$image_size"; then
    fail "写入或同步失败；U 盘内容可能不完整。"
    return 1
  fi
  check_same_disk "${disk_identity[@]}" || return 1
  check_same_target "${target_identity[@]}" || return 1

  printf 'STATUS 正在回读校验，请勿拔出 U 盘…\n'
  hash_dir=$(mktemp -d) || { fail "无法创建临时目录。"; return 1; }
  if ! { LC_ALL=C dd if="$target" bs=4M iflag=direct,count_bytes count="$image_size" status=progress 2>&5 |
         sha256sum > "$hash_dir/target"; } 5>&1 | report_progress "$image_size"; then
    rm -f -- "$hash_dir/target"; rmdir -- "$hash_dir"
    fail "直接回读失败；无法确认烧录结果。"
    return 1
  fi
  target_hash=$(<"$hash_dir/target")
  rm -f -- "$hash_dir/target"; rmdir -- "$hash_dir"
  source_after_line=$(source_data | sha256sum) || { fail "重新检查源镜像失败。"; return 1; }
  [[ ${source_after_line%% *} == "$source_hash" ]] || {
    fail "写入期间源镜像发生变化，结果不可信。"; return 1;
  }
  [[ ${target_hash%% *} == "$source_hash" ]] || {
    fail "回读 SHA-256 与源镜像不一致；请勿使用此 U 盘。"; return 1;
  }
  check_same_disk "${disk_identity[@]}" || return 1
  check_same_target "${target_identity[@]}" || return 1
  exec 4>&-
  printf 'SHA-256: %s\n' "$source_hash"
}

# 一次写入多个分区，分区号与镜像一一对应。全部检查并卸载成功后才开始写。
write_multi() {
  local image=$1 device=$2 layout image_size number i seen=' '
  local -a disk_identity=("${@:2:6}") groups=("${@:8}")
  local serial=$3 path=$4 size=$5 sector=$6 seq=$7
  (( EUID == 0 )) || { fail "写入操作需要管理员授权。"; return 1; }
  [[ -f $image && -r $image ]] || { fail "镜像不是可读的普通文件：$image"; return 1; }
  image_size=$(stat -Lc '%s' -- "$image") || { fail "无法读取镜像大小。"; return 1; }
  layout=$(describe_image "$image") || return 1
  [[ $layout == $'IMAGE\ttable\t'* ]] || { fail "镜像中没有分区表。"; return 1; }
  check_same_disk "${disk_identity[@]}" || return 1
  # 每组：target targetSize start uuid offset length
  for (( i = 0; i < ${#groups[@]}; i += 6 )); do
    local target=${groups[i]} room=${groups[i+1]} offset=${groups[i+4]} length=${groups[i+5]}
    check_same_target partition "$device" "$target" "$room" "${groups[i+2]}" "${groups[i+3]}" || return 1
    [[ $seen != *" $target "* ]] || { fail "目标分区重复：$target"; return 1; }
    seen+="$target "
    number=${target##*[!0-9]}
    [[ $offset =~ ^[0-9]+$ && $length =~ ^[0-9]+$ &&
       $layout == *$'\nPART\t'"$number"$'\t'"$offset"$'\t'"$length"$'\t'* ]] || {
      fail "镜像中没有与 $target 对应的分区。"; return 1;
    }
    (( length > 0 && offset + length <= image_size && length <= room && length % disk_sector == 0 )) || {
      fail "镜像分区 $number 超出镜像末尾、大于目标或未按扇区对齐，未写入任何数据。"; return 1;
    }
  done
  for (( i = 0; i < ${#groups[@]}; i += 6 )); do
    unmount_target "${groups[i]}" || return 1
  done
  local count=$(( ${#groups[@]} / 6 ))
  for (( i = 0; i < ${#groups[@]}; i += 6 )); do
    printf 'STATUS 第 %d/%d 个分区：%s\n' $((i / 6 + 1)) "$count" "${groups[i]}"
    write_image "$image" partition "$device" "${groups[i]}" "$serial" "$path" "$size" "$sector" "$seq" \
      "${groups[@]:i+1:5}" || return 1
  done
}

# 管理员部分：只读设备。镜像数据走 stdout，状态和进度走 stderr。
read_device() {
  local mode=$1 device=$2 target=$3 expected_serial=$4 expected_path=$5 expected_size=$6
  local expected_sector=$7 expected_seq=$8 expected_target_size=$9 expected_start=${10} expected_uuid=${11}
  # 可选：整盘只读前面这么多字节（到最后一个分区末尾）。0 表示全部。
  local length=${12:-0} hash_dir hash amount
  local -a disk_identity=("$device" "$expected_serial" "$expected_path" "$expected_size" "$expected_sector" "$expected_seq")
  local -a target_identity=("$mode" "$device" "$target" "$expected_target_size" "$expected_start" "$expected_uuid")
  (( EUID == 0 )) || { fail "读取设备需要管理员授权。"; return 1; }
  exec 6>&1 1>&2
  check_same_disk "${disk_identity[@]}" || return 1
  check_same_target "${target_identity[@]}" || return 1
  unmount_target "$target" || return 1
  check_same_disk "${disk_identity[@]}" || return 1
  check_same_target "${target_identity[@]}" || return 1
  amount=$target_size
  if (( length > 0 )); then
    [[ $mode == disk && $length -le $target_size && $length == "$(partitions_end "$device")" ]] || {
      fail "分区布局与界面显示的不一致，停止读取。"; return 1;
    }
    amount=$length
  fi

  printf 'STATUS 正在读取，请勿拔出 U 盘…\n'
  hash_dir=$(mktemp -d) || { fail "无法创建临时目录。"; return 1; }
  if ! { { LC_ALL=C dd if="$target" bs=4M iflag=direct,count_bytes count="$amount" status=progress 2>&5 |
           tee /dev/fd/7 >&6; } 7>&1 | sha256sum > "$hash_dir/target"; } 5>&1 |
       report_progress "$amount"; then
    rm -f -- "$hash_dir/target"; rmdir -- "$hash_dir"
    fail "读取设备或写入镜像文件失败。"
    return 1
  fi
  hash=$(<"$hash_dir/target")
  rm -f -- "$hash_dir/target"; rmdir -- "$hash_dir"
  check_same_disk "${disk_identity[@]}" || return 1
  check_same_target "${target_identity[@]}" || return 1
  check_unmounted "$target" || return 1
  printf 'READ-SHA-256: %s\n' "${hash%% *}"
}

# 管理员部分：按原位置读出多个分区。输出依次为分区表区域和各分区，其余位置填零。
read_multi() {
  local device=$1 i header position begin total=0 hash_dir hash order
  local -a disk_identity=("${@:1:6}") groups=("${@:7}")
  (( EUID == 0 )) || { fail "读取设备需要管理员授权。"; return 1; }
  exec 6>&1 1>&2
  check_same_disk "${disk_identity[@]}" || return 1
  [[ $disk_sector == 512 ]] || { fail "暂不支持读取 4K 扇区盘的多个分区。"; return 1; }
  # 每组：target targetSize start uuid
  for (( i = 0; i < ${#groups[@]}; i += 4 )); do
    check_same_target partition "$device" "${groups[i]}" "${groups[@]:i+1:3}" || return 1
    [[ $(lsblk -dnro PTTYPE -- "${groups[i]}") != dos || ${groups[i]##*[!0-9]} -le 4 ]] || {
      fail "暂不支持逻辑分区，请单独读取：${groups[i]}"; return 1;
    }
  done
  for (( i = 0; i < ${#groups[@]}; i += 4 )); do
    unmount_target "${groups[i]}" || return 1
  done
  check_same_disk "${disk_identity[@]}" || return 1
  header=$(partitions_begin "$device")
  # 按起始扇区排序，每行：start size
  order=$(for (( i = 0; i < ${#groups[@]}; i += 4 )); do
    printf '%s %s\n' "${groups[i+2]}" "${groups[i+1]}"
  done | sort -n)
  position=$header
  while read -r begin total; do
    (( header > 0 && begin * 512 >= position )) || { fail "分区布局异常，停止读取。"; return 1; }
    position=$((begin * 512 + total))
  done <<< "$order"
  total=$position

  stream() {
    local begin length position=$header
    dd if="$device" bs=4M iflag=direct,count_bytes,fullblock count="$header" status=none || return 1
    while read -r begin length; do
      head -c $((begin * 512 - position)) /dev/zero &&
        dd if="$device" bs=4M iflag=direct,skip_bytes,count_bytes,fullblock \
          skip=$((begin * 512)) count="$length" status=none || return 1
      position=$((begin * 512 + length))
    done <<< "$order"
  }

  printf 'STATUS 正在读取，请勿拔出 U 盘…\n'
  hash_dir=$(mktemp -d) || { fail "无法创建临时目录。"; return 1; }
  if ! { { stream | LC_ALL=C dd bs=4M iflag=fullblock status=progress 2>&5 |
           tee /dev/fd/7 >&6; } 7>&1 | sha256sum > "$hash_dir/target"; } 5>&1 |
       report_progress "$total"; then
    rm -f -- "$hash_dir/target"; rmdir -- "$hash_dir"
    fail "读取设备或写入镜像文件失败。"
    return 1
  fi
  hash=$(<"$hash_dir/target")
  rm -f -- "$hash_dir/target"; rmdir -- "$hash_dir"
  check_same_disk "${disk_identity[@]}" || return 1
  for (( i = 0; i < ${#groups[@]}; i += 4 )); do
    check_same_target partition "$device" "${groups[i]}" "${groups[@]:i+1:3}" || return 1
    check_unmounted "${groups[i]}" || return 1
  done
  printf 'READ-SHA-256: %s\n' "${hash%% *}"
}

# 整盘上第一个分区的起始位置（字节），即分区表和引导代码所占区域。
partitions_begin() {
  local name=${1#/dev/} part begin=0 current
  for part in "/sys/class/block/$name/$name"*; do
    [[ -r $part/start ]] || continue
    current=$(( $(<"$part/start") * 512 ))
    (( begin == 0 || current < begin )) && begin=$current
  done
  printf '%s\n' "$begin"
}

# 整盘上最后一个分区的结束位置（字节）。扩展分区容器在 sysfs 中只占 2 个扇区。
partitions_end() {
  local name=${1#/dev/} part end=0 current
  for part in "/sys/class/block/$name/$name"*; do
    [[ -r $part/start && -r $part/size ]] || continue
    current=$(( ($(<"$part/start") + $(<"$part/size")) * 512 ))
    (( current > end )) && end=$current
  done
  printf '%s\n' "$end"
}

# 裁剪或只含部分分区的镜像需要重写分区表：GPT 按新大小重建盘尾备份表，
# 给出分区号列表时只保留这些分区。保留标识、名称、属性和引导代码。
rebuild_table() {
  local image=$1 full_size=$2 length=$3 sector=$4 numbers=${5:-} dump boot new_size=$3 gpt=0
  [[ $(dd if="$image" bs=1 skip="$sector" count=8 status=none | tr -d '\0') != "EFI PART" ]] || gpt=1
  (( gpt )) || [[ -n $numbers ]] || return 0
  [[ $sector == 512 ]] || { fail "暂不支持裁剪 4K 扇区的 GPT 盘，请取消“去掉末尾空闲”。"; return 1; }
  printf 'STATUS 正在调整分区表…\n'
  # 临时扩回原大小（稀疏文件），让 sfdisk 识别原分区表。
  truncate -s "$full_size" -- "$image" && dump=$(LC_ALL=C sfdisk -d -- "$image" 2>/dev/null) ||
    { fail "无法读取分区表（保存位置须支持大文件）。"; return 1; }
  if (( gpt )); then
    [[ $dump == *'label: gpt'* ]] || { fail "无法读取 GPT 分区表。"; return 1; }
    # 末尾留出备份分区表，并对齐到 1 MiB。
    new_size=$(( (length + 33 * 512 + 1048575) / 1048576 * 1048576 ))
  fi
  if [[ -n $numbers ]]; then
    dump=$(printf '%s\n' "$dump" | awk -v keep=" $numbers " '
      match($0, /[0-9]+ : start=/) {
        number = substr($0, RSTART) + 0
        if (!index(keep, " " number " ")) next
      }
      { print }')
  fi
  boot=$(mktemp) || return 1
  if ! { head -c 440 -- "$image" > "$boot" &&
         truncate -s "$length" -- "$image" && truncate -s "$new_size" -- "$image" &&
         printf '%s\n' "$dump" | sed '/^last-lba:/d; /^device:/d' |
           sfdisk -q --wipe never --wipe-partitions never -- "$image" >/dev/null 2>&1 &&
         dd if="$boot" of="$image" conv=notrunc status=none; }; then
    rm -f -- "$boot"; fail "重建分区表失败。"; return 1
  fi
  rm -f -- "$boot"
}

# 普通用户部分：以用户身份创建镜像文件，完整成功后才改为目标文件名。
# 其后的参数原样交给提权的读取命令；rebuild_size 为 0 表示不改分区表。
save_file() {
  local output=$1 needed=$2 length=$3 rebuild_size=$4 sector=$5 numbers=$6
  local directory available expected actual status
  shift 6
  (( EUID != 0 )) || { fail "请以普通桌面用户运行。"; return 1; }
  trap '' PIPE
  [[ ${output,,} == *.img && ( ! -e $output || -f $output ) ]] || {
    fail "保存目标必须是 .img 普通文件：$output"; return 1;
  }
  directory=$(dirname -- "$output")
  available=$(df -B1 --output=avail -- "$directory" | tail -n 1) || {
    fail "无法查询剩余空间：$directory"; return 1;
  }
  (( available >= needed )) || {
    fail "空间不足：需要 $needed 字节，$directory 仅剩 ${available// /} 字节。"; return 1;
  }
  part_file=$(mktemp -- "$output.XXXXXX.part") || { fail "无法在 $directory 创建文件。"; return 1; }
  log_file=$(mktemp) || { rm -f -- "$part_file"; fail "无法创建临时文件。"; return 1; }
  trap 'rm -f -- "$part_file" "$log_file" "$log_file.status"' EXIT

  # 数据经稀疏写入，全零区域（未选中的分区位置）不占磁盘空间。
  exec 5>&1
  { pkexec /bin/bash "$(readlink -f -- "${BASH_SOURCE[0]}")" "$@" 2>&1 >&3 | tee "$log_file" >&5
    printf '%s\n' "${PIPESTATUS[0]}" > "$log_file.status"; } 3>&1 |
    dd of="$part_file" bs=64K iflag=fullblock conv=sparse status=none
  status=$?
  exec 5>&-
  (( status == 0 )) && [[ $(<"$log_file.status") == 0 ]] || { fail "读取未完成，未生成镜像文件。"; return 1; }
  expected=$(awk '/^READ-SHA-256: / {print $2}' "$log_file")

  printf 'STATUS 正在校验镜像文件…\n'
  sync -- "$part_file" || { fail "镜像文件同步失败。"; return 1; }
  actual=$(sha256sum < "$part_file") || { fail "无法读取镜像文件。"; return 1; }
  [[ -n $expected && ${actual%% *} == "$expected" &&
     $(stat -c '%s' -- "$part_file") == "$length" ]] || {
    fail "镜像文件与读取的数据不一致。"; return 1;
  }
  if (( rebuild_size > 0 )); then
    rebuild_table "$part_file" "$rebuild_size" "$length" "$sector" "$numbers" || return 1
    sync -- "$part_file" && expected=$(sha256sum < "$part_file") || { fail "无法读取镜像文件。"; return 1; }
    expected=${expected%% *}
  fi
  mv -fT -- "$part_file" "$output" || { fail "无法保存为 $output"; return 1; }
  printf 'SHA-256: %s\n' "$expected"
}

save_image() {
  local output=$1 length=${10} rebuild=0 sector=$8
  # 整盘裁剪时长度非 0，需要按原盘大小读取分区表再重建。
  if (( ${13:-0} > 0 )); then rebuild=${10} length=${13}; fi
  shift
  save_file "$output" "$length" "$length" "$rebuild" "$sector" '' --read "$@"
}

# 参数：output device serial path size sector seq (target targetSize start uuid)...
save_multi() {
  local output=$1 device=$2 size=$5 sector=$6 i end length=0 needed numbers=
  shift
  local -a groups=("${@:7}")
  needed=$(partitions_begin "$device")
  for (( i = 0; i < ${#groups[@]}; i += 4 )); do
    end=$(( groups[i+2] * 512 + groups[i+1] ))
    (( end > length )) && length=$end
    needed=$(( needed + groups[i+1] ))
    numbers+="${numbers:+ }${groups[i]##*[!0-9]}"
  done
  save_file "$output" "$needed" "$length" "$size" "$sector" "$numbers" --read-multi "$@"
}

# 界面显示用的信息。lsblk -P 会转义引号和控制字符，因此可逐项提取，不使用 eval。
print_info() {
  local target=$1 name=${1#/dev/} line key value start=0
  line=$(lsblk -dnPo FSTYPE,FSVER,LABEL,UUID,PARTTYPE,PARTTYPENAME,PTTYPE -- "$target") || return 1
  printf 'INFO\t%s' "$target"
  for key in FSTYPE FSVER LABEL UUID PARTTYPE PARTTYPENAME PTTYPE; do
    value=
    if [[ $line =~ (^|\ )$key=\"([^\"]*)\" ]]; then printf -v value '%b' "${BASH_REMATCH[2]}"; fi
    printf '\t%s' "${value//[$'\t\n']/ }"
  done
  # sysfs 中的起始位置固定以 512 字节为单位；整盘没有该文件。
  if [[ -r /sys/class/block/$name/start ]]; then start=$(<"/sys/class/block/$name/start"); fi
  printf '\t%s\n' "$start"
}

print_target() {
  local mode=$1 device=$2 target=$3 mounts
  inspect_target "$mode" "$device" "$target" || return 1
  mounts=$(mounts_of "$target") || { fail "无法检查挂载状态：$target"; return 1; }
  mounts=${mounts//$'\t'/ }
  printf 'TARGET\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$target" "$device" "$disk_serial" "$disk_path" "$disk_size" "$disk_sector" "$disk_seq" \
    "$target_size" "$target_start" "$target_uuid" "$disk_model" "${mounts//$'\n'/, }"
  print_info "$target"
}

# 列出每个可用 USB 整盘及其分区；不可用的磁盘原因写到 stderr。
list_targets() {
  local names name type device partitions
  names=$(lsblk -dnro NAME,TYPE) || { fail "无法枚举磁盘。"; return 1; }
  while read -r name type; do
    [[ $type == disk && $name =~ ^[a-zA-Z0-9._-]+$ ]] || continue
    device=/dev/$name
    [[ $(lsblk -dnro TRAN -- "$device") == usb ]] || continue
    inspect_disk "$device" || continue
    print_target disk "$device" "$device" || continue
    partitions=$(lsblk -nro NAME,TYPE -- "$device") || { fail "无法枚举 $device 的分区。"; continue; }
    while read -r name type; do
      [[ $type == part && $name =~ ^[a-zA-Z0-9._-]+$ ]] || continue
      # 扩展分区只是逻辑分区的容器，不能作为读写目标。
      [[ $(lsblk -dnro PARTTYPE -- "/dev/$name") != @(0x5|0xf|0x85) ]] || continue
      print_target partition "$device" "/dev/$name"
    done <<< "$partitions"
  done <<< "$names"
}

main() {
  case ${1:-} in
    --list)
      [[ $# -eq 1 ]] || { fail "内部查询参数不完整。"; return 1; }
      check_commands lsblk readlink || return 1
      list_targets
      ;;
    --image)
      [[ $# -eq 2 ]] || { fail "内部查询参数不完整。"; return 1; }
      check_commands blkid sfdisk stat || return 1
      describe_image "$2"
      ;;
    --volume)
      [[ $# -ge 5 ]] || { fail "内部挂载参数不完整。"; return 1; }
      check_commands lsblk readlink udisksctl || return 1
      shift
      volume_action "$@"
      ;;
    --eject)
      [[ $# -eq 3 ]] || { fail "内部弹出参数不完整。"; return 1; }
      check_commands lsblk readlink udisksctl sync || return 1
      shift
      eject_disk "$@"
      ;;
    --delete)
      (( $# >= 11 && ($# - 7) % 4 == 0 )) || { fail "内部删除参数不完整。"; return 1; }
      check_commands lsblk readlink sfdisk umount sort || return 1
      shift
      delete_partitions "$@"
      ;;
    --create)
      (( $# >= 13 && ($# - 10) % 3 == 0 )) || { fail "内部新建参数不完整。"; return 1; }
      check_commands lsblk blkid readlink sfdisk wipefs umount sort || return 1
      shift
      create_partitions "$@"
      ;;
    --write)
      [[ $# -eq 15 ]] || { fail "内部写入参数不完整。"; return 1; }
      check_commands lsblk blkid sfdisk readlink stat dd sha256sum umount sort mktemp || return 1
      shift
      write_image "$@"
      ;;
    --write-multi)
      (( $# >= 14 && ($# - 8) % 6 == 0 )) || { fail "内部写入参数不完整。"; return 1; }
      check_commands lsblk blkid sfdisk readlink stat dd sha256sum umount sort mktemp || return 1
      shift
      write_multi "$@"
      ;;
    --save)
      [[ $# -eq 14 ]] || { fail "内部读取参数不完整。"; return 1; }
      check_commands pkexec readlink dirname df tail tee awk sync sha256sum stat mktemp mv sfdisk truncate dd head sed tr || return 1
      shift
      save_image "$@"
      ;;
    --save-multi)
      (( $# >= 12 && ($# - 8) % 4 == 0 )) || { fail "内部读取参数不完整。"; return 1; }
      check_commands pkexec readlink dirname df tail tee awk sync sha256sum stat mktemp mv sfdisk truncate dd head sed tr || return 1
      shift
      save_multi "$@"
      ;;
    --read-multi)
      (( $# >= 11 && ($# - 7) % 4 == 0 )) || { fail "内部读取参数不完整。"; return 1; }
      check_commands lsblk readlink dd head tee sha256sum umount sort mktemp || return 1
      shift
      read_multi "$@"
      ;;
    --read)
      [[ $# -eq 13 ]] || { fail "内部读取参数不完整。"; return 1; }
      check_commands lsblk readlink dd tee sha256sum umount sort mktemp || return 1
      shift
      read_device "$@"
      ;;
    '')
      (( EUID != 0 )) || { fail "请以普通桌面用户运行，写盘时会请求管理员授权。"; return 1; }
      check_commands wish pkexec lsblk blkid || {
        fail "请安装 Tk（软件包通常名为 tk）、polkit 和 util-linux。"; return 1;
      }
      exec wish -encoding utf-8 "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/gui.tcl"
      ;;
    *) fail "此工具不接受命令行参数。"; return 1 ;;
  esac
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi
