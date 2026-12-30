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

- 源文件为 `GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33.img`（原名 `GLU5332266-5-CF5332268-5R6 .img`，内容相同），SHA-256 为 `b80a887a5097bd011ce3333790ee3a1ba0f6fa3a6b3095f10b624443634630f8`。原镜像两个 ext3 分区均有待恢复的日志，离线 `e2fsck -fn` 未报告其他错误，但未执行日志恢复，不能据此认定完全健康；原镜像未修改。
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
| `GLU5332266-5-CF5332268-5R6-for_8772156-33.img` | `GLU_DCU_OS/EFI/grub-glu-5332268-5r6.cfg` |

先将匹配镜像的根文件系统和 `/usr/g` 分区以只读方式挂载到 `SOURCE_ROOT` 及其 `/usr/g` 子目录，并确认两个 UUID 与 GRUB 菜单中的 `root=UUID=...`、`source_g=UUID=...` 一致。两份模板里第二项菜单的源 UUID 仅适用于表中列出的镜像；其他镜像必须先核对 UUID，不能照搬。

例如，若从仓库中的镜像准备构建源，镜像的 p1 是根文件系统、p2 是 `/usr/g`。先以只读 loop 设备打开，并在未挂载状态下做只读文件系统检查：

```sh
REPO_ROOT=$(git rev-parse --show-toplevel)
IMAGE="$REPO_ROOT/GLU_DCU_OS/GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33.img"
SOURCE_ROOT='/mnt/glu-source'
sudo -A mkdir -p "$SOURCE_ROOT"
LOOP=$(sudo -A losetup --find --show --read-only --partscan "$IMAGE")
printf 'Read-only loop device: %s\n' "$LOOP"
sudo -A e2fsck -fn "${LOOP}p1"
sudo -A e2fsck -fn "${LOOP}p2"
sudo -A mount -o ro,noload "${LOOP}p1" "$SOURCE_ROOT"
sudo -A mount -o ro,noload "${LOOP}p2" "$SOURCE_ROOT/usr/g"
```

只有两个 `e2fsck -fn` 都报告干净、返回成功，且 `dumpe2fs -h` 的文件系统特性中**没有** `needs_recovery` 时才继续。`e2fsck -fn` 跳过日志恢复时即使返回 0，也不表示日志干净。若检查发现错误或待恢复日志，不要对原镜像自动修复；先复制镜像，在副本上卸载后人工评估并修复，再重新只读挂载。使用现有 USB 时也要确保源盘已正常关机，并对未挂载的 root 与 `/usr/g` 分区做同样的离线检查。安装 initramfs 会再次检查：仅待回放的日志会自动回放，其他错误仍拒绝安装。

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

构建器会检查所需的 `sfdisk`、`partprobe`、`mkfs.ext3`、`mkfs.vfat`、`e2fsck`、`dumpe2fs`、`tar` 等工具是否存在于该 WR6 根文件系统；缺少工具或源 UUID/菜单不匹配时应停止，不要把安装 initramfs 部署到 USB。**原始 GLU 镜像带有待恢复日志**；手工部署时仍建议先在离线副本上评估并修复。安装启动只自动回放日志，回放后仍不干净则在写目标盘前拒绝。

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

### 目标盘布局与安装行为（v1–v6 历史）

v1–v6 脚本针对新的 64GB 级本地磁盘，使用 MBR + FAT32 EFI，不执行整盘 `dd`。EFI 分区为 512 MiB；根分区容量从当前源根分区读取并按原容量创建（若目标逻辑扇区较大，则向上取整到整扇区）；`/usr/g` 使用剩余空间。分区起点按 1 MiB 对齐，并根据目标盘逻辑扇区大小调整扇区数。当前 v7 的四分区布局见后面的 A/B OS 更新章节，以下三分区表仅记录旧版：

| 分区 | 布局 | 用途 |
| --- | --- | --- |
| 1 | 512 MiB，MBR 类型 `0xEF`，FAT32 | UEFI 启动文件 |
| 2 | 与源根分区相同或略大于源容量，MBR 类型 `0x83`，ext3 | WR6 根文件系统 |
| 3 | 磁盘剩余空间，MBR 类型 `0x83`，ext3 | `/usr/g`，格式化时直接使用剩余容量 |

启动第二项后，用户可先选预览目标布局；确认安装时需输入整盘路径（例如 `/dev/sda`，NVMe 设备例如 `/dev/nvme0n1`），检查显示的型号、序列号和容量，然后再次输入完整的 `ERASE <目标整盘路径>`。脚本要求目标至少约 51 GB、必须是未挂载的整盘，并拒绝包含当前 USB 根分区或 `/usr/g` 的设备。**所有目标盘分区都会被重建；目标盘原有内容不可恢复。**

安装时从只读源文件系统分别归档复制 `/` 与 `/usr/g`，保留数字 UID/GID、权限、符号链接和硬链接；不复制运行时 `/dev`、`/proc`、`/sys`、`/run` 等内容。安装模式下，若源分区带 `needs_recovery`（U 盘启动后未正常关机就断电），initramfs 先对该 U 盘分区执行 `e2fsck -p` 回放日志（会写 U 盘）；需要人工处理的错误仍会中止。随后在挂载源盘前对两个分区执行只读 `e2fsck -fn`，检查失败则中止安装。脚本生成新的 ext3 文件系统 UUID，更新目标 `/etc/fstab` 的 `/`、`/usr/g` 项，复制 GRUB EFI 程序和正常 initramfs，并生成只启动目标根 UUID 的 GRUB 菜单。目标机需关闭 Secure Boot；完成后关机、拔掉 USB，再单独验证本地盘启动。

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
  'GLU_DCU_OS/GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33.img' \
  '/path/to/new-install.img' fbdev
```

可选第 4 个参数 `debug-ui`（默认不启用，图形工具中另有询问）：在副本的 `/usr/g/device/appl/` 创建空文件 `GLC_DEBUG`，安装时随 `/usr/g` 复制到本地盘。这是应用自带的独立调试模式：跳过 `glc.cfg` 与 `/versionfile` 的 OS 版本匹配检查（否则无 800x600 eDP 的机器会显示 OS Version Mismatch），读取 `glcdemo.cfg`，日志写到 `appl/log`，不等待 OC/固件下载。**仅用于测试，不代表版本或硬件兼容**；删除该文件即恢复正常检查。

按 `fbdev debug-ui` 构建的 `GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33_install_debugui.img`（SHA-256 `50cbe27a91fa230d4e4e413fa4140245438db6fd9c02d222984193309b9738bb`）已在断网 QEMU/OVMF 中完整安装到 64 GiB 虚拟盘，移除虚拟 USB 后从虚拟盘启动显示正常应用界面。尚未在实体机验证。

实体机反馈：U 盘 `/usr/g` 待回放日志时安装被拒绝。加入自动回放后构建 `GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33_install_debugui_v2.img`（SHA-256 `3ac44314fc0ae09f42a4d78cb32ba520e30b65e289282c672af133efb3df5682`）。QEMU 中先正常启动虚拟 U 盘并直接断电复现脏日志，随后安装菜单回放日志、安装完成，虚拟盘启动显示应用界面。

**v3 更新（无网卡免等待、按 CJ 启动）**

实体机安装成功并能启动，但显示版本不匹配。失败日志 `GLULOG/run-0ImvaF` 显示：ADLINK SP-AL / N4200 的显卡 `8086:5a84` 不被 3.10 内核 i915 支持，没有 eDP `modes` 节点，`deviceinit.sh` 因此把机器判为 REVOLUTION；I225 网卡 `8086:0d9f` 无驱动。

| 文件 | v3 改动 |
| --- | --- |
| `glu-no-host.patch`（新增），`device/scripts/deviceinit.sh` | eDP 模式为 `800x600`、`1920x1080`（实机屏幕）或读不到时都按 CJ 启动 |
| `glu-no-host.patch`，`device/scripts/applinit.sh` | 没有任何物理网卡时，跳过 ping `oc`（原为无限等待）、NFS 等待（约 30 秒）和固件下载（无主机时停在 `Flash download error`）；有网卡时流程不变 |
| `EFI/build-install-image.sh` | 总是把补丁应用到镜像副本的 `/usr/g`（原文件备份为 `*.pre-glu`），并校验四处改动均已写入，缺一则中止 |
| `EFI/installer-version` | 版本号改为 `3` |
| `burn_usb/pack.sh`、`test.sh` | 打包和检查包含补丁及版本文件 |

v3 不需要 `GLC_DEBUG`，构建时不加 `debug-ui`。镜像 `GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33_install_v3.img`，SHA-256 `5ce46709cb4b73c0e4191eac85b194e9e802838c07b192be292345bd49b55ac4`。此前同名镜像（SHA `20a0c342…`）因补丁格式错误只应用了一部分，在 QEMU 中停在 `Flash download error`，已删除，不要使用。

验证状态：打包检查和镜像构建（含补丁校验）通过。QEMU/OVMF 中先复现 `/usr/g` 脏日志，再完整安装到 64 GiB 虚拟盘，无网卡、不带 `GLC_DEBUG` 启动，首次截图（60 秒）即显示应用界面，持续到 220 秒不变。实体机尚未验证。仍未解决：显卡和网卡驱动缺失（固件实际输出 800x600）；无键盘自动安装和触摸菜单未实现。安装器给硬盘分区使用的标签是 `usr-g`，而 `deviceinit.sh` 按 `LABEL=/usr/g` 执行 `fsck`，该步骤在安装后的硬盘上找不到分区。

**v4 触摸安装**

- USB 启动菜单统一等待 5 秒后进入安装界面；插有键盘时也如此，仍可在菜单中选择其他启动项。进入安装界面不会自动擦写磁盘。
- 触摸界面用较大的按钮列出符合容量要求的非可移动整盘，排除安装来源盘；触摸按钮选择目标盘，磁盘较多时可滑动列表。选中项高亮，界面显示当前盘的设备名、容量、型号和序列号。长按 `Long Press to Install` 3 秒才确认擦除并安装；提前松手或移出按钮会取消此次长按。长按 `Longtime Press to Exit` 退出。插入键盘时按任意键可切换到原有文字安装菜单。
- 确认后安装器仍检查目标盘是否为来源盘、挂载或被占用，并核对确认时的路径、设备号、容量、型号和可读取的序列号；检查失败则停止。若序列号不可读取，同型号同容量盘的更换可能无法识别，确认和安装期间不要插拔磁盘。安装完成后可长按屏幕上的按钮关机。
- 触摸助手及其重建脚本位于 `touch/`，32 位静态二进制和内核的 `hid-multitouch` 模块加入安装 initramfs。v4 构建时 `EFI/installer-version` 为 `4`；镜像中的正常系统不依赖该触摸助手。

修改触摸助手源码后，先运行 `sh GLU_DCU_OS/touch/build.sh` 重新生成 `touch/glu-touch`，再运行 `bash burn_usb/pack.sh burn_usb/img-writer.bin` 和 `bash burn_usb/test.sh`。构建脚本使用 x86 GCC 和 Linux 内核头文件，不依赖 32 位 libc。

v4 镜像：`GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33_install_v4.img`，SHA-256 `477c91fcc5b5c015cc050de347359485032b7e240c90fa54222d303223b6d472`。早期同名未完成版本及测试候选已移至会话临时目录，避免误用；烧录前请核对哈希。

QEMU/OVMF 测试通过：无触摸屏回退键盘、触摸退出、触摸设备在长按时断开、11 块虚拟盘的滑动选择、单盘大按钮和两盘大按钮选择、按钮间隙及短按/滑动不触发安装。长按安装选中的第二块 64 GiB 虚拟盘后，第一块虚拟盘保持未写入；触摸关机后重新启动，90 秒截图显示应用界面。打包测试及日志回放测试也通过。

**v5 固定磁盘区域**

- 磁盘列表固定保留三条区域，没有对应磁盘的区域显示 `No disk`，不可选择；磁盘超过三块时可滑动。安装来源盘仍被排除，安装按钮及安全检查与 v4 相同。屏幕空间不足以安全显示时回退键盘菜单。
- v5 构建时 `EFI/installer-version` 为 `5`。镜像 `GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33_install_v5.img`，SHA-256 `0061b1ba284f1df2efaf4d26e7c0147b44d87f153133b8f283948e8812c49312`。
- QEMU/OVMF 已验证无盘、单盘、两盘时的三条区域和空位不可选择，以及 11 盘滑动、按钮间隙、短按、滑动和触摸断连的安全行为；长按安装选中的第二块虚拟盘后，第一块保持未写入，重启 90 秒截图显示应用界面。打包测试通过。

**v6 按钮和安装完成后重启**

- 安装和退出按钮高度缩小一半，退出按钮改为绿色；兼容的 framebuffer 上四角为半径 5 像素的圆角，触摸范围与圆角一致。无法使用 framebuffer 时记录原因并显示方角按钮；写入 framebuffer 出错时回退键盘菜单。
- 长按进度更新和选盘切换不再反复清空整个屏幕，以减少闪烁；真实屏幕上的效果仍需验证。
- 安装成功后先同步并卸载来源文件系统，再显示 `Remove the USB Disk then push the button to restart`。拔出安装 U 盘后点击 `Tap to Restart`；U 盘仍连接时不会重启。触摸不可用时可用键盘确认。
- v6 构建时 `EFI/installer-version` 为 `6`。镜像 `GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33_install_v6.img`，SHA-256 `fed221badf9ffb969524bf0464ea6a6bf089dca0fdfcebcd0f726a5c31bac7db`。
- QEMU/OVMF 验证了按钮颜色、尺寸、四角像素、圆角外触摸不安装、连续画面采样、空位及多盘选择、长按取消和断连；完整安装后验证源文件系统卸载、未拔盘时阻止重启、拔盘后点击重启，另从已安装的虚拟盘启动并显示应用界面。打包测试通过。

用户实机视频显示触摸选盘及长按安装，照片显示安装完成；**v6 的圆角、闪烁改善及拔盘重启尚未在实机验证。** QEMU 使用虚拟 tablet，不能证明实体触摸坐标和固件启动顺序；GRUB 本身不支持此触摸界面。先核对屏幕上选中的硬盘及数据备份，长按安装会清空整盘。

### v8：本地共享数据分区固定 10 GB

按当前测试方案，v8 将**安装后的本地硬盘** p4 `/usr/g` 固定为 10 GB（十进制，10,000,000,000 字节；512 字节逻辑扇区时为 19,531,250 扇区）。EFI、OS-A、OS-B 容量不变；剩余硬盘空间保留未分配，不扩展到 `/usr/g`。更大的逻辑扇区会向上取整到整扇区，旧 WR6 分区工具仍仅支持 512 字节逻辑扇区。

安装 U 盘的来源 `/usr/g` 仍约 781 MB，USB 镜像大小不变。v8 继承 v7 的动态复制点号、双 OS 更新和手动 Backup；不在线调整已安装 v7 的分区。使用 v8 重新安装会清空目标整盘。

图形构建入口和单文件烧录工具同步到 v8：确认框说明 10 GB 和未分配空间，构建成功后自动选中新镜像并切到整盘模式。关闭旧工具窗口，重新运行更新后的工具，选择原始源镜像后构建；不要选择旧的安装镜像作为构建来源。

**本次提交状态（2026-12-30）**：v8 分区逻辑、UI、打包素材及容量断言已修改，`burn_usb/test.sh` 通过（含普通/调试构建参数、自动选择输出、取消、缺少输出和授权失败）。v8 镜像构建被中断，尚未生成最终 v8 IMG，尚未运行固定 10 GB 布局的完整 QEMU 安装或实机验证；下文 v7 成功记录不能替代 v8 验证。此提交是可继续开发的阶段性版本，不是已认证的 v8 安装镜像。

### 另一台电脑接续开发

#### 必须携带的素材

代码、设计说明、触摸助手、GRUB EFI、BusyBox 及源码资料、构建补丁和可复用测试脚本随 GLU 分支保存。以下大文件被 [`.gitignore`](.gitignore) 排除，**仅克隆仓库不会得到它们**；需另行从受信任的原始介质复制，不要将系统包或测试日志自动上传到公共下载服务。

| 外部素材 | 放置位置与校验 |
| --- | --- |
| 原始 GLU 镜像（不是安装镜像） | `GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33.img`；SHA-256 `b80a887a5097bd011ce3333790ee3a1ba0f6fa3a6b3095f10b624443634630f8` |
| 编译器生成的完整 WR6 根文件系统包 | `GLU/intel-x86-32-glibc-std-sato-standard-dist.tar.bz2`；本轮测试包 SHA-256 `d0510a383d13d46e14c4d0b3b8d19a10ebbb84eee3250cd8b951b83c59cde38b`，404,825,239 字节 |
| 已生成的安装 IMG（可选） | 不随 Git 保存；若复制 v7 成功版本，核对下节 SHA-256。v8 应重新构建、验证并记录自己的 SHA-256，不能沿用 v7 哈希 |

编译包校验值仅追溯本轮测试产物，不证明发布方身份；后续新版本需使用可信构建流程给出的新校验值。原始 IMG 的限制则是构建器的强制安全检查，不能通过随意改哈希来支持另一份镜像。BusyBox 及 Wind River 组件的分发许可要求见本 README 的诊断工具说明。

#### 模块和设计职责

| 文件 | 职责 |
| --- | --- |
| [EFI/installer-version](EFI/installer-version) | 当前安装器版本 `8`；决定 UI 默认输出名 |
| [EFI/build-install-image.sh](EFI/build-install-image.sh) | 校验固定源 IMG，在私有副本回放日志、打补丁、构建 initramfs、生成 USB EFI/日志分区并回读检查 |
| [EFI/build-install-initramfs.sh](EFI/build-install-initramfs.sh) | 把安装器、更新脚本、菜单生成器、正常 initramfs、GRUB 和更新用 BusyBox 放入安装 payload |
| [initramfs/install-init](initramfs/install-init) | 来源检查、日志、触摸/键盘选择、调用安装器、安装后安全拔盘与重启；不是正常 OS 的触摸驱动 |
| [touch/glu-touch.c](touch/glu-touch.c) | 32 位静态触摸助手，处理磁盘槽、长按、圆角及重绘；修改后需重建 `touch/glu-touch` |
| [EFI/install-to-local-disk.sh](EFI/install-to-local-disk.sh) | 目标盘身份及占用检查、四分区、初始 A/B 复制、独立 UUID/fstab、部署共享更新工具和 EFI 引导 |
| [EFI/ab-menu.sh](EFI/ab-menu.sh) | 唯一 A/B 菜单生成器，生成 UUID 元数据及 Main/Backup 启动项 |
| [EFI/update_os.sh](EFI/update_os.sh) | 在已安装系统中更新非当前 OS；验证成功后才提交新的共享启动菜单 |
| [burn_usb/gui.tcl](../burn_usb/gui.tcl)、[pack.sh](../burn_usb/pack.sh) | UI 构建入口及单文件打包；不是另一套安装实现，使用同一组当前脚本 |
| [tests/qemu-touch-install.py](tests/qemu-touch-install.py) | 虚拟触摸完整安装、安全行为及可选 p4 实际容量断言 |
| [tests/prepare-ab-test.sh](tests/prepare-ab-test.sh)、[qemu-ab-update.py](tests/qemu-ab-update.py) | 新建虚拟磁盘副本，实际包更新、失败路径及 EFI Main/Backup 应用启动验证 |
| [tests/ab-test-init](tests/ab-test-init) | 仅为虚拟机更新测试提供根 shell；禁止部署到实体系统 |

正常 OS 是 WR6/Linux 3.10.62 的 32 位用户空间；EFI GRUB 是 x86-64。构建主机必须能执行源镜像里的 32 位程序；只看主机 `uname` 不足以确认这一点。安装器使用来源系统的旧版 GNU tar、util-linux 和 ext3 工具，不能假定现代命令参数在 WR6 可用。

#### A/B 引导与提交点

```text
UEFI -> p1 /EFI/BOOT/BOOTX64.EFI
     -> p1 /EFI/BOOT/grub.cfg（固定 dispatcher）
     -> 按 DATA UUID 搜索 p4
     -> p4 /update/boot/grub.cfg（Main / Backup）
     -> 按槽 UUID 启动对应 root /boot/bzImage + 正常 initramfs
```

每个槽的根文件系统内存放自己的 `/boot`，EFI 分区不是共享内核目录。共享菜单保存 `# GLU_AB_V1`、`# SLOT_A`、`# SLOT_B`、`# DATA`、`# DEFAULT A|B` 元数据；Main 始终为第一项，GRUB `default=0`，另一槽为 Backup。固定 EFI 文件内还保留初始 A/B 菜单，供共享菜单缺失时使用；**这不等于自动检测应用启动失败或自动回退**。

更新先检查当前槽必须是 Main，A/B/data 必须同盘且分别是 p2/p3/p4，数据区必须读写挂载，非当前槽不能挂载、作为 swap 或被存储层占用。取得 `.update-lock` 后在数据区建立 0700 私有工作目录并复制包，验证 SHA-256、压缩完整性、成员路径和当前内核，再格式化备用槽且保持其 UUID。解包排除 `/usr/g`、虚拟目录和 `/tmp`，恢复 fstab、Xorg、临时目录链接和匹配 initramfs；检查启动程序、卸载和 ext3 后，保存旧菜单与记录，最后在共享 ext3 内 rename 新菜单并同步。

**菜单 rename 是启动偏好的提交点。**不用 FAT 上的反复 selector 重写，也不依赖 `grubenv` 启动计数。失败时 Main 不切换，但已格式化的备用槽可能不完整，不能把它当作仍可用的旧备份。工作目录卸载失败会保留目录和锁并报错；先确认没有更新进程、挂载和 I/O，再由维护人员处理，不能直接删除锁重跑。只有更新工具自身的私有副本自动清理，上传包仍保留。

首版不实现自动回退、Backup 自动提升为 Main、跨内核更新或共享应用更新；从 Backup 启动时拒绝再次更新。应用功能和共享数据兼容性由重启后的测试确认，文件系统检查不代表应用认证。SSH 更新还依赖目标网卡驱动、SSH 服务和权限；当前 I225 缺驱动的问题没有被本次安装器修改解决。

#### 新电脑的复现顺序

在 Linux x86-64 主机上取得 GLU 分支：

```sh
git clone --branch GLU --single-branch git@github.com:jihengzhang/myscript.git
cd myscript
```

若已有干净的 GLU 工作树，可用 `git pull --ff-only` 更新。准备前述外部素材并核对校验值。主机需 Bash、Tk 8.6/wish、桌面 polkit/pkexec、util-linux、e2fsprogs、dosfstools、cpio、gzip、patch；QEMU 测试另需 KVM 权限、QEMU、OVMF、Python 3、pexpect 和 Pillow。无图形会话时 UI 测试可能跳过，必须核对输出中的 `PASS`/`SKIP`，不要把跳过当作通过。

以下命令从仓库根目录执行；输出和测试目录必须尚不存在，使用本地支持硬链接/属主的文件系统，并预留数十 GiB 测试空间：

```sh
# 仅在修改触摸 C 源码时需要重新编译；普通构建使用仓库内的助手。
sh GLU_DCU_OS/touch/build.sh
bash burn_usb/pack.sh burn_usb/img-writer.bin
bash burn_usb/test.sh

# 当前待完成步骤：构建并验证 v8，而非再次使用 v7 镜像。
sudo -A bash GLU_DCU_OS/EFI/build-install-image.sh \
  'GLU_DCU_OS/GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33.img' \
  'GLU_DCU_OS/GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33_install_v8.img' fbdev
python3 GLU_DCU_OS/tests/qemu-touch-install.py \
  --image 'GLU_DCU_OS/GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33_install_v8.img' \
  --work-dir /tmp/glu-touch-v8 --expected-data-gb 10
sudo -A bash GLU_DCU_OS/tests/prepare-ab-test.sh \
  /tmp/glu-touch-v8/other.qcow2 \
  GLU_DCU_OS/GLU/intel-x86-32-glibc-std-sato-standard-dist.tar.bz2 \
  /tmp/glu-ab-v8
sudo -A python3 -u GLU_DCU_OS/tests/qemu-ab-update.py --work-dir /tmp/glu-ab-v8
```

界面路径：关闭旧窗口，运行 `bash burn_usb/img-writer.bin`，选择原始 IMG，点击“构建 GLU 安装镜像…”，一般选择 fbdev、GLC_DEBUG 否；输出默认 `_install_v8.img`。完成后自动选择新镜像，另行整盘烧录安装 U 盘。没有插入 U 盘也能构建 IMG；构建本身不操作实体目标盘。

接续验证重点：v8 p4 必须恰为 10,000,000,000 字节且盘尾未分配、A/B UUID/fstab 正确、两槽可启动、来源盘不被误写、共享数据不被更新覆盖；随后在可擦除实体目标盘上验证触摸、拔盘重启、SSH 上传、A→B/B→A、手动 Backup 和应用功能。v7 的日志/截图仅保存在开发机，不随仓库；在新电脑按脚本重新生成证据。完成 v8 后补充 IMG 哈希与实际测试结果，再考虑下一轮发布。

### v7：复制活动和 A/B OS 更新（历史布局）

最终镜像：[GLU5332266-5-CF5332268-5R6-for_8772156-33_install_v7.img](GLU/GLU5332266-5-CF5332268-5R6-for_8772156-33_install_v7.img)，SHA-256：

```text
afa99c608c555433d6b6927dc0bcc49ce8b277eb2baba7d00b376401f29e7f1a
```

安装的每个复制阶段显示动态 `.....`；每个点表示 GNU tar 又处理了 10 MiB 的归档数据，**不是百分比或剩余时间**。无点时也可能在处理文件元数据或等待 I/O，不据此判定死机。

**安装 U 盘与本地目标盘的布局不同。** IMG 烧录工具预览的 v7 镜像仍只有一份源 OS：p1 `/`、p2 `/usr/g`、p3 `GLUBOOT`、p4 `GLULOG`。这是安装介质，不是已安装的双 OS 硬盘镜像；看到一个 OS 分区是正常的。安装器从这一份源 OS 分别复制到目标硬盘的 OS-A 和 OS-B，不需要在 U 盘重复保存两份 OS。

v7 执行安装后采用以下本地盘布局（不是安装 U 盘的布局）：

| 分区 | 内容 |
| --- | --- |
| p1 | EFI，512 MiB，固定引导入口 |
| p2 | OS-A，与源 OS 分区容量相同 |
| p3 | OS-B，与 OS-A 容量相同 |
| p4 | 共享 `/usr/g`，使用剩余空间 |

首次安装将相同系统复制到 A/B，两者使用不同 UUID 和对应 fstab，均包含自己的内核及正常启动 initramfs。OS-A 为 Main，OS-B 为 Backup。**必须用新安装重新建立此布局，会清空目标整盘；不支持在线迁移旧的单 OS 分区。**

#### 编译包中需要更新什么

[how_to_create_glu.txt](GLU/how_to_create_glu.txt) 演示的是解包完整根文件系统、调整旧 `boot/grub/menu.lst` 的内核参数，再重新打包，不是仅复制 `bzImage`。实际包中 `boot/bzImage` 是指向带版本内核文件的符号链接。

| 内容 | 更新策略 |
| --- | --- |
| `/boot/bzImage*`、`/lib/modules` | 从包中更新；首版要求内核文件与当前系统字节一致，避免与现有 initramfs 不匹配 |
| `/bin`、`/sbin`、`/lib`、`/usr` 等 OS 程序和库 | 重建非当前 OS 的完整根文件系统，不在当前 OS 上覆盖文件 |
| `/etc/fstab` | 保留当前挂载配置，替换新 OS UUID，继续引用共享数据 UUID |
| `/etc/X11/xorg.conf` | 保留当前机器的显示配置 |
| `/tmp` | 保留当前 `/tmp -> /var/tmp -> /var/volatile/tmp` 可写临时目录布局，避免只读根系统上 Xorg 创建锁文件失败 |
| `/boot/wrl-initramfs-3.10.62.cpio.gz` | 使用当前已验证的 initramfs；不同内核需要另行提供匹配版本 |
| 包内 `/usr/g` | 排除，不覆盖应用、机器配置、数据或更新目录 |
| 包内旧 GRUB `menu.lst` | 不是 UEFI 启动入口；由 A/B 菜单生成器配置实际启动项 |

其他 OS 文件默认使用编译包内容，不能保证所有自定义配置或新旧应用兼容。首轮测试必须检查网络、显示、触摸和应用；“更新成功”只表示复制、启动程序检查和文件系统检查通过，不代表应用验证通过。

#### 在目标机器上更新

安装器会部署 [update_os.sh](EFI/update_os.sh)、[ab-menu.sh](EFI/ab-menu.sh) 和旧 WR6 缺少命令时使用的静态 BusyBox 工具到 `/usr/g/update/`。以下命令在**新安装的测试机器**上执行，不在开发电脑上执行：

```sh
cd /usr/g/update
# 将受信任的编译包和其校验文件放在这里；校验值最好来自构建产物发布方。
./tools/sha256sum intel-x86-32-glibc-std-sato-standard-dist.tar.bz2 \
  > intel-x86-32-glibc-std-sato-standard-dist.tar.bz2.sha256
./update_os.sh ./intel-x86-32-glibc-std-sato-standard-dist.tar.bz2
```

需要 root 权限。SHA-256 检查防止意外损坏，不验证发布方身份；不要用不受信任的 tar 包，也不要对损坏包重新生成校验值来绕过检查。共享数据区需有空间保存一个完整包的私有副本；新 OS 需能装入原 OS 分区，空间不足会失败，Main 不切换。

#### SSH 上传和空间预留

当前 v8 的共享 `/usr/g` 固定为 10 GB，足够保存此编译包、更新私有副本和现有应用；应用数据增长仍需检查实际空间。v7 曾使用目标盘剩余空间（64 GB 目标盘上约 57 GB），v8 不再如此。格式化开销和 ext3 保留空间会减少实际可用容量。烧录工具中安装 U 盘的约 781 MB `/usr/g` 是来源分区，不是安装后本地硬盘的数据分区。

当前编译包为 404,825,239 字节（约 386 MiB）。更新期间同时保留上传包及私有副本，两份约 772 MiB，另有少量内核、initramfs 和检查记录；OS 解包内容写入备用 OS 分区，不占共享数据区。建议上传前 `/usr/g` 至少有 **2 GiB 可用空间**，并按需要保留的历史包及应用数据额外预留；上传完成后用 `df -h /usr/g` 再检查。更新完成会清理私有副本，但不会删除上传包。

确认网卡驱动、SSH 服务和权限可用后，可先把可信编译包及构建方提供的同名 `.sha256` 文件通过 `scp` 上传到目标机器的 `/usr/g/update/`，再通过 SSH 执行前述更新命令。当前 I225 驱动缺失仍需解决，不能假定目标机器已经能远程连接。不要把新的更新包写到安装 U 盘的来源 `/usr/g`。

更新步骤：

1. 核对正在运行的 OS、四分区布局、共享数据挂载、非当前 OS 未挂载/未占用，并取得更新锁。
2. 将包复制到私有工作目录，检查 SHA-256、压缩包完整性、相对路径、内核与模块目录。
3. 仅格式化非当前 OS，保持其 UUID；解包时显示点号，排除共享数据及虚拟文件系统目录。
4. 保留挂载、显示配置及 `/tmp` 运行时布局，放入匹配 initramfs，检查新系统可执行启动程序；卸载并执行 ext3 检查。
5. 保存旧菜单和更新记录到 `history/`；在共享 ext3 上通过同文件系统 rename 提交新菜单。EFI 固定入口不重写；新 OS 成为 Main，旧 OS 成为 Backup。
6. 不自动重启。手动重启验证新系统；失败时从 GRUB 选择 Backup。

首次为 A→B，下次从新的 Main B 启动后更新为 B→A。从 Backup 启动时拒绝再次更新，避免破坏当前默认启动分区；需先由维护人员将已验证的备用槽设为 Main。没有启动失败自动回退机制。突然断电可能损坏正在写入的备用槽；同步和 ext3 原子 rename 降低风险，但不保证磁盘/控制器故障或断电下的数据可靠性。旧 OS 和共享应用数据没有被更新脚本覆盖，后续应用自身的数据写入仍可能影响回退兼容性。

测试脚本保留在项目中：先用触摸测试安装虚拟盘，再用 [prepare-ab-test.sh](tests/prepare-ab-test.sh) 对它建立新副本并加入测试专用 initramfs，[qemu-ab-update.py](tests/qemu-ab-update.py) 验证实际包和失败路径。测试 initramfs **仅用于虚拟机测试，不可部署到实体机器**。

```sh
sudo -A bash GLU_DCU_OS/tests/prepare-ab-test.sh \
  /path/to/touch-test/other.qcow2 \
  GLU_DCU_OS/GLU/intel-x86-32-glibc-std-sato-standard-dist.tar.bz2 \
  /path/to/new-ab-test-directory
sudo -A python3 -u GLU_DCU_OS/tests/qemu-ab-update.py \
  --work-dir /path/to/new-ab-test-directory
```

准备脚本只接受普通文件，并复制成新虚拟磁盘；测试当前工作区的更新脚本，不修改输入虚拟盘。额外需要 `cpio`、`losetup`、`sfdisk` 等工具及管理员权限。保留日志和截图，测试虚拟磁盘检查完后可清理。

#### v7 验证结果

- 最终镜像通过 QEMU/OVMF 完整触摸安装、空位和多盘选择、长按取消、触摸断连及键盘回退测试；安装选中的第二块虚拟盘，第一块保持未写入，拔出虚拟 USB 后点击重启，90 秒截图显示应用界面。
- 从最终镜像安装出的共享分区回读检查：更新脚本和菜单生成器与工作区一致，静态 BusyBox 及 `sha256sum` applet 可执行。修正了重命名 BusyBox 后直接调用导致 `applet not found` 的问题；安装失败时使用 `mountpoint` 判断挂载点，避免 `/tmp` 符号链接造成卸载遗漏。
- 使用实际 `intel-x86-32-glibc-std-sato-standard-dist.tar.bz2` 完成 A→B 和 B→A；核对当前 OS 的内核、tar、fstab、Xorg 配置、共享应用脚本和数据哨兵均未改变。更新后 `/tmp` 仍指向 `/var/tmp`，修正了编译包普通 `/tmp` 目录造成只读根系统上 Xorg 无法创建锁文件的问题。
- 错误 SHA-256 包被拒绝；缺少启动程序的包在解包后检查失败。两种失败均不改变 Main 菜单或当前 OS、共享数据。
- 更新后的 OS-A Main 自动启动、OS-B Backup 手动选择启动均通过正常 EFI/initramfs 启动；90 秒截图经程序检查并人工确认显示应用界面。这不是完整应用功能或实体硬件认证。
- **实体机 A/B 安装、触摸、更新、Backup 启动及断电行为仍待验证；未增加 I225 网卡驱动，也没有自动启动失败回退。**

**输出命名**：`<源文件名>_install[_debugui]_v<版本>.img`，版本取自 `EFI/installer-version`；安装器、启动菜单或构建内容有改动时递增该版本号。图形工具按此生成默认文件名，命令行构建也应沿用。早期的 `_install.img`、`_install_log.img`、`_install_log_diag.img` 和无版本号的 `_install_debugui.img` 为旧版。

`fbdev` 在副本中备份原 Xorg 配置并应用单屏补丁；`original` 保留原显示配置。也可在 [USB IMG 工具](../burn_usb/readme.md)中选择源镜像并点击“构建 GLU 安装镜像…”。构建需管理员授权、loop 设备、能运行 32 位 x86 用户程序的 Linux 主机、约 4 GiB 输出空间及 `util-linux`、`e2fsprogs`、`dosfstools`、`cpio`、`gzip`、`patch` 等宿主工具。输出目录所在文件系统需支持硬链接和文件属主，建议使用本地 ext4；输出为当前用户所有（直接以 root 运行则归 root）。

**范围限制**：脚本只接受 SHA-256 为 `b80a887a5097bd011ce3333790ee3a1ba0f6fa3a6b3095f10b624443634630f8` 的上述原始 GLU R6 镜像，不支持其他 IMG；此限制同时保证固定分区位置、UUID、内核和安装工具匹配。脚本会以管理员权限在已验证镜像中运行构建所需程序，因此不可随意更改该限制。脚本只修改同目录私有工作副本：恢复 ext3 日志、可选修改 Xorg、构建两个 initramfs、追加 EFI 分区，卸载后检查并回读 EFI 文件。检查完成才生成新文件，不覆盖已有文件；若卸载或 loop 清理失败，保留工作目录并报错，须由管理员检查处理。

构建成功仅表示文件系统及 EFI 文件检查通过，不等同实体机安装或应用通过；源盘 UUID 被保留，避免同时连接 UUID 相同的克隆。单屏 fbdev 不自动匹配分辨率。Secure Boot 须关闭；I225 网卡驱动、触摸及应用仍需单独验证。

#### 可复用的 QEMU 测试

`tests/qemu-journal-install.py` 模拟虚拟 USB 非正常断电，验证日志回放和键盘安装，并保存安装后启动截图。`tests/qemu-touch-install.py` 使用虚拟 USB tablet，测试按钮圆角与高度、连续画面、三条磁盘区域和空位、触摸取消、键盘回退、误触与断连保护、多盘选择及安装后拔盘重启；v7 安装时创建 A/B 分区。截图仍须人工检查；虚拟 tablet 不能证明实际 eGalax 触摸屏兼容或坐标正确。

测试需要 Linux x86-64、可用的 `/dev/kvm`、`qemu-system-x86_64`、`qemu-img`、OVMF、Python 3 的 `pexpect` 和 Pillow；日志测试还需要 `dumpe2fs`。镜像须使用本项目的 GLU 安装镜像布局。指定尚不存在的工作目录；脚本只对新建目录里的镜像副本和虚拟磁盘写入，不修改输入镜像，也不使用实体目标磁盘。测试会保留日志、截图和数 GiB 至十余 GiB 的临时虚拟磁盘，检查结果后自行清理该工作目录。

```sh
python3 GLU_DCU_OS/tests/qemu-journal-install.py \
  --image '/path/to/installer.img' --work-dir /tmp/glu-journal-test
python3 GLU_DCU_OS/tests/qemu-touch-install.py \
  --image '/path/to/installer-v8.img' --work-dir /tmp/glu-touch-test \
  --expected-data-gb 10
```

默认使用 `/usr/share/OVMF`；其他位置可用 `--ovmf` 指定。当前触摸测试针对 v6/v7/v8 的界面布局。v8 加上 `--expected-data-gb 10`，从安装后的虚拟盘 MBR 核对 p4 实际字节数及盘尾未分配空间；旧版测试不加此参数。

旧版自动构建脚本的 `fbdev` 和 `original` 两种选择均已使用上述原始镜像完成构建、检查和显示配置核对；新生成的 `fbdev` 镜像在断网 QEMU/OVMF 中启动到应用画面，仍提示 OS 版本不匹配。

#### 安装日志分区

新版自动构建的安装镜像在原两个 ext3 和第 3 个 EFI 分区之后，增加第 4 个分区：128 MiB FAT32，卷标 `GLULOG`。它是安装 U 盘上的独立读写分区，不会安装到本地目标盘。镜像大小为 4,280,287,232 字节，USB 容量须不小于此值。旧版三分区安装镜像不会自动产生此分区。

选择安装菜单后，initramfs 通过源根分区定位同一设备的第 4 分区，确认 `GLULOG` 后尝试挂载；每次在新的 `run-XXXXXX` 目录保存：

- `install.log`：来源检查、安装菜单、目标选择、分区、复制、检查及错误信息。输入本身不记录；选择结果和目标设备会记录。
- `hardware.txt`：内核信息、CPU、内存、固件/主板、块设备型号、容量、扇区和序列号、PCI/USB 设备标识及启动时内核消息。
- `kernel-final.txt`：安装器退出或检查出错时的内核消息快照。

只采集硬件和安装诊断信息，不主动读取应用或医疗数据；硬件序列号、UUID 和内核消息仍可能包含设备标识，分享日志前应检查内容。日志从找到来源根设备并挂载日志分区后开始；更早的固件/GRUB 错误无法记录。日志挂载或写入失败时在控制台记录状态、继续安装，无法保证日志完整；若无法安全卸载已挂载的日志分区则停止并要求处理。文件系统同步写入有助于保留故障前记录，但突然断电或介质故障仍可能导致缺失。每次测试后应正常关机并安全卸载 U 盘，再在其他电脑打开 `GLULOG` 查看。

实机照片中来源 `/usr/g` 报告需要日志恢复；这发生在目标盘选择之前。先前烧录回读通过并不能排除之后的普通启动、非正常断电、克隆 UUID 冲突或介质问题，也不能仅凭照片确定哪一种原因；不能据此认定重新烧录必然解决。

2026-12-30 在隔离 QEMU/OVMF 使用日志版测试副本及独立的 64 GiB 虚拟磁盘：验证了预览、完整安装、日志分区缺失时继续、来源分区需要日志恢复时记录错误，以及多次记录分别保存；日志分区的离线检查通过。移除虚拟 USB 后目标盘进入应用画面，但仍提示 OS 版本不匹配。日志版尚未在实体机验证。生成的 `GLU/GLU5332266-5-CF5332268-5R6_install_log.img` SHA-256 为 `e21b03071bb88d79e87f7a9bfe6ab543eb277b9ca6d2c2e684d43c680046d25b`；它含经过核对的安装脚本及空白 `GLULOG` 分区，未写入实体 U 盘。

#### 故障排查 shell

安装 initramfs 检查失败后，会先结束日志记录并尝试卸载 `GLULOG`，再进入故障 shell；若卸载失败，必须先处理，不能直接拔 U 盘。故障 shell 提供诊断盘使用的 32 位静态 BusyBox，以及从匹配 WR6 来源复制的 `lsblk`、`lsusb`、`lspci`、`ethtool` 和设备 ID 数据库；不替换正常启动或安装流程使用的 shell。可以先运行 `ls /dev`、`lsblk`、`lsusb`、`lspci -nnk`、`dmesg` 和 `busybox --list`。交互命令的输出不会自动写入安装日志；可用照片记录。

这是 root shell，部分工具可以改写磁盘或更改系统状态；先核对设备，不要执行写入、修复或挂载读写操作。它只增加用户空间工具，不增加网卡或其他驱动；旧设备数据库可能无法识别新硬件，数字 PCI/USB ID 仍可用于排查。`lsmod` 不显示编入内核的驱动。

`needs_recovery` 指 ext3 文件系统有未完成的事务日志，恢复通常是重放该日志以使文件系统元数据一致，不是恢复安装日志，也不保证找回所有应用文件。安装器只在安装模式下对启动 U 盘自身回放日志，不修改原始镜像；手工处理时先保留原始镜像或备份，在未挂载的副本上评估并检查，确认身份及影响后再决定是否修复。

诊断 BusyBox 来自 `GLU_Diagnosis/src/busybox/` 的 Ubuntu `busybox-static` 1.30.1 i386 包，目录另保留对应 BusyBox 上游源码、Ubuntu 修改和源码描述文件。该二进制静态链接 glibc 2.35-0ubuntu3.8；对外分发前须核实各组件许可和对应源码义务。Wind River 工具来自用户提供的系统，使用、保存或分发前也须确认授权。

2026-12-30 构建 `GLU/GLU5332266-5-CF5332268-5R6_install_log_diag.img`，SHA-256 为 `56d90a8068884564bc52877a6e30a5247e3b4a031af338edd472a1c77a523191`。隔离 QEMU 使用需要恢复日志的来源副本，进入故障 shell 并运行 `ls /dev`、`lsblk`、`lsusb`、`lspci -nnk`、`ethtool --version` 和 `dmesg`；验证故障日志和 FAT 检查。另验证了无日志分区时的预览和向独立虚拟磁盘完整安装，安装日志与 FAT 检查通过。此版本尚未写入实体 U 盘，实体硬件及应用仍需验证。

## 启动限制与后续改进

- 在目标机固件菜单选择 UEFI USB，并关闭 Secure Boot；新菜单使用 initramfs 按根文件系统 UUID 寻找 ext3 分区、只读挂载后切换到 Wind River init。修正版已用于目标机启动，单屏 fbdev 已显示应用界面；触摸和应用功能仍待验证。
- initramfs 能解决设备名变化和 USB 枚举延迟，不会修复 ext 元数据错误或硬件 I/O 故障。此前日志有 USB reset/device offline 及块设备 I/O 错误；拔盘前必须卸载，若再次掉线应先排查端口、连接和介质。
- 若 initramfs 试验无法完成启动，下一步才测试内核原生支持的 MBR `root=PARTUUID=54292f90-01`（不加载 initramfs）；整盘 DD 克隆会复制 PARTUUID，同机连接多个克隆时可能有歧义。
- 旧内核为 32 位，而 EFI GRUB 为 x86-64；QEMU 已证明本案例可以启动到登录提示，但 EFI runtime 有 32/64 位限制，且虚拟机不能验证目标硬件驱动和应用。
- 本次只追加 MBR 上的 EFI 分区，没有改成 GPT。固件必须支持从该可移动 MBR 盘的 EFI 分区启动。
- 发生异常时保留原分区备份，先核对目标设备身份和完整错误信息；不要直接把 MBR 备份写回正在使用的磁盘。
