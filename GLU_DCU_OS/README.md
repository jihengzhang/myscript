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

## 启动模式与磁盘分区概念

**BIOS/UEFI 描述固件如何启动，MBR/GPT 描述磁盘如何记录分区；它们是两个不同维度。** BIOS 常与 MBR 配合，UEFI 常与 GPT 配合，但 UEFI 在固件支持时也能从 MBR 磁盘启动。本案例保留 MBR，只新增 MBR 类型 `0xEF` 的 FAT32 EFI 分区（ESP）；并非把磁盘转换成 GPT。UEFI 固件对 MBR 磁盘及 ESP 类型的支持有差异，因此此布局不能保证适用于所有机器。

### BIOS 与 UEFI 启动链

- **传统 BIOS + MBR：** BIOS 读取并执行磁盘 LBA 0 中的 MBR 引导代码；引导代码再加载 GRUB 等 bootloader，由 bootloader 加载 Linux kernel 和可选的 initramfs。MBR 的 Active/Bootable 标志是否需要，取决于具体引导代码，不是所有 BIOS 启动的通用要求。
- **UEFI + MBR（本案例）：** 固件识别 MBR 上的 FAT32 ESP，通过启动项或可移动介质回退路径加载 `\EFI\BOOT\BOOTX64.EFI`；本案例由 GRUB EFI 程序读取同目录的 `grub.cfg`，再加载 kernel 和 initramfs。ESP 不必是第一个分区，但固件的启动项和回退行为各不相同。Secure Boot 还会验证启动链签名；本案例的 EFI 程序未签名，所以必须关闭 Secure Boot。

### LBA、MBR、GPT 与 ESP

- **LBA（Logical Block Addressing）** 是逻辑扇区编号；LBA 0 是磁盘首扇区。按常见的 512 字节逻辑扇区计算，LBA 2048 对应 1 MiB。
- **MBR（Master Boot Record）** 位于 LBA 0。传统 512 字节格式包含引导代码、四个分区表项和 `55 AA` 签名；最多四个主分区，使用扩展分区可再划分逻辑分区。其 32 位扇区地址在 512 字节逻辑扇区下通常将可寻址容量限制在约 2 TiB。MBR 没有标准的分区表 CRC 或备份副本。
- **GPT（GUID Partition Table）** 通常在 LBA 1 放主 Header，后续扇区存分区项，并在磁盘末尾保存备份；主、备结构有 CRC32 校验。分区类型和每个分区的唯一身份使用 GUID，常见实现通常支持 128 个分区。GPT 提供更好的扩展性和分区表冗余，但不会自动修复 ext3 文件内容，也不保证系统更快启动。
- **ESP（EFI System Partition）** 是 UEFI 固件读取 EFI 可执行文件的分区，通常使用 FAT。GPT 上的 ESP 有标准 Type GUID `C12A7328-F81F-11D2-BA4B-00A0C93EC93B`；MBR 上常用类型码 `0xEF`。它可以位于磁盘上的任意分区位置。

本案例第一个 ext3 分区从 **LBA 1** 开始；而 GPT 的主 Header 和分区项数组也占用磁盘开头的扇区。因此不能直接、无损地把当前布局原地改成 GPT，不能假定转换工具可以保留该分区。若需要 GPT，建议先完整备份，再在另一块测试盘上重新分区和恢复数据，并在目标硬件上验证后再考虑迁移。

### UUID、PARTUUID 与启动参数

- **文件系统 UUID** 存在文件系统元数据中。GRUB 的 `search --fs-uuid` 用它寻找含有 GRUB 配置、kernel 等文件的分区；Linux 内核参数 `root=UUID=...`（或 initramfs）用它寻找根文件系统。这两者可以指向不同分区。本案例菜单所在的 ESP 与 ext3 根分区就是不同分区。
- **PARTUUID** 标识分区而非文件系统。MBR 上 Linux 通常用磁盘签名和分区号生成它；GPT 则在分区项中保存独立的分区 GUID。MBR 转 GPT、改变 MBR 磁盘签名或分区编号都可能改变 PARTUUID，即使文件系统 UUID 未变。整盘克隆还可能造成重复的文件系统 UUID 或 PARTUUID。
- **GPT Disk GUID** 标识整块 GPT 磁盘，不等同于分区 PARTUUID 或文件系统 UUID。

检查启动模式、磁盘布局和配置引用时，可在原系统中只读收集信息：

```sh
fdisk -l
blkid
cat /proc/cmdline
cat /etc/fstab
ls /sys/firmware/efi
efibootmgr -v
```

`/sys/firmware/efi` 通常只在以 UEFI 模式启动时存在；`efibootmgr` 也需要 UEFI 环境。迁移前应逐项核对 GRUB 配置、内核命令行、`/etc/fstab`、initramfs 和应用脚本引用的是设备名、文件系统 UUID 还是 PARTUUID，并避免在同一台机器上连接标识重复的克隆盘。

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

上一版已部署文件的 SHA-256 是 `BOOTX64.EFI`：`ddbc07030f3d5e2de9114ca95e214d5dad4c04a627b1dfd209c8ddc1e9207e1d`、`grub.cfg`：`217cf01c632f291e8ec49315fedc6a414de589dc8297f864fae4aea41c17f625`。GOP 版本 EFI 的 SHA-256 为 `a4bba6d922687754fac94c6565073930fd26eee2ac26e7d0791d1cf781494d07`；加入 initramfs 前的菜单 SHA-256 为 `ce6da394760d5838f4cdc0c896958411b9fdf8367e96ad88f832865f58a08c61`。当前菜单和 initramfs 试验部署状态记录在下文。重新构建后的 EFI 二进制不保证字节级可重复；有差异时应先检查版本、配置和构建日志。

菜单 `grub.cfg` 是独立文件。仅修改菜单时，把新文件复制到 EFI 分区即可；只有修改内嵌 stub 或 GRUB 模块时才需要重新构建 `BOOTX64.EFI`。当前 EFI 程序未签名，目标机必须关闭 Secure Boot。

### GOP 与显示模式诊断

用户实机照片显示 `videoinfo` 的 supported video modes 列表为空，并出现 `no suitable video mode found`。旧版 standalone EFI 没有打包 `efi_gop`、`all_video` 等模块，这是 GRUB 无法枚举 UEFI GOP 模式的一个明确缺陷。本次新构建已把视频模块打包，并在 `embedded-grub.cfg` 中运行 `insmod all_video`、`insmod videoinfo`；各启动项在 `linux` 前设置 `gfxpayload=keep`。在隔离 QEMU + OVMF 测试中，新 loader 的 `videoinfo` 已列出 EFI GOP 模式（包括 1024x768、640x480、800x600 等 32 bpp 模式）；这验证了 loader 内的视频模块能工作，但不能代表实机固件提供相同模式。

`gfxpayload` 是 GRUB 环境变量，不是 Linux 内核参数。`keep` 只能让内核沿用 GRUB 当前使用的图形模式，不会为固件创建或补充显示模式。2026-12-24 GOP 版 loader 已部署到先前的 Kingston U 盘；其旧 loader 备份留在实体 ESP，旧备份不纳入项目。新版 loader SHA-256 与本目录构建文件一致：`a4bba6d922687754fac94c6565073930fd26eee2ac26e7d0791d1cf781494d07`。

随后用一只可丢弃的克隆 U 盘试验 initramfs：其第一、二分区分别仍为根 ext3 和 `/usr/g`，新增 128 MiB FAT32 ESP。新的 EFI 菜单使用 `root=UUID=4d4420dc-f869-4887-ae61-6dff5a776806`；initramfs 等待并用 `findfs` 解析 UUID、以只读方式挂载 ext3 根分区，再 `switch_root` 到 Wind River 的 `/sbin/init`。试验盘上的根分区与 `/usr/g` 曾通过离线只读 `e2fsck -fn`；ESP 上 EFI、菜单和旧 initramfs 的回读校验一致，临时文件读写测试及 `fsck.vfat -n` 通过。新菜单保留 EFI 程序启动时的 ESP 设备于 `$esp`，无需把此 ESP 的 FAT UUID 写死在菜单里。实机进入了 initramfs shell；隔离 QEMU 复现后发现目标 BusyBox 不含 `[` 和 `echo`，修正脚本后虚拟机已到达 `glc login:`。修正版本尚未写入实体盘或在目标机验证；`root=PARTUUID=54292f90-01` 尚未作为回退方案部署。

### Wind River initramfs 试验

必须从与 `bzImage-3.10.62-ltsi-WR6.0.0.18_standard` 匹配的 Wind River 根文件系统生成，不能拿 Ubuntu 的 initrd 替代。确认根分区未挂载并通过只读文件系统检查后，以 `ro,noload` 挂载根分区，再执行：

```sh
ROOT_PART='/dev/已核验的根分区'
ROOTFS_MNT=$(mktemp -d)
sudo mount -o ro,noload "$ROOT_PART" "$ROOTFS_MNT"
SOURCE_ROOT="$ROOTFS_MNT"
sudo -A env SOURCE_ROOT="$SOURCE_ROOT" ./GLU_DCU_OS/build-initramfs.sh
sudo umount "$ROOTFS_MNT"
rmdir "$ROOTFS_MNT"
```

`build-initramfs.sh` 使用目标系统的 32 位 BusyBox、`findfs`、`mount` 和运行库，生成 cpio.gz 到 `GLU_DCU_OS/.build/wrl-initramfs-3.10.62.cpio.gz`；该目录被忽略，不把从 Wind River 系统复制出的用户空间二进制提交到仓库。`initramfs/init` 接受 `root=UUID=` / `root=PARTUUID=`，等待最多约 30 秒，找到后只读挂载 ext3 根分区并切换到真实 init；目前仅验证了 UUID 路径。当前菜单从启动 ESP 加载 initramfs，不依赖固定的 ESP UUID。

这次新测试盘制作时枚举为 `/dev/sdc`，第 3 分区几何为 `start=7792640,size=262144,type=ef`，ESP UUID 为 `C056-C95F`。菜单 SHA-256 为 `84efbc50e62e979cd16a1ea94bb4fdbdc77179aacb6cd4dd9a771c89ca1424ab`；实体盘旧 initramfs SHA-256 为 `85827b5a9679b9d5ab37344acec4bd496a254cc29cf4603fccb57db881eaf4ef`，该版本存在上述 BusyBox 问题。修正后的 QEMU 测试归档 SHA-256 为 `a903f2d4c4d01d8f858b5c69f1a4c761f47c3e09d76d989e12c8fa6a73b64a4d`，尚未部署实体盘；重建归档不保证哈希相同。设备名会变化，操作前必须重新核验型号、序列号、容量和分区表。曾观测到 USB reset/device offline 及块设备读写 I/O 错误；initramfs 可处理设备枚举延迟、按 UUID 找根并减少早期根分区写入，但不能修复文件系统损坏，也不能防止 USB 断连或硬件 I/O 故障。若日志再次出现 `device offline`、`I/O error` 或文件系统 remount-ro，应先排查端口、连接和介质，停止启动盘写入；不要在仍挂载时拔盘。

测试新 EFI 文件时，在 GRUB 菜单按 `c` 进入命令行运行：

```text
videoinfo
```

若仍无模式，先检查新 EFI 文件的 SHA-256，并确认 `BOOTX64.EFI` 和 `grub.cfg` 都已更新；然后确认固件以纯 UEFI 模式启动、尝试主板直连接口/另一显示器或固件视频设置。若模块加载报错或 GOP 模式仍为空，应记录完整报错、显卡型号、固件版本、连接接口及目标分辨率；不要仅靠增加 Linux `video=` 参数猜测修复。若 GRUB 已能列出模式但 Linux 起动后显示异常，再单独诊断旧内核的 framebuffer/显卡驱动及显示器 EDID；那与 GRUB 菜单阶段的 GOP 枚举是不同层次。

## 先在虚拟机验证

安装 QEMU 和 OVMF 固件（例如 Debian/Ubuntu 包 `qemu-system-x86`、`ovmf`）。先按第 03 章 03.07.01 的流程，在磁盘镜像副本中追加 ESP，再用 QEMU + x64 OVMF、独立变量文件和 `snapshot=on` 验证；只连接测试镜像副本，不直通实体 U 盘。修正后的 initramfs 在该隔离环境中成功挂载根分区并到达 `glc login:`；网络关闭和虚拟硬件环境下仍有应用、NFS 等错误，不能代表实体硬件或应用验证。GOP 模块更新后另用仅含 ESP 的虚拟 USB 检查 `videoinfo`，OVMF 列出了多个 EFI GOP 模式。修正后的 initramfs 尚未部署实体盘。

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
INITRAMFS_SOURCE="$PWD/GLU_DCU_OS/.build/wrl-initramfs-3.10.62.cpio.gz"
ESP_MNT=$(mktemp -d)

sudo mkfs.vfat -F 32 -n EFI "$PART3"
sudo mount "$PART3" "$ESP_MNT"
sudo mkdir -p "$ESP_MNT/EFI"
sudo cp -r "$ESP_SOURCE/." "$ESP_MNT/EFI/"
sudo cp "$INITRAMFS_SOURCE" "$ESP_MNT/EFI/BOOT/wrl-initramfs-3.10.62.cpio.gz"
cmp "$ESP_SOURCE/BOOT/BOOTX64.EFI" "$ESP_MNT/EFI/BOOT/BOOTX64.EFI"
cmp "$ESP_SOURCE/BOOT/grub.cfg" "$ESP_MNT/EFI/BOOT/grub.cfg"
cmp "$INITRAMFS_SOURCE" "$ESP_MNT/EFI/BOOT/wrl-initramfs-3.10.62.cpio.gz"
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

- 在目标机固件菜单选择 UEFI USB，并关闭 Secure Boot；新菜单使用 initramfs 按根文件系统 UUID 寻找 ext3 分区、只读挂载后切换到 Wind River init。修正版目前仅在 QEMU 验证，尚未部署实体盘或实机验证。
- initramfs 能解决设备名变化和 USB 枚举延迟，不会修复 ext 元数据错误或硬件 I/O 故障。此前日志有 USB reset/device offline 及块设备 I/O 错误；拔盘前必须卸载，若再次掉线应先排查端口、连接和介质。
- 若 initramfs 试验无法完成启动，下一步才测试内核原生支持的 MBR `root=PARTUUID=54292f90-01`（不加载 initramfs）；整盘 DD 克隆会复制 PARTUUID，同机连接多个克隆时可能有歧义。
- 旧内核为 32 位，而 EFI GRUB 为 x86-64；QEMU 已证明本案例可以启动到登录提示，但 EFI runtime 有 32/64 位限制，且虚拟机不能验证目标硬件驱动和应用。
- 本次只追加 MBR 上的 EFI 分区，没有改成 GPT。固件必须支持从该可移动 MBR 盘的 EFI 分区启动。
- 发生异常时保留原分区备份，先核对目标设备身份和完整错误信息；不要直接把 MBR 备份写回正在使用的磁盘。


