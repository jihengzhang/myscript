# 制作 Wind River Linux 6.0.0.18 UEFI 启动盘

本文记录将现有 Wind River Linux 6.0.0.18 USB 系统盘增加 x86-64 UEFI 启动能力的实测步骤。它不是通用磁盘转换工具：目标盘布局不同、设备身份不确定、命令结果不符时都应停止。

## 方案与文件

保留原 MBR 和两个 ext3 分区，只在盘尾空闲区域新增 128 MiB FAT32 分区（MBR 类型 `0xEF`）。启动链为：

```text
x86-64 UEFI
  -> EFI/BOOT/BOOTX64.EFI (GRUB 2.12)
  -> EFI/BOOT/grub.cfg
  -> ext3 中的 /boot/bzImage
  -> Wind River Linux 根分区
```

本案例分区表为：

| 分区 | 起始扇区 | 扇区数 | 类型 / 文件系统 | 用途 |
| --- | ---: | ---: | --- | --- |
| 第 1 分区 | 1 | 6,265,349 | Linux / ext3 | 根文件系统 |
| 第 2 分区 | 6,265,350 | 1,526,175 | Linux / ext3 | `/usr/g` |
| 第 3 分区 | 7,792,640 | 262,144 | MBR `0xEF` / FAT32 | EFI 启动文件，128 MiB |

首分区从扇区 1 开始，不能直接转换成 GPT；转换会涉及移动或重建现有分区。此方案没有改写两个 ext3 文件系统，也没有实机复测 BIOS 启动。
本次使用 GRUB 2.12，是因为系统自带 GRUB 2.06 在本案例的 x64 OVMF 与 32 位内核组合中未能加载内核。

- `build-efi.sh`：从已构建的 GRUB 2.12 build tree 生成独立 EFI 程序，输出到 `GLU_DCU_OS/EFI/BOOT/BOOTX64.EFI`。
- `embedded-grub.cfg`：EFI 程序内嵌的 stub，搜索并载入 EFI 分区上的外部菜单。
- `EFI/BOOT/grub.cfg`：实际启动菜单；同目录的 `BOOTX64.EFI` 和该菜单就是写入 ESP 的文件。

GRUB 菜单提供正常启动、vendor mode 和串口调试三个入口。EFI loader 内置 `efi_gop`、`efi_uga`、`video`、`video_fb`、`all_video` 与 `videoinfo`，并在启动菜单前加载视频驱动，以便查询 UEFI GOP 提供的模式。原系统的 ext3 根分区与 `/usr/g` 不包含在 EFI 目录中，也不会被构建脚本复制或格式化。

## 准备 GRUB 构建环境

准备 C 编译器、`make`、`bison`、`flex` 等 GRUB 构建依赖，以及分区/文件系统工具 `util-linux`、`parted`、`dosfstools`。Debian/Ubuntu 可先安装：

```sh
sudo apt-get install build-essential bison flex util-linux parted dosfstools
```

源码包、签名、GNU keyring、源码树和构建目录均放在 `GLU_DCU_OS/.build/`，该目录已由 `.gitignore` 排除。从 GNU 发布站点下载并使用隔离 keyring 验证：

```sh
REPO_ROOT=$(git rev-parse --show-toplevel)
WORK="$REPO_ROOT/GLU_DCU_OS/.build"
mkdir -p -m 700 "$WORK/gnupg"
curl --fail --location --output "$WORK/grub-2.12.tar.xz" \
  https://ftp.gnu.org/gnu/grub/grub-2.12.tar.xz
curl --fail --location --output "$WORK/grub-2.12.tar.xz.sig" \
  https://ftp.gnu.org/gnu/grub/grub-2.12.tar.xz.sig
curl --fail --location --output "$WORK/gnu-keyring.gpg" \
  https://ftp.gnu.org/gnu/gnu-keyring.gpg
gpg --batch --homedir "$WORK/gnupg" --import "$WORK/gnu-keyring.gpg"
gpg --batch --homedir "$WORK/gnupg" \
  --verify "$WORK/grub-2.12.tar.xz.sig" "$WORK/grub-2.12.tar.xz"
```

注意：本次签名检查显示签名匹配，但签名密钥已过期；“Good signature”本身不足以证明密钥当前可信，应独立核验密钥指纹、有效期和来源。若无法建立对签名密钥的信任，应停止并先验证发布来源。

GRUB 2.12 发布包缺少 `grub-core/extra_deps.lst`。本次按对应上游 `grub-2.12` 源码补入一行 `depends bli part_gpt`。下面的路径示例从仓库根目录执行；`GRUB_ARCHIVE` 必须指向已验证的源码包：

```sh
REPO_ROOT=$(git rev-parse --show-toplevel)
WORK="$REPO_ROOT/GLU_DCU_OS/.build"
GRUB_ARCHIVE='/实际路径/grub-2.12.tar.xz'

mkdir -p "$WORK"
tar -xf "$GRUB_ARCHIVE" -C "$WORK"
printf 'depends bli part_gpt\n' > "$WORK/grub-2.12/grub-core/extra_deps.lst"
mkdir -p "$WORK/grub-2.12/build"
cd "$WORK/grub-2.12/build"
../configure --with-platform=efi --target=x86_64 --disable-werror
make -j2

cd "$REPO_ROOT"
GRUB_BUILD_DIR="$WORK/grub-2.12/build" ./GLU_DCU_OS/build-efi.sh
```

脚本会检查 `grub-mkstandalone` 确为 GRUB 2.12，并将输出写到 `GLU_DCU_OS/EFI/BOOT/BOOTX64.EFI`。验证脚本和产物：

```sh
REPO_ROOT=$(git rev-parse --show-toplevel)
BUILD="$REPO_ROOT/GLU_DCU_OS/.build/grub-2.12/build"
"$BUILD/grub-script-check" "$REPO_ROOT/GLU_DCU_OS/embedded-grub.cfg"
"$BUILD/grub-script-check" "$REPO_ROOT/GLU_DCU_OS/EFI/BOOT/grub.cfg"
"$BUILD/grub-file" --is-x86_64-efi "$REPO_ROOT/GLU_DCU_OS/EFI/BOOT/BOOTX64.EFI"
file "$REPO_ROOT/GLU_DCU_OS/EFI/BOOT/BOOTX64.EFI"
sha256sum "$REPO_ROOT/GLU_DCU_OS/EFI/BOOT/BOOTX64.EFI" "$REPO_ROOT/GLU_DCU_OS/EFI/BOOT/grub.cfg"
```

上一版已部署文件的 SHA-256 是 `BOOTX64.EFI`：`ddbc07030f3d5e2de9114ca95e214d5dad4c04a627b1dfd209c8ddc1e9207e1d`、`grub.cfg`：`217cf01c632f291e8ec49315fedc6a414de589dc8297f864fae4aea41c17f625`。本次针对 GOP/video-info 问题重新构建后的 EFI 文件 SHA-256 是 `a4bba6d922687754fac94c6565073930fd26eee2ac26e7d0791d1cf781494d07`，新菜单 SHA-256 是 `ce6da394760d5838f4cdc0c896958411b9fdf8367e96ad88f832865f58a08c61`；菜单已加入 `gfxpayload=keep`。重新构建后的 EFI 二进制不保证字节级可重复；有差异时应先检查版本、配置和构建日志。

菜单 `grub.cfg` 是独立文件。仅修改菜单时，把新文件复制到 EFI 分区即可；只有修改内嵌 stub 或 GRUB 模块时才需要重新构建 `BOOTX64.EFI`。当前 EFI 程序未签名，目标机必须关闭 Secure Boot。

### GOP 与显示模式诊断

用户实机照片显示 `videoinfo` 的 supported video modes 列表为空，并出现 `no suitable video mode found`。旧版 standalone EFI 没有打包 `efi_gop`、`all_video` 等模块，这是 GRUB 无法枚举 UEFI GOP 模式的一个明确缺陷。本次新构建已把视频模块打包，并在 `embedded-grub.cfg` 中运行 `insmod all_video`、`insmod videoinfo`；各启动项在 `linux` 前设置 `gfxpayload=keep`。在隔离 QEMU + OVMF 测试中，新 loader 的 `videoinfo` 已列出 EFI GOP 模式（包括 1024x768、640x480、800x600 等 32 bpp 模式）；这验证了 loader 内的视频模块能工作，但不能代表实机固件提供相同模式。

`gfxpayload` 是 GRUB 环境变量，不是 Linux 内核参数。`keep` 只能让内核沿用 GRUB 当前使用的图形模式，不会为固件创建或补充显示模式。2026-12-24 先将外部 `grub.cfg` 更新到已核实的 Kingston U 盘 EFI 分区，并备份旧菜单为 `grub.cfg.pre-gfxpayload-20261224-1049`；随后重新核对该盘当前枚举为 `/dev/sdc`，ESP 为 `/dev/sdc3`，将新版 EFI loader 写入 `EFI/BOOT/BOOTX64.EFI`。旧 loader 备份为 `BOOTX64.EFI.pre-gop-20261224`；新 loader SHA-256 与本目录构建文件一致：`a4bba6d922687754fac94c6565073930fd26eee2ac26e7d0791d1cf781494d07`。已只读核对 ESP，当前正式 `BOOTX64.EFI` 和 `grub.cfg` 均与本目录逐字节一致；旧备份文件不纳入项目，`.build/` 构建中间目录由 `.gitignore` 排除。

新主板实测已通过 GRUB 加载 Linux 内核，但随后因 `VFS: Unable to mount root fs on unknown-block(8,1)` panic。当前菜单仍使用 `root=/dev/sda1`，且没有 initramfs；该错误表示内核未能挂载指定根设备，不是 GRUB 视频模式问题。记录过启动盘根分区的 ext 文件系统元数据/I/O 错误，因此不要把当前介质直接当作 DD 母盘；先从安全备份恢复或使用健康副本。可评估的替代参数是内核支持的 MBR `root=PARTUUID=54292f90-01`，但尚未写入此菜单或实机验证。整盘 DD 克隆会复制 PARTUUID，同一台机器同时连接多个克隆时可能产生歧义。该 loader 未签名，Secure Boot 必须关闭。

测试新 EFI 文件时，在 GRUB 菜单按 `c` 进入命令行运行：

```text
videoinfo
```

若仍无模式，先检查新 EFI 文件的 SHA-256，并确认 `BOOTX64.EFI` 和 `grub.cfg` 都已更新；然后确认固件以纯 UEFI 模式启动、尝试主板直连接口/另一显示器或固件视频设置。若模块加载报错或 GOP 模式仍为空，应记录完整报错、显卡型号、固件版本、连接接口及目标分辨率；不要仅靠增加 Linux `video=` 参数猜测修复。若 GRUB 已能列出模式但 Linux 起动后显示异常，再单独诊断旧内核的 framebuffer/显卡驱动及显示器 EDID；那与 GRUB 菜单阶段的 GOP 枚举是不同层次。

## 先在虚拟机验证

安装 QEMU 和 OVMF 固件（例如 Debian/Ubuntu 包 `qemu-system-x86`、`ovmf`）。先按第 03 章 03.07.01 的流程，在磁盘镜像副本中追加 ESP，再用 QEMU + x64 OVMF、独立变量文件和 `snapshot=on` 验证；只连接测试镜像副本，不直通实体 U 盘。本次用串口调试菜单项启动，已到达 `glc login:`。无图形设备的 QEMU 出现 `no suitable video mode found`，但不妨碍本次内核启动；这仍不等价于实体机验证。GOP 模块更新后另用仅含 ESP 的虚拟 USB 检查 `videoinfo`，OVMF 列出了多个 EFI GOP 模式。实体新主板已能加载内核，但根分区挂载失败，详见上面的实机记录。

## 写入实体 USB

以下步骤会改写目标盘分区表，并格式化新分区。先备份重要数据；分区表和扇区备份应保存在另一块磁盘。**不要照抄 `/dev/sda`**：每次都通过传输类型、型号、序列号、容量、分区表和挂载点确认目标。只有确认目标与本案例相同，且现有分区起点、大小、类型完全一致时，才能使用下面的扇区参数。

本次目标是 31,029,460,992 字节的 Kingston DataTraveler 3.0，系统当时将它枚举为 `/dev/sda`。设备名会随机器变化；设备身份或布局不符就停止。

从仓库根目录执行，按检查结果将 `TARGET` 改为**整个 USB 磁盘**（例如 `/dev/sdX`，不能是分区），并将备份目录设在其他磁盘：

```sh
cd /path/to/myscript
TARGET=/dev/sdX
BACKUP_DIR='/另一块磁盘/WR-UEFI-backup'

lsblk -o NAME,PATH,TRAN,SIZE,MODEL,SERIAL,PTTYPE,FSTYPE,LABEL,UUID,MOUNTPOINTS
sudo udevadm info -q property -n "$TARGET"
sudo blockdev --getsize64 "$TARGET"
sudo sfdisk --dump "$TARGET"

# 本次目标容量是 31029460992 字节；不同容量或分区布局必须停止并重新评估
test "$(sudo blockdev --getsize64 "$TARGET")" = '31029460992'
mkdir -p "$BACKUP_DIR"
sudo sfdisk --dump "$TARGET" | tee "$BACKUP_DIR/partition-table.before.sfdisk"
sudo dd if="$TARGET" of="$BACKUP_DIR/mbr.before.bin" bs=512 count=1 status=progress
```

确认是 MBR、容量和分区表与本案例相符后，检查 `TARGET` 的所有分区都已卸载。只卸载实际显示为已挂载的分区；本次原挂载点是 `/media/tester/_` 和 `/media/tester/_usr_g`。不要对仍在使用的分区改写分区表。

```sh
findmnt -rn -S "${TARGET}1"
findmnt -rn -S "${TARGET}2"
# 若上面列出已挂载分区，只卸载实际挂载点，例如：
# sudo umount /实际挂载点

printf 'start=7792640, size=262144, type=ef\n' | sudo sfdisk --append "$TARGET"
sudo partprobe "$TARGET"
sudo udevadm settle
sudo sfdisk --dump "$TARGET"
```

继续之前逐项确认第 1、2 分区与备份一致，第 3 分区为 `start=7792640`、`size=262144`、`type=ef`。对 `/dev/sdX` 设备，可用以下方式核对第 3 分区的起点和大小（单位均为 512 字节扇区）：

```sh
PART3="${TARGET}3"
cat "/sys/class/block/$(basename "$PART3")/start"
sudo blockdev --getsz "$PART3"
test "$(cat "/sys/class/block/$(basename "$PART3")/start")" = '7792640'
test "$(sudo blockdev --getsz "$PART3")" = '262144'
```

任一断言失败都应停止；不要格式化。

确认第 3 分区未挂载、起点和大小完全正确后，才格式化并复制启动文件。用普通递归复制，不要用 `cp -a`：FAT 不支持 Unix 文件所有权，`cp -a` 会因保留所有者失败。

```sh
ESP_SOURCE="$PWD/GLU_DCU_OS/EFI"
ESP_MNT=$(mktemp -d)

sudo mkfs.vfat -F 32 -n EFI "$PART3"
sudo mount "$PART3" "$ESP_MNT"
sudo mkdir -p "$ESP_MNT/EFI"
sudo cp -r "$ESP_SOURCE/." "$ESP_MNT/EFI/"
cmp "$ESP_SOURCE/BOOT/BOOTX64.EFI" "$ESP_MNT/EFI/BOOT/BOOTX64.EFI"
cmp "$ESP_SOURCE/BOOT/grub.cfg" "$ESP_MNT/EFI/BOOT/grub.cfg"
sha256sum "$ESP_SOURCE/BOOT/BOOTX64.EFI" "$ESP_MNT/EFI/BOOT/BOOTX64.EFI"
sync
sudo umount "$ESP_MNT"
rmdir "$ESP_MNT"
sudo fsck.vfat -n "$PART3"
```

最后重新检查分区表、文件系统与 `lsblk` 输出；确认新 EFI 分区未挂载。若本机先前卸载了两个 ext3 分区，应把它们挂回原挂载点，例如本机使用 `/media/tester/_` 与 `/media/tester/_usr_g`：

```sh
sudo mkdir -p /media/tester/_ /media/tester/_usr_g
sudo mount "${TARGET}1" /media/tester/_
sudo mount "${TARGET}2" /media/tester/_usr_g
findmnt -rn -M /media/tester/_
findmnt -rn -M /media/tester/_usr_g
```

本次已将两个 ext3 分区恢复为读写挂载。

## 启动限制与后续改进

- 在目标机固件菜单选择 UEFI USB，并关闭 Secure Boot；本方案未在目标实体机上重启实测。
- GRUB 菜单通过根文件系统 UUID 定位内核，但当前内核仍使用 `root=/dev/sda1`。若目标机把此 USB 枚举成其他设备名，可能无法挂载根分区；`rootwait` 只等待设备出现，不能解决设备名变化。不要未经内核/initramfs验证就改成 `root=UUID=...`。
- 旧内核为 32 位，而 EFI GRUB 为 x86-64；QEMU 已证明本案例可以启动到登录提示，但 EFI runtime 有 32/64 位限制，且虚拟机不能验证目标硬件驱动和应用。
- 本次只追加 MBR 上的 EFI 分区，没有改成 GPT。固件必须支持从该可移动 MBR 盘的 EFI 分区启动。
- 发生异常时保留原分区备份，先核对目标设备身份和完整错误信息；不要直接把 MBR 备份写回正在使用的磁盘。
