# GLU 独立诊断启动盘

此目录归档 USB 和网络诊断启动盘的构建材料。它**不是 DCU 或 GLU 应用系统**：原诊断盘使用 `GLU5332266-5-CF5332268-5R6 .img` 的 32 位 Wind River `3.10.62-ltsi-WR6.0.0.18_standard` 内核，配以独立 GRUB 和 BusyBox initramfs；不是从 `DCU5437777-02Rev2.img` 制作的。原 R6 镜像 SHA-256：`b80a887a5097bd011ce3333790ee3a1ba0f6fa3a6b3095f10b624443634630f8`。

## 已归档内容

- `images/glu-diagnostic.img.gz`：已验证的完整诊断盘压缩镜像；解压后约 193 MiB，可写入一只允许清空的 U 盘。压缩包 SHA-256：`d342368e84bc2189e7e07c231718e6032c89ca6bead81f3611e53ad2ded955d4`；解压后 `.img` SHA-256：`f76cce7a90d252a435f62e0ed25de9b2533d1a66bb0731277d33ad8ebf499a89`。
- `build.py`、`init`、`diag`、`diag-usb`、`diag-net`、`udhcpc.script`：诊断盘生成代码及启动和测试脚本。
- `src/grub-2.12/`：GRUB 2.12 源码包、上游签名及 GNU keyring。源码包 SHA-256：`f3c97391f7c4eaa677a78e090c7e97e6dc47b16f655f04683ebd37bef7fe0faa`。
- `src/busybox/`：32 位 Ubuntu `busybox-static` 二进制包、对应 BusyBox 上游源码、Ubuntu 修改和源码描述文件。构建示例直接从归档的二进制包提取 BusyBox；其源码包可用于审查或自行编译。

诊断镜像包含从用户提供的 Wind River 产品镜像提取的内核；可选硬件工具及其动态库也来自 Wind River 文件系统。**使用、保存或分发前应确认拥有相应授权**；本目录不包含 Wind River 内核源码或完整 SDK，不能据此重编该内核。Ubuntu BusyBox 包标注静态链接了 glibc 2.35-0ubuntu3.8；若要分发，还需核查各组件的许可及相应源码提供义务。

## 镜像和启动文件结构

最新本地诊断镜像 `work/glu-diagnostic-automount.img` 是一份约 193 MiB 的**整盘镜像**，不是普通的 Linux 根目录。它使用 MBR 分区表，包含两个 FAT32 分区：

```text
glu-diagnostic-automount.img
├── 第 1 分区 GLUBOOT（128 MiB，EFI 系统分区）
│   └── EFI
│       ├── BOOT/BOOTX64.EFI       64 位 UEFI GRUB 启动程序
│       └── GLUDIAG
│           ├── grub.cfg           启动菜单及内核参数
│           ├── bzImage            32 位 Wind River Linux 内核
│           └── initramfs.gz       压缩的初始用户空间和诊断工具
└── 第 2 分区 GLUDIAG（64 MiB，诊断数据分区）
    ├── GLUDIAG.ID                 本镜像的分区匹配标记
    ├── diag.log                   运行 diag 后产生的日志（初始不存在）
    └── 其他测试或用户保存的文件   初始不存在
```

上图显示的是**分区内路径**：截图显示的是第二分区 `GLUDIAG`，所以看不到第一分区 `GLUBOOT` 里的内核和启动文件。写入较大 U 盘后，镜像以外的剩余空间不会自动划入这两个分区。不要删除或修改 `GLUDIAG.ID`：启动脚本将它与 initramfs 内的 `/etc/diag-id` 比较，以识别诊断盘；重复克隆使用相同标记，不要同时连接。

`diag usb --test`（旧版为 `diag-usb`）会创建名为 `GLU` 加随机字符的 1 MiB 测试文件，回读后保留。截图中的 `GLUOX9tYd` 和 `GLUxbAbJx` 名称及大小与这类文件一致；确认不再需要时可删除测试文件，但不要删除标记或尚需保留的日志。

### 内核、initramfs 和驱动分别在哪里？

启动顺序为：**x86-64 UEFI 固件 → `BOOTX64.EFI`（GRUB）→ 根据 `grub.cfg` 分别加载 `bzImage` 和 `initramfs.gz` → 内核解压初始文件系统到内存 → 运行其中的 `/init` → 进入 BusyBox shell**。

- **`bzImage` 是已编译好的 Linux 内核二进制**，与 `initramfs.gz` 是两个独立文件。内核负责进程、内存、硬件设备、文件系统及网络等；具体功能和驱动取决于原内核的配置。某些驱动可内建于内核，也可另以匹配的 `.ko` 模块提供。
- **`initramfs.gz` 是 gzip 压缩的 cpio 文件系统归档，不是内核本身**。最新镜像包含 `/init`、BusyBox、`diag` 脚本、可选的 `lsusb`/`lspci`/`lsblk`/`ethtool`、它们的共享库和设备 ID 数据库。`/init` 挂载 `/proc`、`/sys`、`/dev`，并尝试挂载诊断数据分区；这些命令、数据库和脚本属于用户空间，不等于硬件驱动。
- 本构建脚本**没有编译内核或把上述用户空间程序编入内核**，而是把已有 `bzImage` 与新打包的外部 `initramfs.gz` 分别交给 GRUB。原厂内核自身是否还带有内建 initramfs，需要另行检查。
- 最新外部 initramfs 和两个分区中**没有打包 Linux `.ko` 驱动模块**。因此现有诊断依赖内核中已内建且可工作的功能；没有模块文件并不能证明内核完全没有对应驱动。增加网卡支持需要先核实内核配置及驱动绑定，再寻找与该内核版本和配置兼容的驱动模块或重新构建内核，不能靠加入 `ethtool` 或更新 ID 数据库替代驱动。`lsmod` 也不会列出内建驱动。
- 初始根目录在内存中；`/sys`、`/proc` 等是内核提供的虚拟文件系统。只有成功挂载后，写入 `/u-disk` 才会保存到第二分区；未挂载时该目录仍只是内存中的目录。

这与原来的 GLU 应用启动盘不同：原 R6 镜像约 3.74 GiB，使用独立的 Linux 系统和数据分区；其正常启动需要原系统根文件系统和应用文件。诊断盘只复用其中的内核，使用精简的内存用户空间，不包含完整 GLU 应用，也不切换到原应用根文件系统。

### 截图中实体 U 盘的版本

2026-12-29 只读检查截图对应的实体盘：第一分区的内核 SHA-256 为 `9db8ededb94f6bf92bc55f60ffeb38920d5f0438bc9bd505bdc902e00e5df261`，与最新本地镜像一致；但其 `initramfs.gz` SHA-256 为 `1afe91f04859cea0bc31767c0033071bbb547e6970710eedef13fe6c31c61936`，**不同于**最新镜像的 `c854d1678cddcd57dd8d10d3395dba8357d3eacd9724cbb9c18ef09ea3de3b8c`。该实体盘的旧版 initramfs 只有 `diag-usb`、`diag-net` 等旧脚本，不含新版 `diag`、自动挂载 `/u-disk` 或新增的四个硬件工具。本次检查未修改实体盘；QEMU 的新功能不代表实体盘已经更新。

同日后续实机启动出现 `RAMDISK: EOF while reading compressed data`。只读检查发现实体盘上的 `initramfs.gz` 只有 1,068,151 字节，是新版文件的截断前缀；其长度恰好等于旧版文件长度，但造成截断的原因尚未确定。经用户同意，卸载 SanDisk 测试盘分区后重新写入 `work/glu-diagnostic-automount.img`，以直接 I/O 回读全部 202,375,168 字节，其 SHA-256 与原镜像一致；两个 FAT 分区通过 `fsck.vfat -n`，只读挂载确认 initramfs 为 3,037,212 字节且 gzip 检查通过。**重新写盘后尚待目标机启动验证**。检查过程中该 U 盘曾显示 0 B，重新插入后恢复；若再次出现容量异常或 I/O 错误，应停止测试并排查连接或更换介质。

### 重建时需要源码还是二进制？

| 部分 | 当前构建输入与处理方式 | 是否重新编译 |
|---|---|---|
| GRUB | `src/grub-2.12/` 中的 GRUB 源码包及构建工具；编译后的 `grub-mkstandalone` 和 GRUB 模块生成 `BOOTX64.EFI`，并嵌入启动所需的 GRUB 模块及配置入口 | 首次需从源码构建 GRUB；已有匹配构建目录时可复用 |
| Linux 内核 | 从原 R6 镜像或已有诊断镜像提取已经编译的 `bzImage` | 否；没有内核源码和 SDK，不能在此重编 |
| initramfs 用户空间 | 归档的 32 位 BusyBox **可执行二进制**，本目录的 shell 脚本；可选项还包含匹配的 32 位 Wind River 工具二进制、动态加载器、共享库和设备 ID 数据库 | 不编译这些程序；创建目录后用 `cpio` 和 gzip 打包。BusyBox 源码可供另行审查或编译 |
| 磁盘镜像 | 上述生成或复制的文件，及 Python、`pyfatfs`、`fakeroot`、`cpio`、`dosfstools` 等构建工具 | 生成分区表、FAT 文件系统和 `.img`；不写实体设备 |

未来新生成的版本按 `glu-diagnostic_Rx.img` 命名，用实际版本号替换 `x`；这不会自动修改已有镜像文件名。

## 还原已有镜像

```sh
cd GLU_DCU_OS/GLU_Diagnosis
mkdir -p work
gzip -dc images/glu-diagnostic.img.gz > work/glu-diagnostic.img
sha256sum work/glu-diagnostic.img
```

确认哈希与上面列出的解压后值完全相同，再使用可靠的磁盘镜像写入工具选择**已核对型号、序列号、容量和挂载状态的可擦除 U 盘**，写入 `work/glu-diagnostic.img`。写入会覆盖整只 U 盘，不要选择电脑内置磁盘。写完应同步、卸载并完整回读校验。解压出的镜像和 `work/` 均为本地工作文件，不提交 Git。

不要同时连接该镜像的多个克隆：它们具有相同的诊断分区标记。镜像提供无密码 root shell，仅用于隔离测试，不用于临床或生产网络；启动需兼容 x86-64 UEFI 并关闭 Secure Boot。

## 重建镜像

构建环境需要 Python 3、`pyfatfs==1.1.0`、`fakeroot`、`cpio`、`dosfstools`、`dpkg-deb`，以及 GRUB 的构建依赖（C 编译器、make、flex、bison 等）。使用 `--source` 从原 R6 镜像提取内核时还需要 GNU `dd` 和 `debugfs`。以下示例使用归档诊断盘中的同一内核，不需要完整 R6 镜像：

```sh
cd GLU_DCU_OS/GLU_Diagnosis
mkdir -p work
gzip -dc images/glu-diagnostic.img.gz > work/glu-diagnostic.img
sha256sum work/glu-diagnostic.img
# 必须确认上面的 SHA-256 与本文件“已归档内容”中的解压后值一致。
dpkg-deb -x src/busybox/busybox-static_1.30.1-7ubuntu3.1_i386.deb work/busybox

tar -xf src/grub-2.12/grub-2.12.tar.xz -C work
printf 'depends bli part_gpt\n' > work/grub-2.12/grub-core/extra_deps.lst
mkdir -p work/grub-2.12/build
(cd work/grub-2.12/build && ../configure --with-platform=efi --target=x86_64 --disable-werror && make -j2)

python3 build.py --diagnostic-image work/glu-diagnostic.img \
  --busybox work/busybox/bin/busybox \
  --grub-build work/grub-2.12/build \
  --output work/glu-diagnostic_Rx.img
```

`--diagnostic-image` 只读地从归档盘的 EFI 分区提取内核；亦可改用 `--source /原始R6镜像路径`，但脚本使用的是该 R6 镜像的固定分区偏移，不能随意换成 DCU 镜像。输出路径必须不存在，脚本只创建普通镜像文件，不写物理盘。重建时生成新的诊断标记，镜像哈希会变化；脚本会对两个新 FAT 分区执行 `fsck.vfat -n`。实际烧录前仍应先在隔离虚拟机中验证启动与诊断功能。

如需加入 `lsusb`、`lspci`、`lsblk` 和 `ethtool`，还需用户提供的匹配 32 位 Wind River 文件系统归档。以下操作会在 `work/wr6-rootfs` 提取库和四个工具；在上面的 `python3 build.py` 命令中另加 `--wr6-rootfs work/wr6-rootfs`：

```sh
mkdir -p work/wr6-rootfs
tar -xjf ../GLU/intel-x86-32-glibc-std-sato-standard-dist.tar.bz2 \
  -C work/wr6-rootfs ./lib ./usr/lib ./usr/bin/lsusb ./usr/bin/lsblk \
  ./usr/sbin/lspci ./usr/sbin/ethtool ./usr/share/usb.ids.gz ./usr/share/pci.ids.gz
```

构建器仅复制所需程序、共享库和设备 ID 数据库；省略 `--wr6-rootfs` 时仍生成原来的 BusyBox 精简环境。数据库来自旧系统，可能无法识别较新的硬件，数字 ID 仍可用于查询。文件系统归档及提取内容不在此目录归档，需自行保留并确认授权。

GRUB 源码包可使用归档的签名和 keyring 验证；历史检查中的签名密钥已过期，仍需独立核实指纹、来源及当前信任状态。BusyBox 源码包哈希可按其 `.dsc` 文件核对。

## 测试记录

原始诊断盘曾在隔离 QEMU 中到达命令行，并通过虚拟 USB 1 MiB 写入回读、虚拟网卡 DHCP 和网关 ping 测试；重复标记时 USB 写测试会拒绝执行。该结果不证明实际机器的 USB、Intel I225-IT 网卡或驱动正常。`diag-usb` 只写带本镜像标记的可移动 USB 测试分区；`diag-net` 发起一次 DHCP。更多上下文见 [GLU_DCU_OS README](../README.md)。

2026-12-29 从本目录的 GRUB 源码重新构建 GRUB，并从归档诊断盘和 BusyBox 二进制包重建了新镜像；两个新 FAT 分区均通过只读检查。该次重建尚未验证虚拟机或实机启动，不能视为完整启动测试。

### 硬件诊断命令

启动后运行 `diag help` 查看选项，或使用 `diag all` 依次采集 USB、网卡、内存、磁盘、音频、传感器和显卡信息；也可以组合类别，例如 `diag usb net disk`。每次运行的完整结果、UTC 时间、命令及退出状态会**追加**到诊断 U 盘测试分区根目录的 `diag.log`，然后显示在屏幕上；运行结束前请勿拔盘。记录日志时会写入该 U 盘，但清单命令不会主动发 DHCP、测试其他磁盘或播放声音。

交互式终端自动分页：按空格显示下一页、回车显示下一行、`q` 退出；重定向时输出完整文本。结果先采集、写入日志后再显示，所以主动 USB 写测试和 DHCP 测试的输出也不是实时显示；退出分页不会丢失已保存的报告。每次保存前检查是否恰好存在一个匹配当前启动镜像标记的可移动 USB 分区；未找到、连接重复克隆或写入失败时会报错并返回非零状态。关机后将 U 盘插入其他电脑，从名为 `GLUDIAG` 的 FAT 分区读取 `diag.log`。日志包含 MAC、设备序列号等信息，分享前请检查。

启动时等待并检查匹配标记的可移动 USB 分区，找到唯一分区后自动以读写方式挂载到 `/u-disk`；其他磁盘不会自动挂载。启动后可使用 `mount` 确认，如果未挂载可运行 `diag-usb --mount` 重试。`/u-disk/diag.log` 是 U 盘上的日志，`/tmp` 和未挂载时的 `/u-disk` 则属于临时内存系统；**重定向之前必须确认 `/u-disk` 已挂载**：

```sh
mount | grep ' /u-disk '
lspci -nnk > /u-disk/lspci.log 2>&1
sync
```

不要同时连接同一诊断镜像的多个克隆；自动挂载只能检查当时已被内核发现的设备，之后插入的克隆不会撤销直接重定向。拔盘或关机前先离开挂载目录并卸载，以免文件系统处于未清洁状态：

```sh
cd /
sync
umount /u-disk
poweroff -f
```

若卸载失败，请勿拔盘；关闭占用该目录的程序后重试。QEMU 使用虚拟 U 盘副本，不会写入实体 U 盘。直接运行普通命令不会自动写入 `diag.log`，须运行 `diag` 采集报告。

带可选工具的镜像可运行 `lsusb`、`lsusb -t`、`lspci -nnk`、`lsblk`、`ethtool eth0`（网卡名需按实际情况替换）。BusyBox 还提供 `ip`、`ifconfig`、`fdisk`、`df`、`free`、`dmesg`、`lsmod`、`modinfo`、`ping`、`ps`、`top`、`more`、`vi` 等，运行 `busybox --list` 查看完整列表。主动更改配置、写盘或网络探测的命令应谨慎使用。

硬件型号、PCI/USB ID、绑定驱动及模块版本等取决于旧内核通过 sysfs 暴露的信息；内存条型号、SMART 健康状态、音频播放、内存压力测试等不在此精简环境的只读清单中，未发现信息也不代表硬件不存在。

`diag vga` 查看 PCI 显示控制器及驱动、framebuffer、DRM 接口状态和模式、可读取的 EDID、相关内核日志。旧内核或固件可能不提供这些信息；这只是信息采集，不验证屏幕画质或触摸功能。

需要主动测试时，`diag usb --test` 会向带唯一标记的诊断 U 盘测试分区写入 1 MiB 并回读；`diag net --dhcp`（可在后面指定网卡名）会启用接口并请求 DHCP。这两项不会由 `diag all` 执行。诊断信息可能包含 MAC 地址、序列号及内核命令行，分享前请检查。

### 网卡信息采集

启动后运行 `diag net`，只采集信息，不启动接口或请求 DHCP；运行 `diag net --dhcp` 或 `diag net --dhcp eth0` 可继续测试 DHCP。信息包括内核版本、PCI 网络控制器的厂商/设备/子系统 ID、驱动绑定及模块、网卡 MAC、链路状态、速率、USB 设备属性（如适用）和相关内核日志。PCI 设备即使没有网卡接口或驱动也会显示；输出取决于旧内核提供的 sysfs 属性，未加入可选工具时会明确提示 `ethtool` 不可用。直接运行旧命令 `diag-net` 或 `diag-usb` 不会自动写入 `diag.log`，应使用 `diag`。

归档的 `images/glu-diagnostic.img.gz` 是之前的版本，不包含后来修改的脚本或可选工具；必须按“重建镜像”生成新镜像并写入测试 U 盘。本机带工具和自动挂载功能的测试镜像为 `work/glu-diagnostic-automount.img`，SHA-256 为 `07365e2a205947c9280e4f1032eb9d60d8b68371be16491b0b605c8dca2b7b5c`；`work/` 不提交，其他机器需自行重建。已在隔离 QEMU 验证工具、自动挂载、重定向、诊断日志、USB 测试和重复标记时拒绝保存。尚未在目标机或实体 U 盘验证。

## 常见缩写

| 缩写 | 英文 | 含义 |
|---|---|---|
| GRUB | GRand Unified Bootloader | 启动加载器；本项目用它加载内核和 initramfs |
| GNU | GNU's Not Unix! | GNU 项目名称，属于递归缩写 |
| OS | Operating System | 操作系统 |
| BIOS | Basic Input/Output System | 基本输入输出系统，传统固件接口 |
| UEFI | Unified Extensible Firmware Interface | 统一可扩展固件接口；现代计算机的固件启动接口 |
| EFI | Extensible Firmware Interface | 可扩展固件接口；UEFI 的前身，文件名 `.EFI` 常用于 UEFI 程序 |
| ESP | EFI System Partition | EFI 系统分区；本诊断盘的 `GLUBOOT` 就是 ESP |
| MBR | Master Boot Record | 主引导记录；也常指使用其中分区表的磁盘布局 |
| GPT | GUID Partition Table | GUID 分区表，另一种磁盘分区布局 |
| FAT32 | File Allocation Table 32 | 文件系统格式；本诊断盘两个分区均使用 FAT32 |
| UUID | Universally Unique Identifier | 通用唯一标识符；可用于标识文件系统或其他对象 |
| initramfs | Initial RAM Filesystem | 初始内存文件系统；本项目的诊断用户空间 |
| initrd | Initial RAM Disk | 初始内存磁盘；与 initramfs 相关，但格式和实现方式不完全相同 |
| `.ko` | Kernel Object | Linux 内核模块文件的常见扩展名 |
| ELF | Executable and Linkable Format | Linux 常用的可执行文件和共享库格式 |
| QEMU | 常解释为 Quick EMUlator | 模拟器和虚拟化工具，可用于运行测试虚拟机 |
| VM | Virtual Machine | 虚拟机 |
| OVMF | Open Virtual Machine Firmware | 常用于 QEMU 的 UEFI 固件 |
| USB | Universal Serial Bus | 通用串行总线，例如 U 盘使用的接口 |
| PCI / PCIe | Peripheral Component Interconnect / PCI Express | 硬件设备连接总线；网卡和显卡常通过 PCIe 连接 |
| VID / PID | Vendor ID / Product ID | USB 设备的厂商 ID / 产品 ID；PCI 设备也有相应的厂商和设备 ID |
| NIC | Network Interface Controller | 网络接口控制器，即网卡 |
| IP | Internet Protocol | 互联网协议；IP 地址用于网络通信 |
| DHCP | Dynamic Host Configuration Protocol | 动态主机配置协议，可自动分配 IP 地址等配置 |
| MAC | Media Access Control | 媒体访问控制；MAC 地址是网络接口的链路层地址 |
| CPU / GPU | Central / Graphics Processing Unit | 中央处理器 / 图形处理器 |
| VGA | Video Graphics Array | 视频图形阵列；也常泛指传统显示接口或显示控制器 |

`dmesg` 是查看内核环形缓冲区消息的命令，`BusyBox` 是集成多种常用命令的程序名称；两者都不是内核本身。
