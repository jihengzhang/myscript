# GLU 独立诊断启动盘

此目录归档 USB 和网络诊断启动盘的构建材料。它**不是 DCU 或 GLU 应用系统**：原诊断盘使用 `GLU5332266-5-CF5332268-5R6 .img` 的 32 位 Wind River `3.10.62-ltsi-WR6.0.0.18_standard` 内核，配以独立 GRUB 和 BusyBox initramfs；不是从 `DCU5437777-02Rev2.img` 制作的。原 R6 镜像 SHA-256：`b80a887a5097bd011ce3333790ee3a1ba0f6fa3a6b3095f10b624443634630f8`。

## 已归档内容

- `images/glu-diagnostic.img.gz`：已验证的完整诊断盘压缩镜像；解压后约 193 MiB，可写入一只允许清空的 U 盘。压缩包 SHA-256：`d342368e84bc2189e7e07c231718e6032c89ca6bead81f3611e53ad2ded955d4`；解压后 `.img` SHA-256：`f76cce7a90d252a435f62e0ed25de9b2533d1a66bb0731277d33ad8ebf499a89`。
- `build.py`、`init`、`diag-usb`、`diag-net`、`udhcpc.script`：诊断盘生成代码及启动和测试脚本。
- `src/grub-2.12/`：GRUB 2.12 源码包、上游签名及 GNU keyring。源码包 SHA-256：`f3c97391f7c4eaa677a78e090c7e97e6dc47b16f655f04683ebd37bef7fe0faa`。
- `src/busybox/`：32 位 Ubuntu `busybox-static` 二进制包、对应 BusyBox 上游源码、Ubuntu 修改和源码描述文件。构建示例直接从归档的二进制包提取 BusyBox；其源码包可用于审查或自行编译。

诊断镜像包含从用户提供的 Wind River 产品镜像提取的内核。**使用、保存或分发前应确认拥有相应授权**；本目录不包含 Wind River 内核源码或完整 SDK，不能据此重编该内核。Ubuntu BusyBox 包标注静态链接了 glibc 2.35-0ubuntu3.8；若要分发，还需核查各组件的许可及相应源码提供义务。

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
  --output work/glu-diagnostic-rebuilt.img
```

`--diagnostic-image` 只读地从归档盘的 EFI 分区提取内核；亦可改用 `--source /原始R6镜像路径`，但脚本使用的是该 R6 镜像的固定分区偏移，不能随意换成 DCU 镜像。输出路径必须不存在，脚本只创建普通镜像文件，不写物理盘。重建时生成新的诊断标记，镜像哈希会变化；脚本会对两个新 FAT 分区执行 `fsck.vfat -n`。实际烧录前仍应先在隔离虚拟机中验证启动与诊断功能。

GRUB 源码包可使用归档的签名和 keyring 验证；历史检查中的签名密钥已过期，仍需独立核实指纹、来源及当前信任状态。BusyBox 源码包哈希可按其 `.dsc` 文件核对。

## 测试记录

原始诊断盘曾在隔离 QEMU 中到达命令行，并通过虚拟 USB 1 MiB 写入回读、虚拟网卡 DHCP 和网关 ping 测试；重复标记时 USB 写测试会拒绝执行。该结果不证明实际机器的 USB、Intel I225-IT 网卡或驱动正常。`diag-usb` 只写带本镜像标记的可移动 USB 测试分区；`diag-net` 发起一次 DHCP。更多上下文见 [GLU_DCU_OS README](../README.md)。

2026-12-29 从本目录的 GRUB 源码重新构建 GRUB，并从归档诊断盘和 BusyBox 二进制包重建了新镜像；两个新 FAT 分区均通过只读检查。该次重建尚未验证虚拟机或实机启动，不能视为完整启动测试。

### 网卡信息采集

启动后运行 `diag-net --info`，只打印信息，不启动接口或请求 DHCP；`diag-net` 或 `diag-net eth0` 先打印相同信息，再按原流程测试 DHCP。信息包括内核版本、PCI 网络控制器的厂商/设备/子系统 ID、驱动绑定及模块、网卡 MAC、链路状态、速率、USB 设备属性（如适用）和相关内核日志。PCI 设备即使没有网卡接口或驱动也会显示；输出取决于旧内核提供的 sysfs 属性，`ethtool` 不在当前精简镜像中时会明确提示。MAC 地址及设备序列号可能敏感，分享日志前请检查。

归档的 `images/glu-diagnostic.img.gz` 是之前的版本，不包含后来修改的脚本；必须按“重建镜像”生成新镜像并写入测试 U 盘，才能在目标机使用新的采集功能。2026-12-29 在本机另存了已重建的 `work/glu-diagnostic-netinfo.img`（SHA-256：`8e3a7118ecde4c2a67468419eb09b4c93a17c5f1b347fbe61054d7463e8ae230`）；`work/` 不提交，其他机器需自行重建。此镜像在隔离 QEMU 中验证了 `--info`、虚拟 e1000e 的 DHCP 和无网卡退出，尚未在目标机或实体 U 盘上验证。
