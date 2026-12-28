# UEFI vs BIOS MBR

## 背景：Wind River Linux 6 (WR6)

本案例是在原有 BIOS/MBR 启动盘布局上改造为 **UEFI + MBR** 启动。观察到三个分区：

| 分区 | 起始扇区 | 扇区数 | 文件系统/类型 | 用途 |
|---|---:|---:|---|---|
| 1 | 1 | 6,265,349 | ext3 / Linux | 根文件系统 `/` |
| 2 | 6,265,350 | 1,526,175 | ext3 / Linux | `/usr/g`（据案例说明） |
| 3 | 7,792,640 | 262,144 | FAT32 / MBR `0xEF` | EFI System Partition，128 MiB |

> 注意：分区 1 从 LBA 1 开始，属于非典型旧布局。转换 GPT 时 GPT Header 和分区项需要占用磁盘开头的扇区，不能简单原地转换而不移动/重建分区。原系统内核和 initramfs 的实际位置尚未核实。

## 1. 基础概念

- **LBA (Logical Block Addressing)**：按逻辑扇区编号访问磁盘。LBA 0 是首扇区；若逻辑扇区为 512 B，LBA 2048 对应 1 MiB 偏移。
- **MBR (Master Boot Record)**：位于 LBA 0，传统 512 B 布局包括 446 B 引导代码区域、64 B 四项分区表和 2 B `55 AA` 签名。传统 BIOS 可执行 MBR 引导代码；UEFI 启动通常不执行它。
- **GPT (GUID Partition Table)**：使用 GUID 描述磁盘和分区，具有主/备分区表及 CRC32 校验。LBA 0 通常保留 Protective MBR，LBA 1 是主 GPT Header，后续是分区项数组，磁盘末尾有备份。
- **ESP (EFI System Partition)**：供 UEFI 固件读取 EFI 可执行文件的分区，通常使用 FAT 文件系统。ESP 无须是第一个分区。

BIOS/UEFI 是**固件启动机制**，MBR/GPT 是**分区表格式**，不是同一维度。UEFI + MBR 在固件支持时可行；UEFI + GPT 更规范、兼容性通常更好。

## 2. BIOS 与 UEFI 启动路径

### 传统 BIOS + MBR

1. BIOS 选择启动磁盘并读取 LBA 0。
2. 执行 MBR 中的引导代码，进一步加载 bootloader。
3. GRUB 等 bootloader 加载 Linux kernel（及需要的 initramfs）。
4. Kernel 挂载 rootfs 并进入用户空间。

MBR Active/Bootable 标志是否必需取决于具体引导代码，并非 BIOS 的普遍硬性要求。

### UEFI + MBR（本案例）

1. UEFI 固件识别 MBR 分区表，找到类型 `0xEF` 的 FAT32 ESP。
2. 通过 NVRAM 启动项，或固件支持的默认回退路径，执行 `\EFI\BOOT\BOOTX64.EFI`。
3. 案例中的 `BOOTX64.EFI` 是 GRUB 2.12 EFI 程序，嵌入的配置尝试加载 ESP 上的 `EFI/BOOT/grub.cfg`。
4. GRUB 根据菜单定位并加载 Linux kernel 和 initramfs（如需）。
5. Kernel/initramfs 按启动参数定位根文件系统，随后挂载 `/usr/g` 等分区。

ESP 可以位于第三分区；但仅复制 EFI 文件不能保证任意固定磁盘自动启动。NVRAM 启动项可能绑定原磁盘/分区，固件的 fallback 行为也可能不同。Secure Boot 还可能要求签名。

## 3. MBR 与 GPT 对比

| 特性 | MBR | GPT |
|---|---|---|
| 分区表 | LBA 0 中的 4 项 | 主 GPT + 备份 GPT |
| 主分区数量 | 最多 4 个，扩展分区可突破 | 常见实现默认 128 项 |
| 分区类型 | 1 字节，如 Linux `0x83`、ESP `0xEF` | Type GUID，如 ESP `C12A7328-F81F-11D2-BA4B-00A0C93EC93B` |
| 容量 | 512 B 逻辑扇区时约 2 TiB 上限 | 可支持更大磁盘 |
| 完整性保护 | 无标准分区表 CRC/备份 | 主备分区表、CRC32 |
| 分区身份 | Linux 可用磁盘签名+分区号形成 PARTUUID | 每个分区有独立 Unique Partition GUID |
| UEFI | 依赖固件支持 | 标准推荐布局 |

GPT 的优势是分区管理、容量扩展和分区表冗余；**不会自动改善 ext3 文件内容可靠性，也不会让系统启动更快**。对于只有三个分区且稳定工作的旧 WR6 产品，转换收益有限，兼容性风险可能更大。

## 4. UUID、PARTUUID 与磁盘标识

### Filesystem UUID

- 存储在 ext3 等文件系统元数据中；FAT32 的 `UUID` 通常是卷序列号格式。
- 不取决于 MBR/GPT；若不重新格式化，转换分区表通常不改变文件系统 UUID。
- `root=UUID=...` 和 GRUB `search --fs-uuid` 使用文件系统 UUID。

### MBR PARTUUID

Linux 通常由 32-bit MBR Disk Signature 与分区编号组合生成，例如 `1234abcd-01`。改变磁盘签名或分区编号会改变 PARTUUID。

### GPT PARTUUID

GPT 分区项自带独立的 Unique Partition GUID，例如 `8c3e9f12-5a61-4b6e-a2d1-xxxxxxxxxxxx`。MBR 转 GPT 后，PARTUUID 会改变，即使 ext3 文件系统 UUID 保持不变。

### GPT Disk GUID

标识整块 GPT 磁盘，不等于各分区的 PARTUUID，也不等于文件系统 UUID。

**迁移原则：**逐项核对 GRUB、`/proc/cmdline`、`/etc/fstab`、initramfs 脚本和应用脚本引用的是设备名、UUID、PARTUUID 还是磁盘签名。新旧盘同时接入时，不要随意复制重复 UUID。

## 5. 从 MBR + UEFI 转换 GPT + UEFI 的风险

- 本案例第一分区从 **LBA 1** 开始，与 GPT 头/分区项占用区域冲突。不能假定 `sgdisk` 或 `gdisk` 可安全无损原地转换；应先做整盘镜像，并优先在另一块磁盘重建。
- GPT ESP 需要正确的 ESP Type GUID，而不是沿用 MBR `0xEF` 字节类型。
- 原 MBR PARTUUID 会失效；`root=PARTUUID=...`、`fstab`、GRUB 配置需相应更新。
- 旧的 UEFI NVRAM 启动项可能不再指向正确分区，可能需要用 `efibootmgr` 重建。
- GRUB EFI 需要能识别 GPT 和所需文件系统；检查 `part_gpt`、`fat`、`ext2` 等模块是否可用或已内置（GRUB `ext2` 模块支持 ext3）。
- 还需验证 WR6 旧 kernel、initramfs、驱动及定制脚本是否支持 GPT 和新磁盘布局。

## 6. 推荐验证命令

在原系统只读收集信息：

```bash
fdisk -l
blkid
cat /proc/cmdline
cat /etc/fstab
ls /sys/firmware/efi
efibootmgr -v
```

挂载 ESP 后检查（路径按实际情况调整）：

```bash
cat /mnt/esp/EFI/BOOT/grub.cfg
```

重点检查 GRUB `search`、`linux`、`initrd` 和内核 `root=` 参数。`search --fs-uuid --set=root` 设置的是 **GRUB 查找文件的分区**；内核参数 `root=UUID=...` 指的是 **Linux 根文件系统**，二者不必相同。

## 7. 新磁盘重建与迁移建议

1. 完整备份原盘，记录分区起止扇区、分区类型、磁盘签名、UUID、PARTUUID 和启动配置。
2. 使用另一块测试盘建立 GPT：两个 Linux 文件系统分区、一个 FAT32 ESP；分区顺序可保持不变，但需合理对齐。
3. 创建 ext3、ext3、FAT32 文件系统，完整恢复文件、权限、UID/GID、符号链接、设备文件及必要扩展属性；更可靠的方案是文件系统级备份/恢复或经过验证的镜像恢复。
4. 恢复 EFI loader、GRUB 配置、kernel 和 initramfs，核对实际文件路径及模块支持。
5. 统一修正所有 UUID/PARTUUID 引用，必要时创建新的 UEFI NVRAM 启动项。
6. 在目标硬件上**只连接新盘**验证独立启动，检查根分区、`/usr/g`、应用及重启行为。
7. 保留原盘作为可回退基线；未经验证不要直接改写原盘。

## 8. 结论

- UEFI 不要求 ESP 位于磁盘开头，也不要求传统 MBR Active 标志；MBR+UEFI 可以工作，但依赖固件支持。
- GPT 的主要收益是标准化分区类型、独立分区 GUID、分区表冗余和更强扩展能力，而非内核或文件系统功能升级。
- **本案例 LBA 1 即开始 ext3 分区，是原地 MBR→GPT 转换的关键障碍。** 建议新盘重建，而不是直接改原盘。
- 是否能不重新编译 kernel，仍需结合实际 WR6 kernel 配置、initramfs 和启动日志验证。

