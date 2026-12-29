# 制作 Wind River Linux 6.0.0.18 UEFI 启动盘

本文记录将现有 Wind River Linux 6.0.0.18 USB 系统盘增加 x86-64 UEFI 启动能力的实测步骤。它不是通用磁盘转换工具：目标盘布局不同、设备身份不确定、命令结果不符时都应停止。

## 从原始镜像到当前状态

以下是 `DCU/DCU5437777-02Rev2.img` 的实验记录，**不是其他 GLU 镜像已经验证的结果**。原始镜像约 3,990,454,272 字节，使用 MBR、两个 ext3 分区和 32 位 Wind River Linux 6.0.0.18；原启动方式按 Legacy BIOS 设计。DCU 与 GLU 原始镜像分别存放在 `GLU_DCU_OS/DCU/` 和 `GLU_DCU_OS/GLU/`，镜像均由 `.gitignore` 排除，不提交 Git。后续构建、备份和隔离测试文件集中在 `GLU_DCU_OS/EFI/.build/`。

1. **分析与保护原盘**：只读检查分区表、文件系统、内核和原启动参数；备份 MBR 与分区表。在副本上实验，保留原分区布局，不直接转换为 GPT。原根分区 UUID 为 `4d4420dc-f869-4887-ae61-6dff5a776806`，`/usr/g` UUID 为 `23ddf0a2-f48f-42b5-83ee-d044b7d065eb`。
2. **建立 UEFI 启动链**：构建独立的 x86-64 GRUB 2.12 `BOOTX64.EFI`，在 MBR 空闲空间追加 FAT32 EFI 分区，将 GRUB 菜单与启动文件写入 ESP。GRUB 通过根分区 UUID 找到原内核；原两个 ext3 分区和 BIOS 引导代码在分区改造时保留。未对原 BIOS 启动做最终实机回归测试。
3. **排查 GRUB 显示**：旧版 EFI 程序缺少 GOP 视频模块，实机曾出现 `no suitable video mode found` 和 `videoinfo` 模式列表为空。新版加入 GOP 等模块，菜单在加载内核前设置 `gfxpayload=keep`；QEMU + OVMF 已能列出 GOP 模式。`gfxpayload` 是 GRUB 设置，不是 Linux 内核参数，也不能保证不同实机的显示驱动可用。
4. **解决根分区定位**：实机曾以 `root=/dev/sda1` 启动后报 `VFS: Unable to mount root fs`。创建与目标系统用户空间匹配的 initramfs，等待 USB 并通过 `root=UUID=...` 找根分区，以只读方式挂载后切换到系统 init。首次实机进入 initramfs shell；QEMU 复现到目标 BusyBox 缺少 `[` 和 `echo`，修正为 shell 内建语法后，QEMU 到达 `glc login:`，实机也已进入系统。
5. **更新并验证测试 U 盘**：分别为 ProductCode 和 Kingston DataTraveler 测试盘准备 EFI 文件及修正后的 initramfs，核对文件回读；两盘修改前后分别做过离线只读文件系统检查。Kingston 曾在挂载时断开并出现 `device offline`、日志及块设备 I/O 错误，即使后续检查通过，也不能据此认定介质或连接长期可靠。`No Caching mode page found` 通常只是缓存模式提示，不能单独作为 I/O 故障证据。
6. **排查网络与图形**：目标机网络链路建立后可以 SSH 登录，但这不能证明 NFS 服务正常。QEMU 在断网条件下也出现 NFS 错误并能显示界面。实机 Xorg 的 VESA 驱动报告 `No V_BIOS found`、`no screens found`；确认存在 `/dev/fb0` 后，在隔离 QEMU 测试单屏 `fbdev` 配置，再写入两只测试 U 盘。**实机现已显示应用界面**；原 Xorg 配置保存在各盘 `/etc/X11/xorg.conf.pre-fbdev-20261225`。QEMU 和实机均有 `FBIOBLANK` 报错，QEMU 还出现 `FBIOPAN_DISPLAY` 警告，功能影响尚未完全确认。
7. **排查触摸屏**：实机 USB `0eef:c002` 被识别为 eGalax 触摸屏，内核使用 `hid-multitouch`，Xorg 通过 `evdev` 注册为 touchscreen。读取输入事件时已观察到坐标变化、按下和抬起；但界面没有可见指针，触摸操作是否传到应用或坐标是否正确**尚未确认**。旧 Xorg 配置还加载串口 DMC 驱动并报告 `reset err`，不能据此断定它是 USB 触摸问题的原因；目标系统未找到 `xinput` 和 `xev`，后续需用兼容该 32 位旧系统的工具继续排查。

QEMU 测试验证的是虚拟硬件环境，不等同于实体机的显示、触摸、网络或应用功能验证。实体机实验使用独立测试电脑；不同硬件和应用必须分别验证。

## 2026-12-28：启动配置记录与网卡驱动 POC

- 两版 OS 镜像、BIOS 中 USB/CPU/显示/网卡设置、启动录像摘要、已观察结果及后续测试计划，见[两版 OS 启动对比与后续测试计划](./两版OS启动对比与后续测试计划_2026-12-28.html)。录像只记录启动过程，不等于应用功能或硬件测试通过。
- 2026-12-28 新提供的现场 `uname -a` 照片确认：DCU 与 GLU 均运行 `3.10.62-ltsi-WR6.0.0.18_standard`、`i686`；DCU 内核构建时间为 2016-03-01 10:24:21 JST，GLU 为 2015-11-02 02:12:03 JST。两版 release 字符串相同，但内核二进制不同；测试盘与对应原始镜像的逐盘校验仍需确认。
- 板载网卡 PCI ID 为 `8086:0d9f`（Intel I225-IT）；目标内核为 32 位 x86 `3.10.62-ltsi-WR6.0.0.18_standard`。已有诊断显示没有可用的 `igc` 模块，不能把 BIOS/UEFI 网络驱动当作 Linux 驱动。
- 候选 IGC 源码保存在 `EFI/src/igc-i226-centos7-3.10/`，固定于 commit `62c309b4b841ecdb1dc23430706f3679f338fc30`。它面向 CentOS 7 的 3.10 内核分支，尚未验证适配 Wind River。
- 尚未找到与目标 `.18` 完全匹配的 32 位 Wind River SDK/build output/toolchain。公开线索中的 `3.10.62-ltsi-WR6.0.0.27_standard` 是不同更新版本，没有提供可用的内核构建树。对签名验证过的上游 Linux 3.10.62 i386 源码做的编译探测失败，候选驱动依赖多项该上游基线没有的网络、PCI、DMA、IRQ 和时间戳 API；未生成 `.ko`、未加载模块、未修改镜像或测试板。该结果不能证明 Wind River `.27` 或目标 `.18` 是否含有相应回移补丁。
- `codewarrior.zip` 是 CodeWarrior Development Studio for Microcontrollers V6.2，不是 Wind River Linux SDK。当前 Docker 构建环境也未成功构建；需先取得匹配的供应商/Wind River build output 和工具链，再做目标 ABI 的构建与隔离加载验证。
- GRUB 原始源码包、签名和 GNU keyring 归档在 `EFI/src/grub-2.12/`；IGC 与构建环境说明见 [`EFI/src/README.md`](./EFI/src/README.md)。临时解压树、生成 initramfs 和测试产物放在被忽略的 `EFI/.build/`，不作为源码归档。

## 2026-12-25：ES63XXX2 损坏镜像的实验启动盘

- `GLU/5332268-4_ES63XXX1.img` 和 `GLU/5332268-4_ES63XXX2.img` 的离线只读检查均发现根分区有待恢复的日志及空闲计数不一致，第二分区 `/usr/g` 有目录损坏；根分区检查返回 0 不代表健康。两份原始镜像均未修复或修改。
- 经用户确认，使用 XXX2 覆盖 ProductCode U 盘（当时为 `/dev/sdb`，序列号 `FC210FD207FFB`），完整镜像写入后回读 SHA-256 与原镜像一致；追加 128 MiB ESP，FAT UUID 为 `6395-456D`。EFI 程序、GLU 专用菜单和 initramfs 已卸载后回读比对，`fsck.vfat -n` 通过。
- XXX2 的内核、initramfs 依赖程序与库和此前 GLU 测试版本一致，复用了其 initramfs。**没有修改 Linux 分区的 Xorg 配置**；此前写在这只 U 盘上的配置和备份已被整盘覆盖。
- GLU 菜单保存在 `EFI/grub-glu-5332268.cfg`，部署时须作为 ESP 上的 `EFI/BOOT/grub.cfg` 使用；`EFI/BOOT/grub.cfg` 仍是原 DCU 镜像的菜单，不可混用。initramfs 含目标系统库，不提交 Git；应使用 `EFI/build-initramfs.sh` 和匹配的 Wind River 根文件系统重新生成。
- 从该启动盘构造的隔离 QEMU 副本使用串口调试菜单、独立 OVMF 变量和 `snapshot=on`，禁用网络；虚拟机到达 `glc login:`，但启动脚本报告 `./start_glc.sh: No such file or directory`，应用未验证。日志位于 `.build/es63xxx2-qemu.log`。QEMU 的根分区日志恢复只发生在快照中；实机启动时即使初始按只读挂载，ext3 日志恢复仍可能向 U 盘写入。
- 此盘仅用于实验，实机启动、显示、触摸和应用均未验证。EFI 程序未签名，需关闭 Secure Boot；若显示异常，注意镜像保留了原始多屏 Xorg 配置。

## 2026-12-25：GLU R6 CF 镜像的 UEFI 测试盘

- 源文件为 `GLU/GLU5332266-5-CF5332268-5R6 .img`，SHA-256 为 `b80a887a5097bd011ce3333790ee3a1ba0f6fa3a6b3095f10b624443634630f8`。原镜像两个 ext3 分区均有待恢复的日志，离线 `e2fsck -fn` 未报告其他错误，但未执行日志恢复，不能据此认定完全健康；原镜像未修改。
- 新菜单 `EFI/grub-glu-5332268-5r6.cfg` 使用根 UUID `9ec1782f-d233-4156-8bd0-28ccbfdbdbda`，保留原 BIOS 菜单的 `intel_idle.max_cstate=1 intel_pstate=disable`。其内核、initramfs 所用程序和库与此前 GLU initramfs 的构建输入一致，故复用该 initramfs。
- 隔离 QEMU 使用虚拟 USB、独立 OVMF 变量文件、串口菜单、`snapshot=on` 和断网模式，可进入 `glc login:`；应用启动脚本出现 NFS 路径缺失，桌面加载也有超时，不能据此认定应用或图形功能正常。日志分别为 `.build/glu-r6-qemu.log` 和 `.build/glu-r6-fbdev-qemu.log`。
- 经用户确认，使用该镜像覆盖 ProductCode U 盘（当时 `/dev/sdb`，序列号 `FC210FD207FFB`）；整镜像写入后回读 SHA-256 一致。ESP 从扇区 `7835648` 开始，位于完整 CF 镜像末尾之后，大小 `262144` 扇区，FAT UUID `A566-5272`。EFI 文件卸载后回读一致，FAT 检查通过。
- 按用户选择，将 U 盘根分区的 Xorg 改为已在独立副本中测试的单屏 fbdev 配置；原文件备份为 `/etc/X11/xorg.conf.pre-glu-r6-fbdev`。更改时 U 盘根分区的日志被恢复，卸载后的只读 `e2fsck` 未报告错误；`/usr/g` 仍有待恢复日志。实机启动、显示分辨率、触摸和应用均未验证。

## 更换 GLU 镜像时的检查顺序

1. **保留原件和备份**：先确认新镜像来源、大小和校验值，保留只读原件；建立独立副本，在副本中进行改动。不要将大容量 `.img` 或 `.build/` 中间文件加入 Git。
2. **重新分析布局和系统**：检查 MBR/GPT、扇区大小、每个分区的起点和末尾、文件系统、空闲空间、内核架构及版本、原始引导方式和参数；检查根分区、其他挂载分区、`/etc/fstab`、GRUB 配置与现有 initramfs。不能照搬本案例扇区号、UUID、内核路径或启动参数。
3. **决定启动方案**：确认目标固件、Secure Boot、内核与 GRUB 兼容性；检查现有 ESP 或经核实的空闲空间，再决定是否建立 EFI 分区。若使用本项目的 GRUB 菜单，须按新镜像更新各启动项中的根分区 UUID 和内核路径，并检查其他挂载引用；`initramfs/init` 从内核命令行读取 UUID，并未写死本案例 UUID。若内核、模块或用户空间发生变化，应检查 initramfs 的架构、依赖和驱动兼容性，必要时使用新系统的匹配文件重建并验证。
4. **先隔离测试再写盘**：使用单独的 QEMU 镜像副本、OVMF 变量文件、虚拟 USB 和串口日志；先验证引导、根分区及其他必需分区，再测试应用。QEMU 临时运行用 `snapshot=on`；修改副本本身必须明确记录并校验，绝不直通实体盘。
5. **逐项部署和实测**：写入前重新核对目标磁盘型号、序列号、容量、挂载点及分区表，并确认备份；卸载相关分区后操作。完成后卸载再只读回读比较文件，并检查文件系统。实机分别记录 GRUB、内核、网络、Xorg、输入设备和应用结果；原配置先备份，`xorg-fbdev.patch` 只有在新配置确实匹配且测试通过时才可考虑使用。

整盘 DD 克隆会复制分区表、文件系统 UUID 和 PARTUUID；多只克隆盘同时连接可能导致定位歧义。对经核实的本案例 MBR 布局，可考虑只复制从磁盘开头到**最后所需分区末尾**的区间制作较小整盘镜像，但须先确认后面没有其他分区、引导数据或需要保留的扇区，目标盘容量也必须足够；其他布局（尤其 GPT）不能直接套用。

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

首分区从扇区 1 开始，不能直接转换成 GPT；转换会涉及移动或重建现有分区。追加 EFI 分区时没有格式化或改写两个 ext3 文件系统；后续为显示试验修改了根分区的 Xorg 配置。没有实机复测 BIOS 启动。
本次使用 GRUB 2.12，是因为系统自带 GRUB 2.06 在本案例的 x64 OVMF 与 32 位内核组合中未能加载内核。

- `EFI/build-efi.sh`：从已构建的 GRUB 2.12 build tree 生成独立 EFI 程序，输出到 `GLU_DCU_OS/EFI/BOOT/BOOTX64.EFI`。
- `EFI/embedded-grub.cfg`：EFI 程序内嵌的 stub，搜索并载入 EFI 分区上的外部菜单。
- `EFI/BOOT/grub.cfg`：实际启动菜单；同目录的 `BOOTX64.EFI` 和该菜单就是写入 ESP 的文件。
- `EFI/src/grub-2.12/grub-2.12.tar.xz`、`.sig`、`gnu-keyring.gpg`：可随项目归档的上游 GRUB 源码包及其签名材料。源码包 SHA-256 为 `f3c97391f7c4eaa677a78e090c7e97e6dc47b16f655f04683ebd37bef7fe0faa`。`EFI/.build/grub-2.12/` 是从该归档解出的临时源码/构建工作区，不是唯一源码副本。
- `EFI/build-efi.sh` 只构建 `BOOTX64.EFI`；`EFI/build-initramfs.sh` 需要匹配的 Wind River 根文件系统。`EFI/build-install-initramfs.sh` 为 GLU 启动菜单生成独立安装 initramfs；其中的 `EFI/install-to-local-disk.sh` 负责目标盘检查、分区、文件复制、fstab/GRUB UUID 更新和 EFI 文件部署。安装流程已在独立 QEMU 虚拟盘测试，尚未在实体目标盘执行。

通用 EFI 菜单提供正常启动、vendor mode 和串口调试入口；两份 GLU 专用菜单模板另增加“安装到本地磁盘”入口。EFI loader 内置 `efi_gop`、`efi_uga`、`video`、`video_fb`、`all_video` 与 `videoinfo`，并在启动菜单前加载视频驱动，以便查询 UEFI GOP 提供的模式。原系统的 ext3 根分区与 `/usr/g` 不包含在 EFI 目录中，也不会被 EFI 构建脚本复制或格式化。

## 准备 GRUB 构建环境

准备 C 编译器、`make`、`bison`、`flex`、`gnupg` 等 GRUB 构建依赖，以及分区/文件系统工具 `util-linux`、`parted`、`dosfstools`。Debian/Ubuntu 可先安装：

```sh
sudo apt-get install build-essential bison flex gnupg util-linux parted dosfstools
```

上游源码包、签名和 GNU keyring 已归档在 `GLU_DCU_OS/EFI/src/grub-2.12/`；不要把唯一源码副本放在被忽略的 `EFI/.build/`。从仓库根目录执行以下步骤，先核对归档哈希并用随包 keyring 验证签名，然后在 `EFI/.build/` 下创建全新的临时源码树和 build tree，避免覆盖已有工作树：

```sh
set -eu
REPO_ROOT=$(git rev-parse --show-toplevel)
mkdir -p "$REPO_ROOT/GLU_DCU_OS/EFI/.build"
WORK=$(mktemp -d "$REPO_ROOT/GLU_DCU_OS/EFI/.build/grub-2.12.XXXXXX")
GRUB_ARCHIVE="$REPO_ROOT/GLU_DCU_OS/EFI/src/grub-2.12/grub-2.12.tar.xz"
GRUB_SIGNATURE="$REPO_ROOT/GLU_DCU_OS/EFI/src/grub-2.12/grub-2.12.tar.xz.sig"
GNU_KEYRING="$REPO_ROOT/GLU_DCU_OS/EFI/src/grub-2.12/gnu-keyring.gpg"

printf '%s  %s\n' \
  'f3c97391f7c4eaa677a78e090c7e97e6dc47b16f655f04683ebd37bef7fe0faa' \
  "$GRUB_ARCHIVE" | sha256sum --check -

mkdir -p -m 700 "$WORK/gnupg"
gpg --batch --homedir "$WORK/gnupg" --import "$GNU_KEYRING"
gpg --batch --homedir "$WORK/gnupg" \
  --verify "$GRUB_SIGNATURE" "$GRUB_ARCHIVE"

tar -xf "$GRUB_ARCHIVE" -C "$WORK"
SOURCE="$WORK/grub-2.12"
printf 'depends bli part_gpt\n' > "$SOURCE/grub-core/extra_deps.lst"
mkdir -p "$SOURCE/build"
BUILD="$SOURCE/build"
cd "$BUILD"
../configure --with-platform=efi --target=x86_64 --disable-werror
make -j2

cd "$REPO_ROOT"
export GRUB_BUILD_DIR="$BUILD"
./GLU_DCU_OS/EFI/build-efi.sh
```

注意：此次签名检查显示签名匹配，但签名密钥已过期；“Good signature”本身不足以证明密钥当前可信，应独立核验密钥指纹、有效期和来源。若无法建立对签名密钥的信任，应停止并先验证发布来源。GRUB 2.12 发布包缺少 `grub-core/extra_deps.lst`，构建前需在临时 `.build/` 解压副本中补入 `depends bli part_gpt`；不要改写归档的上游 tarball。

脚本会检查 `grub-mkstandalone` 确为 GRUB 2.12，并将输出写到 `GLU_DCU_OS/EFI/BOOT/BOOTX64.EFI`。在同一 shell 中验证刚构建的脚本和产物；若新开 shell，先将 `BUILD` 设为该次临时构建目录：

```sh
REPO_ROOT=$(git rev-parse --show-toplevel)
BUILD=${GRUB_BUILD_DIR:-"$REPO_ROOT/GLU_DCU_OS/EFI/.build/grub-2.12/build"}
"$BUILD/grub-script-check" "$REPO_ROOT/GLU_DCU_OS/EFI/embedded-grub.cfg"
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

随后用一只可丢弃的克隆 U 盘试验 initramfs：其第一、二分区分别仍为根 ext3 和 `/usr/g`，新增 128 MiB FAT32 ESP。新的 EFI 菜单使用 `root=UUID=4d4420dc-f869-4887-ae61-6dff5a776806`；initramfs 等待并用 `findfs` 解析 UUID、以只读方式挂载 ext3 根分区，再 `switch_root` 到 Wind River 的 `/sbin/init`。试验盘上的根分区与 `/usr/g` 曾通过离线只读 `e2fsck -fn`；ESP 上 EFI、菜单和旧 initramfs 的回读校验一致，临时文件读写测试及 `fsck.vfat -n` 通过。新菜单保留 EFI 程序启动时的 ESP 设备于 `$esp`，无需把此 ESP 的 FAT UUID 写死在菜单里。实机进入了 initramfs shell；隔离 QEMU 复现后发现目标 BusyBox 不含 `[` 和 `echo`，修正脚本后虚拟机已到达 `glc login:`，目标机也已用修正版进入系统；`root=PARTUUID=54292f90-01` 尚未作为回退方案部署。

### Wind River initramfs 试验

必须从与 `bzImage-3.10.62-ltsi-WR6.0.0.18_standard` 匹配的 Wind River 根文件系统生成，不能拿 Ubuntu 的 initrd 替代。确认根分区未挂载并通过只读文件系统检查后，以 `ro,noload` 挂载根分区，再执行：

```sh
ROOT_PART='/dev/已核验的根分区'
ROOTFS_MNT=$(mktemp -d)
sudo mount -o ro,noload "$ROOT_PART" "$ROOTFS_MNT"
SOURCE_ROOT="$ROOTFS_MNT"
sudo -A env SOURCE_ROOT="$SOURCE_ROOT" ./GLU_DCU_OS/EFI/build-initramfs.sh
sudo umount "$ROOTFS_MNT"
rmdir "$ROOTFS_MNT"
```

`EFI/build-initramfs.sh` 使用目标系统的 32 位 BusyBox、`findfs`、`mount` 和运行库，生成 cpio.gz 到 `GLU_DCU_OS/EFI/.build/wrl-initramfs-3.10.62.cpio.gz`；该目录被忽略，不把从 Wind River 系统复制出的用户空间二进制提交到仓库。`initramfs/init` 接受 `root=UUID=` / `root=PARTUUID=`，等待最多约 30 秒，找到后只读挂载 ext3 根分区并切换到真实 init；目前仅验证了 UUID 路径。当前菜单从启动 ESP 加载 initramfs，不依赖固定的 ESP UUID。

这次新测试盘制作时枚举为 `/dev/sdc`，第 3 分区几何为 `start=7792640,size=262144,type=ef`，ESP UUID 为 `C056-C95F`。菜单 SHA-256 为 `84efbc50e62e979cd16a1ea94bb4fdbdc77179aacb6cd4dd9a771c89ca1424ab`；旧 initramfs SHA-256 为 `85827b5a9679b9d5ab37344acec4bd496a254cc29cf4603fccb57db881eaf4ef`，该版本存在上述 BusyBox 问题。修正后的 QEMU 测试归档 SHA-256 为 `a903f2d4c4d01d8f858b5c69f1a4c761f47c3e09d76d989e12c8fa6a73b64a4d`；2026-12-25 两只实体测试盘均已更新或确认该版本，重建归档不保证哈希相同。设备名会变化，操作前必须重新核验型号、序列号、容量和分区表。曾观测到 USB reset/device offline 及块设备读写 I/O 错误；initramfs 可处理设备枚举延迟、按 UUID 找根并减少早期根分区写入，但不能修复文件系统损坏，也不能防止 USB 断连或硬件 I/O 故障。若日志再次出现 `device offline`、`I/O error` 或文件系统 remount-ro，应先排查端口、连接和介质，停止启动盘写入；不要在仍挂载时拔盘。

### Xorg 单屏 fbdev 试验（2026-12-25）

目标机使用修正后的 initramfs 进入系统并可通过 SSH 登录，但原 Xorg 配置的 VESA 屏幕报告 `No V_BIOS found`、`no screens found`。目标机 `/proc/fb` 显示 `EFI VGA`，`/dev/fb0` 存在，先后记录过 800x600x32 和 640x480x32；未看到 `/dev/dri`。`xorg-fbdev.patch` 仅针对原 `xorg.conf` 的 `ServerLayout`，把三个屏幕改为单独使用原有的 `Screen2`/`Card2`（`fbdev`），保留原输入设备配置。此补丁只适用于与原文件匹配的配置；应先备份并用 `patch --dry-run` 检查，不能盲目应用于其他设备。

隔离 QEMU 使用 EFI framebuffer 800x600x24 时，Xorg 日志确认 `FBDEV(0): hardware: EFI VGA` 并显示应用界面，但同时有 `FBIOBLANK: Invalid argument` 和 `FBIOPAN_DISPLAY: Invalid argument`；离线网络下 NFS 和应用配置仍有错误。QEMU 不等同于目标机的 32 位像素 framebuffer，也不能验证触摸、设备控制、显示完整性或应用安全。不得用于患者或实际操作。

两只测试 U 盘已写入该 Xorg 修改，原配置保存在各自根分区的 `/etc/X11/xorg.conf.pre-fbdev-20261225`；修改后卸载再只读挂载回读一致。两盘的修正 initramfs 也已回读确认一致；旧版 initramfs 的备份保留在 ProductCode 测试盘 ESP。两盘修改前后 ext3 和 FAT 离线只读检查通过；其中 Kingston 盘曾发生 USB 离线及 I/O 错误，检查通过不保证硬件可靠。实机已显示界面，触摸和应用功能尚未完全验证；测试前不要同时连接 UUID 相同的克隆盘。

测试新 EFI 文件时，在 GRUB 菜单按 `c` 进入命令行运行：

```text
videoinfo
```

若仍无模式，先检查新 EFI 文件的 SHA-256，并确认 `BOOTX64.EFI` 和 `grub.cfg` 都已更新；然后确认固件以纯 UEFI 模式启动、尝试主板直连接口/另一显示器或固件视频设置。若模块加载报错或 GOP 模式仍为空，应记录完整报错、显卡型号、固件版本、连接接口及目标分辨率；不要仅靠增加 Linux `video=` 参数猜测修复。若 GRUB 已能列出模式但 Linux 起动后显示异常，再单独诊断旧内核的 framebuffer/显卡驱动及显示器 EDID；那与 GRUB 菜单阶段的 GOP 枚举是不同层次。

## 先在虚拟机验证

安装 QEMU 和 OVMF 固件（例如 Debian/Ubuntu 包 `qemu-system-x86`、`ovmf`）。先按第 03 章 03.07.01 的流程，在磁盘镜像副本中追加 ESP，再用 QEMU + x64 OVMF、独立变量文件和 `snapshot=on` 验证；只连接测试镜像副本，不直通实体 U 盘。修正后的 initramfs 在该隔离环境中成功挂载根分区并到达 `glc login:`；网络关闭和虚拟硬件环境下仍有应用、NFS 等错误，不能代表实体硬件或应用验证。GOP 模块更新后另用仅含 ESP 的虚拟 USB 检查 `videoinfo`，OVMF 列出了多个 EFI GOP 模式。修正后的 initramfs 和单屏 fbdev 配置已用于目标机启动并显示界面；触摸和应用功能仍待验证。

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
INITRAMFS_SOURCE="$PWD/GLU_DCU_OS/EFI/.build/wrl-initramfs-3.10.62.cpio.gz"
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

挂载状态取决于当前操作；本次最终更新两只测试 U 盘后，均已卸载以便安全移除。

## 创建 GLU USB 安装盘并安装到 64GB 本地磁盘

安装盘仍从 GLU USB 启动，但提供两个主要菜单项：第一项正常启动 WR6；第二项启动独立安装 initramfs。安装 initramfs 将 USB 上的根分区和 `/usr/g` 以只读方式挂载，再使用该 WR6 用户空间运行安装脚本。安装脚本先显示“预览 / 安装 / 退出”文本菜单，安装前要求输入目标整盘设备并再次键入 `ERASE /dev/...` 确认。退出会继续正常启动 USB 系统。**脚本不会按磁盘容量自动选择目标盘。**

目前安装确认界面是文本界面。GRUB 或 initramfs 阶段是否能接收触摸输入尚未验证；若触摸无效，需接入 USB 键盘完成选择和确认。安装脚本不依赖完整桌面，不会把运行中的 USB 源盘当目标盘，也会拒绝源盘本身、分区设备和含有已挂载文件系统的磁盘。

### 准备菜单与 initramfs

两个 GLU 菜单模板绑定不同的源系统 UUID 和 `/usr/g` UUID，必须选与 USB 上实际镜像相符的一份：

| USB 来源 | GRUB 菜单模板 |
| --- | --- |
| `5332268-4_ES63XXX1.img` | `GLU_DCU_OS/EFI/grub-glu-5332268.cfg` |
| `GLU5332266-5-CF5332268-5R6 .img` | `GLU_DCU_OS/EFI/grub-glu-5332268-5r6.cfg` |

先将匹配镜像的根文件系统和 `/usr/g` 分区以只读方式挂载到 `SOURCE_ROOT` 及其 `/usr/g` 子目录，并确认两个 UUID 与 GRUB 菜单中的 `root=UUID=...`、`source_g=UUID=...` 一致。两份模板里第二项菜单的源 UUID 仅适用于表中列出的镜像；其他镜像必须先核对 UUID，不能照搬。

例如，若从仓库中的镜像准备构建源，镜像的 p1 是根文件系统、p2 是 `/usr/g`。先以只读 loop 设备打开，并在未挂载状态下做只读文件系统检查：

```sh
REPO_ROOT=$(git rev-parse --show-toplevel)
IMAGE="$REPO_ROOT/GLU_DCU_OS/GLU/GLU5332266-5-CF5332268-5R6 .img"
SOURCE_ROOT='/mnt/glu-source'
sudo -A mkdir -p "$SOURCE_ROOT"
LOOP=$(sudo -A losetup --find --show --read-only --partscan "$IMAGE")
printf 'Read-only loop device: %s\n' "$LOOP"
sudo -A e2fsck -fn "${LOOP}p1"
sudo -A e2fsck -fn "${LOOP}p2"
sudo -A mount -o ro,noload "${LOOP}p1" "$SOURCE_ROOT"
sudo -A mount -o ro,noload "${LOOP}p2" "$SOURCE_ROOT/usr/g"
```

只有两个 `e2fsck -fn` 都报告干净、返回成功，且 `dumpe2fs -h` 的文件系统特性中**没有** `needs_recovery` 时才继续。`e2fsck -fn` 跳过日志恢复时即使返回 0，也不表示日志干净。若检查发现错误或待恢复日志，不要对原镜像自动修复；先复制镜像，在副本上卸载后人工评估并修复，再重新只读挂载。使用现有 USB 时也要确保源盘已正常关机，并对未挂载的 root 与 `/usr/g` 分区做同样的离线检查。安装 initramfs 会再次检查，并在任何源分区不干净时拒绝安装。

从仓库根目录执行。以下示例使用 CF5332268-5 R6 菜单；若 USB 使用 ES63XXX1，替换 `GRUB_MENU`。`SOURCE_ROOT` 必须是与该镜像匹配的 WR6 根文件系统：

```sh
set -eu
REPO_ROOT=$(git rev-parse --show-toplevel)
SOURCE_ROOT='/mnt/已只读挂载的GLU根分区'
GRUB_MENU="$REPO_ROOT/GLU_DCU_OS/EFI/grub-glu-5332268-5r6.cfg"

sudo -A env SOURCE_ROOT="$SOURCE_ROOT" \
  "$REPO_ROOT/GLU_DCU_OS/EFI/build-initramfs.sh"

sudo -A env SOURCE_ROOT="$SOURCE_ROOT" GRUB_MENU="$GRUB_MENU" \
  "$REPO_ROOT/GLU_DCU_OS/EFI/build-install-initramfs.sh"
```

构建器会检查所需的 `sfdisk`、`partprobe`、`mkfs.ext3`、`mkfs.vfat`、`e2fsck`、`dumpe2fs`、`tar` 等工具是否存在于该 WR6 根文件系统；缺少工具或源 UUID/菜单不匹配时应停止，不要把安装 initramfs 部署到 USB。**目前记录中的原始 GLU 镜像曾检测到待恢复日志；安装启动会在任何写盘前拒绝不干净的 root 或 `/usr/g`。**先在离线副本上评估并修复，或确保 USB 正常关机后离线检查确认干净。不要为试运行而绕过检查。

构建成功后，将 USB **自己的** EFI 分区挂载到已核实的挂载点，再复制匹配菜单及两份 initramfs：

```sh
ESP_MNT='/mnt/已核实的GLU_USB_EFI分区'
GRUB_MENU="$REPO_ROOT/GLU_DCU_OS/EFI/grub-glu-5332268-5r6.cfg"
sudo -A findmnt "$ESP_MNT"
sudo -A test -d "$ESP_MNT/EFI/BOOT"
sudo -A cp "$GRUB_MENU" "$ESP_MNT/EFI/BOOT/grub.cfg"
sudo -A cp "$REPO_ROOT/GLU_DCU_OS/EFI/.build/wrl-initramfs-3.10.62.cpio.gz" \
  "$ESP_MNT/EFI/BOOT/"
sudo -A cp "$REPO_ROOT/GLU_DCU_OS/EFI/.build/wrl-install-initramfs-3.10.62.cpio.gz" \
  "$ESP_MNT/EFI/BOOT/"
sync
sudo -A sha256sum "$ESP_MNT/EFI/BOOT/BOOTX64.EFI" \
  "$ESP_MNT/EFI/BOOT/grub.cfg" \
  "$ESP_MNT/EFI/BOOT/wrl-initramfs-3.10.62.cpio.gz" \
  "$ESP_MNT/EFI/BOOT/wrl-install-initramfs-3.10.62.cpio.gz"
sudo -A umount "$ESP_MNT"
```

复制前务必确认 `ESP_MNT` 确实是启动 U 盘的 EFI 分区，而不是目标计算机磁盘。复制后正常卸载 EFI 分区。安装 initramfs 将 EFI loader、所选 GLU 菜单模板和正常启动 initramfs 一并打包，用于把可独立启动的 EFI 文件部署到目标盘。

### 在目标计算机上分阶段验证

把**构建出的安装 initramfs 和菜单文件**复制到 U 盘后，可以在目标计算机上先做非破坏性验证，但并不等于已能安全安装：

1. 从 UEFI USB 启动，先确认原有“正常启动”项仍能进入 WR6。
2. 选择“Install to local disk (64GB)”。确认安装 initramfs 能找到 USB 的 root 和 `/usr/g`、通过只读文件系统检查，并出现文本菜单。触摸输入尚未验证；触摸无响应时可用 USB 键盘。
3. 只选择预览选项，检查目标盘型号、序列号、容量和分区布局；退出后确认能继续启动 USB。预览不会改动磁盘。
4. **首次实际安装仅使用明确可擦除的空白/测试磁盘**，不可拿目标机唯一系统盘或含有资料的盘试验。对照屏幕上的设备路径和序列号，再输入完整擦除确认词。安装会重建整块所选磁盘的分区表及文件系统。
5. 只有安装完成、关机拔掉 USB 后，才单独验证本地盘启动；随后再检查根分区、`/usr/g`、网卡、显示、触摸和应用。

因此，“把脚本写进 U 盘”本身不够：GRUB 菜单引用的是构建好的 `wrl-install-initramfs-3.10.62.cpio.gz`，该 initramfs 才包含脚本和安装工具。先按上一节从匹配且干净的 WR6 源构建 initramfs，再复制菜单和 initramfs。安装流程尚未实机验证；即使预览通过，第一次真实写盘也应使用可丢弃测试盘。

若源系统来自前述只读 loop 镜像，完成构建后卸载并解除 loop 设备：

```sh
sudo -A umount "$SOURCE_ROOT/usr/g"
sudo -A umount "$SOURCE_ROOT"
sudo -A losetup -d "$LOOP"
```

### 目标盘布局与安装行为

当前脚本针对新的 64GB 级本地磁盘，使用 MBR + FAT32 EFI，不执行整盘 `dd`。EFI 分区为 512 MiB；根分区容量从当前源根分区读取并按原容量创建（若目标逻辑扇区较大，则向上取整到整扇区）；`/usr/g` 使用剩余空间。分区起点按 1 MiB 对齐，并根据目标盘逻辑扇区大小调整扇区数：

| 分区 | 布局 | 用途 |
| --- | --- | --- |
| 1 | 512 MiB，MBR 类型 `0xEF`，FAT32 | UEFI 启动文件 |
| 2 | 与源根分区相同或略大于源容量，MBR 类型 `0x83`，ext3 | WR6 根文件系统 |
| 3 | 磁盘剩余空间，MBR 类型 `0x83`，ext3 | `/usr/g`，格式化时直接使用剩余容量 |

启动第二项后，用户可先选预览目标布局；确认安装时需输入整盘路径（例如 `/dev/sda`，NVMe 设备例如 `/dev/nvme0n1`），检查显示的型号、序列号和容量，然后再次输入完整的 `ERASE <目标整盘路径>`。脚本要求目标至少约 51 GB、必须是未挂载的整盘，并拒绝包含当前 USB 根分区或 `/usr/g` 的设备。**所有目标盘分区都会被重建；目标盘原有内容不可恢复。**

安装时从只读源文件系统分别归档复制 `/` 与 `/usr/g`，保留数字 UID/GID、权限、符号链接和硬链接；不复制运行时 `/dev`、`/proc`、`/sys`、`/run` 等内容。initramfs 在挂载源盘前对两个分区执行只读 `e2fsck -fn`；若文件系统不干净或检查失败，会中止安装，不会自动修复源盘。脚本生成新的 ext3 文件系统 UUID，更新目标 `/etc/fstab` 的 `/`、`/usr/g` 项，复制 GRUB EFI 程序和正常 initramfs，并生成只启动目标根 UUID 的 GRUB 菜单。目标机需关闭 Secure Boot；完成后关机、拔掉 USB，再单独验证本地盘启动。

这是首轮 POC，尚未在真实 64GB 目标盘上验证目标机器的固件、存储控制器、网卡、显示、触摸或应用兼容性。USB 与本地盘不要同时用于启动测试前未核对的相同 UUID 克隆；本脚本会生成新的 root 与 `/usr/g` UUID，但安装后仍应检查实际启动日志与挂载情况。

### 2026-12-29：GLU R6 安装镜像试验

- 基于 `GLU/GLU5332266-5-CF5332268-5R6 .img` 生成本地 `GLU/GLU5332266-5-CF5332268-5R6_install.img`；原镜像未修改。只在副本的两个 ext3 分区恢复日志并检查，然后添加 128 MiB EFI 分区和安装所需文件。
- 副本根分区采用此前的单屏 fbdev 配置，不强制分辨率；原 Xorg 配置备份为 `/etc/X11/xorg.conf.pre-glu-r6-fbdev`。它不是自动检测显示器或触摸校准，目标设备仍须验证。
- 在断网 QEMU/OVMF 中以该镜像的测试副本启动安装菜单，向独立的 64 GiB 虚拟 SATA 盘安装；分区、复制和离线文件系统检查完成。拔除虚拟 USB 后，本地虚拟盘能进入系统并显示应用画面，但画面报告版本不匹配，不能据此认定应用功能正常。
- WR6 自带 util-linux 2.23.2 的旧版 `sfdisk` 路径仅支持 512 字节逻辑扇区；其他旧版本拒绝安装。**本镜像仍属测试版，尚未写入实体 U 盘或在实体目标盘安装。**实体机的显示、触摸、网卡及应用须另行验证，实际写入会清空整块目标盘。

#### 自动构建与图形入口

`EFI/build-install-image.sh` 接收原始镜像、尚不存在的输出文件及显示配置：

```sh
sudo -A bash GLU_DCU_OS/EFI/build-install-image.sh \
  'GLU_DCU_OS/GLU/GLU5332266-5-CF5332268-5R6 .img' \
  '/path/to/new-install.img' fbdev
```

`fbdev` 在副本中备份原 Xorg 配置并应用单屏补丁；`original` 保留原显示配置。也可在 [USB IMG 工具](../burn_usb/readme.md)中选择源镜像并点击“构建 GLU 安装镜像…”。构建需管理员授权、loop 设备、能运行 32 位 x86 用户程序的 Linux 主机、约 4 GiB 输出空间及 `util-linux`、`e2fsprogs`、`dosfstools`、`cpio`、`gzip`、`patch` 等宿主工具。输出目录所在文件系统需支持硬链接和文件属主，建议使用本地 ext4；输出为当前用户所有（直接以 root 运行则归 root）。

**范围限制**：脚本只接受 SHA-256 为 `b80a887a5097bd011ce3333790ee3a1ba0f6fa3a6b3095f10b624443634630f8` 的上述原始 GLU R6 镜像，不支持其他 IMG；此限制同时保证固定分区位置、UUID、内核和安装工具匹配。脚本会以管理员权限在已验证镜像中运行构建所需程序，因此不可随意更改该限制。脚本只修改同目录私有工作副本：恢复 ext3 日志、可选修改 Xorg、构建两个 initramfs、追加 EFI 分区，卸载后检查并回读 EFI 文件。检查完成才生成新文件，不覆盖已有文件；若卸载或 loop 清理失败，保留工作目录并报错，须由管理员检查处理。

构建成功仅表示文件系统及 EFI 文件检查通过，不等同实体机安装或应用通过；源盘 UUID 被保留，避免同时连接 UUID 相同的克隆。单屏 fbdev 不自动匹配分辨率。Secure Boot 须关闭；I225 网卡驱动、触摸及应用仍需单独验证。

自动构建脚本的 `fbdev` 和 `original` 两种选择均已使用上述原始镜像完成构建、检查和显示配置核对；新生成的 `fbdev` 镜像在断网 QEMU/OVMF 中启动到应用画面，仍提示 OS 版本不匹配。前述完整虚拟安装试验使用的是手工生成的安装镜像；自动构建生成的镜像尚未重复完整安装或实体机测试。

## 启动限制与后续改进

- 在目标机固件菜单选择 UEFI USB，并关闭 Secure Boot；新菜单使用 initramfs 按根文件系统 UUID 寻找 ext3 分区、只读挂载后切换到 Wind River init。修正版已用于目标机启动，单屏 fbdev 已显示应用界面；触摸和应用功能仍待验证。
- initramfs 能解决设备名变化和 USB 枚举延迟，不会修复 ext 元数据错误或硬件 I/O 故障。此前日志有 USB reset/device offline 及块设备 I/O 错误；拔盘前必须卸载，若再次掉线应先排查端口、连接和介质。
- 若 initramfs 试验无法完成启动，下一步才测试内核原生支持的 MBR `root=PARTUUID=54292f90-01`（不加载 initramfs）；整盘 DD 克隆会复制 PARTUUID，同机连接多个克隆时可能有歧义。
- 旧内核为 32 位，而 EFI GRUB 为 x86-64；QEMU 已证明本案例可以启动到登录提示，但 EFI runtime 有 32/64 位限制，且虚拟机不能验证目标硬件驱动和应用。
- 本次只追加 MBR 上的 EFI 分区，没有改成 GPT。固件必须支持从该可移动 MBR 盘的 EFI 分区启动。
- 发生异常时保留原分区备份，先核对目标设备身份和完整错误信息；不要直接把 MBR 备份写回正在使用的磁盘。
