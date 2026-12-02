# USB Wi-Fi 网卡驱动诊断与离线软件包准备记录

记录日期：2026-10-27。

配套脚本：[wifi-driver-packages.sh](./wifi-driver-packages.sh)。

## 1. 背景与目标

同一个 USB Wi-Fi 网卡在 Ubuntu Desktop 上能够正常使用，在 Ubuntu Server 上无法识别。需要从正常工作的 Desktop 提取驱动相关信息，并输出 Server 应当准备的软件包及下载命令。

本次采用“识别实际驱动 → 查询软件包归属 → 按目标内核生成候选包”的方式，而不是直接复制 Desktop 上的驱动二进制文件。

原因：

- Desktop 与 Server 的完整内核版本可能不同，编译好的 `.ko`、`.ko.xz`、`.ko.zst` 通常不能跨内核直接使用。
- 除驱动模块外，可能还需要依赖模块、固件、DKMS 源码包及编译依赖。
- Server 缺少图形化 Wi-Fi 配置界面，不代表一定缺少驱动；需要区分硬件枚举、驱动加载与网络配置问题。

**当前交付物是诊断脚本和操作记录，不代表网卡已经修复，也不代表候选软件包已经在真实设备上确认。**

## 2. 环境信息

| 项目 | 能正常使用网卡的机器 | 待修复机器 |
|---|---|---|
| 角色 | Ubuntu Desktop | Ubuntu Server |
| SSH 地址 | `tester@192.168.1.13` | `tester@10.190.62.117` |
| 内核版本 | 尚未获取 | 用户提供：`5.15.0-119-generic` |
| CPU/软件包架构 | 尚未获取 | 用户提供：`amd64` |
| Ubuntu 发行版版本 | 尚未获取 | 尚未获取 |
| USB 网卡芯片及 USB ID | 尚未获取 | 同一个待诊断网卡 |
| 实际驱动名称 | 尚未获取 | 尚未确认 |

注意：仅凭 `5.15.0-119-generic` 不能替代 Ubuntu 发行版版本确认。后文的 `22.04` 仅为参数示例，并非本次已确认的 Server 版本。

## 3. 已执行的操作与结果

### 3.1 尝试只读连接 Desktop

执行：

```powershell
ssh -o BatchMode=yes -o ConnectTimeout=10 tester@192.168.1.13 'uname -r; cat /etc/os-release; command -v lsusb; command -v bash; ip -br link'
```

结果：

```text
tester@192.168.1.13: Permission denied (publickey,password).
```

### 3.2 尝试只读连接 Server

执行：

```powershell
ssh -o BatchMode=yes -o ConnectTimeout=10 tester@10.190.62.117 'uname -r; dpkg --print-architecture; cat /etc/os-release'
```

结果：

```text
tester@10.190.62.117: Permission denied (publickey,password).
```

两次连接均到达 SSH 认证阶段，但当前自动化环境没有可用认证。`BatchMode=yes` 禁止交互式密码提示，因此这不等于用户在终端手动输入密码也无法登录。

未获取远程系统数据，未上传脚本，未在远程安装软件，未修改 SSH 或网络配置。没有要求用户提供密码。

### 3.3 生成诊断脚本

已生成 [wifi-driver-packages.sh](./wifi-driver-packages.sh)，保存在会话文件目录，不放入当前无关项目的源码目录。

### 3.4 本地验证

使用 Windows 上已有的 Git Bash 完成：

| 验证项 | 结果 |
|---|---|
| `bash -n` 语法检查 | 通过 |
| `--help` 帮助输出 | 通过 |
| `-h` 和无参数时显示帮助，不进行系统检查 | 通过 |
| 参数错误时显示错误及完整用法，返回 `2` | 通过 |
| 误用 `.` / `source` 时拒绝执行，不修改调用者的 Shell 选项 | 通过 |
| 使用 LF 换行，避免 CRLF 导致 `invalid option name` | 通过 |
| 缺少参数值时返回退出码 `2` | 通过 |
| 非法内核参数返回退出码 `2` | 通过 |
| 模拟官方驱动包和依赖模块映射至目标内核 | 通过 |
| 模拟无软件包归属的 DKMS 驱动，提示人工处理和目标编译前提，返回 `3` | 通过 |
| 模拟指定接口不存在，明确报错并返回 `1` | 通过 |

模拟测试使用临时数据和命令替身，不代表真实 Ubuntu 网卡测试。临时测试数据已清理。

本次启动安全修复的回归测试保存在 [test-wifi-driver-packages.sh](./test-wifi-driver-packages.sh)，覆盖本目录与仓库根目录的两份脚本。可在本目录运行：

```bash
bash test-wifi-driver-packages.sh
```

该测试只检查语法、LF 换行、帮助、参数错误及错误调用时的 Shell 状态，不执行网卡检查，不修改网络。

尚未验证：真实网卡驱动、真实固件匹配、目标仓库包可用性、离线依赖完整性、Server 驱动加载与联网。

## 4. 脚本功能与判断逻辑

脚本必须使用 `bash wifi-driver-packages.sh ...` 启动，建议在网卡正常工作的 Ubuntu Desktop 上运行，并保持网卡插入。无参数仅显示帮助；提供诊断参数后才检查系统。不要用 `.` 或 `source` 加载到当前登录 Shell。

主要流程：

1. 检查参数、必要命令和 Ubuntu 系统标识。
2. 输出 Desktop 发行版、内核和架构，以及目标 Server 参数。
3. 如果存在 `lsusb`，输出 USB 设备列表。
4. 扫描 `/sys/class/net` 下的无线接口；可按接口名筛选。
5. 沿接口的 `device/driver/module` 找到当前实际绑定的内核模块。
6. 使用 `modinfo -n` 查找模块文件，使用 `dpkg-query -S` 查询文件所属软件包。
7. 将官方 `linux-modules-*` 和 `linux-modules-extra-*` 包映射到目标内核版本。
8. 递归检查 `modinfo -F depends` 声明的依赖模块，合并、去重候选包。
9. 检查模块声明的固件名，以及本机固件文件、压缩变体和软件包归属；有固件声明时加入 `linux-firmware` 候选。
10. 输出 DKMS 状态、人工处理警告、候选包列表及查询/下载命令。

限制：

- 默认检查所有无线接口，包括内置网卡，并不只检查 USB 网卡。有多个接口时应指定 `--interface`。
- `lsusb` 输出不会自动与每个接口做完整的芯片支持匹配。
- 包归属映射不能证明 Server 的旧内核包含同一驱动或支持该 USB ID。
- 固件声明可能覆盖多个芯片变体，不是列表中每个固件都必需。
- 第三方驱动、没有软件包归属的模块、特殊固件等需要人工确认。
- 脚本不会通过 SSH 自动查询 Server，也不会查询远程软件仓库；目标参数由用户提供。
- 提供 `--target-release` 只用于记录和版本差异提示，不会自动切换 APT 软件源。
- 默认执行的是本机 `modinfo` 查询；如果 Desktop 内核升级后尚未重启，应先确认运行内核与模块文件一致。

## 5. 参数与退出码

| 参数 | 默认值 | 含义 |
|---|---|---|
| `--target-kernel` | `5.15.0-119-generic` | Server 的完整内核版本 |
| `--target-arch` | `amd64` | Server 软件包架构 |
| `--target-release` | 未提供 | Server 的 Ubuntu `VERSION_ID`，例如 `22.04` |
| `--interface` | 未指定 | 仅检查指定无线接口，否则检查全部无线接口 |
| `-h`、`--help` | 无 | 显示帮助后退出；无参数也仅显示帮助 |

| 退出码 | 含义 |
|---|---|
| `0` | 帮助正常输出，或已生成官方候选包建议；不表示修复成功 |
| `1` | 脚本显式检测到环境、接口或元数据读取错误 |
| `2` | 参数错误（同时显示用法），或使用了不支持的 Shell / 加载方式 |
| `3` | 存在需要人工处理的问题，候选列表不是完整驱动解决方案 |

脚本启用了 `set -euo pipefail`，其他未处理命令失败也可能导致非零退出。不能只看是否打印过包名判断成功，应同时检查完整输出和退出码。

脚本在启用严格模式前拒绝 `.` / `source` 调用，避免将这些选项应用到登录 Shell。若调用者原本已经启用 `set -e`，错误返回仍可能触发调用者自身的退出规则，因此始终使用独立的 `bash` 进程执行。

## 6. 实际操作步骤

### 6.1 先确认 Server 的真实环境

在 Windows PowerShell 执行，按提示输入 SSH 密码：

```powershell
ssh tester@10.190.62.117 "uname -r; dpkg --print-architecture; cat /etc/os-release"
```

记录内核、架构及 `VERSION_ID`。若与脚本默认值不同，运行脚本时传入实际值。

### 6.2 将脚本复制到 Desktop

下载配套脚本，在脚本所在目录打开 PowerShell：

```powershell
scp .\wifi-driver-packages.sh tester@192.168.1.13:wifi-driver-packages.sh
```

这一步会在 Desktop 用户家目录创建或覆盖同名脚本；若已存在需要保留的文件，应先改名。首次 SSH 连接如提示主机指纹，应通过可信渠道核实后再接受。

### 6.3 在 Desktop 执行

先查看帮助（无需 `sudo`）：

```powershell
ssh -t tester@192.168.1.13 "bash ~/wifi-driver-packages.sh -h"
```

保持 USB 网卡插入，使用默认目标内核与架构进行诊断：

```powershell
ssh -t tester@192.168.1.13 "bash ~/wifi-driver-packages.sh --target-kernel 5.15.0-119-generic --target-arch amd64"
```

使用 `bash` 运行，不需要设置可执行权限，不需要 `sudo`。不要使用 `sh wifi-driver-packages.sh`，因为脚本使用 Bash 数组等语法；也不要使用 `. wifi-driver-packages.sh` 或 `source wifi-driver-packages.sh`。

#### 终端出现 `invalid option name`、`Session stopped`

`.` 是在当前 Shell 中执行脚本，不会按首行声明自动启动 Bash。旧版脚本的 `set -euo pipefail`、`exit` 或执行错误可能使登录 Shell 退出，从而结束 SSH 会话；这不等同于网卡被关闭。脚本本身不修改网络配置或加载/卸载驱动。

CRLF 换行也可能让 Bash 将 `pipefail` 后的回车当作选项名的一部分，导致 `invalid option name`。更新后的脚本使用 LF，仓库通过 [.gitattributes](../.gitattributes) 保持其换行格式。重新上传更新后的脚本；若传输或编辑工具再次改成 CRLF，可在 Ubuntu 上转换：

```bash
sed -i 's/\r$//' wifi-driver-packages.sh
bash wifi-driver-packages.sh -h
```

不要再次用 `.` 试运行。若用独立 `bash` 运行后仍出现实际断网，需要另行检查 SSH、网卡及系统日志，不能仅凭 `Session stopped` 判定驱动故障。

若已确认 Server 是 Ubuntu `22.04`，示例：

```powershell
ssh -t tester@192.168.1.13 "bash ~/wifi-driver-packages.sh --target-kernel 5.15.0-119-generic --target-arch amd64 --target-release 22.04"
```

### 6.4 多网卡时指定接口

先查看 Desktop 接口：

```powershell
ssh tester@192.168.1.13 "ip -br link"
```

根据实际接口名替换下面的 `wlan0`：

```powershell
ssh -t tester@192.168.1.13 "bash ~/wifi-driver-packages.sh --interface wlan0"
```

必要时参考脚本打印的设备路径判断是内置网卡还是 USB 网卡，不要把其他无线网卡的驱动当成目标驱动。

### 6.5 保存完整输出及退出码

若需要留档，先交互登录 Desktop：

```powershell
ssh tester@192.168.1.13
```

在 Desktop 的 Bash 中执行：

```bash
bash ~/wifi-driver-packages.sh --target-kernel 5.15.0-119-generic --target-arch amd64 > ~/wifi-driver-report.txt 2>&1
status=$?
cat ~/wifi-driver-report.txt
printf '\nScript exit code: %s\n' "$status"
```

这组命令会创建或覆盖用户家目录下的报告文件；写报告是调用命令的行为，脚本本身只输出到终端。

需要发行版和接口参数时，将其加入第一行命令。不要只保存最后的候选包列表，前面的驱动归属和警告也是后续判断的依据。

## 7. 如何解读结果

可能出现以下候选列表，**仅为示例，不是已检测结果**：

```text
linux-firmware
linux-modules-5.15.0-119-generic
linux-modules-extra-5.15.0-119-generic
```

- `linux-modules-*`：对应目标内核的模块包。
- `linux-modules-extra-*`：对应目标内核的额外模块包；并非所有 Ubuntu 内核系列都提供这一命名的包。
- `linux-firmware`：固件候选包，具体版本和固件覆盖情况仍需确认。

若出现 `MANUAL REVIEW REQUIRED`、`updates/dkms`、`no dpkg owner` 或特殊固件提示，应先确定第三方驱动来源及其对目标内核的兼容性。

DKMS 场景下，脚本可能提示：

```text
dkms build-essential linux-headers-5.15.0-119-generic
```

这些只是编译前提，**不是网卡驱动本身**。还需要正确的驱动源码或 DKMS 软件包及其依赖；启用 Secure Boot 时还可能需要签名和密钥注册。

## 8. 联网下载与离线安装

以下步骤是后续操作指南，本次尚未执行。

### 8.1 下载环境要求

使用与 Server 的 Ubuntu 发行版、架构匹配的联网 Ubuntu 环境，并配置能够提供目标内核包的可信软件源。可以使用合适的虚拟机；Desktop 不匹配时不能直接使用其软件源。

先执行脚本打印的 `apt-cache policy`，确认每个包有可用候选版本，再执行打印的 `apt download`。

例如，只有确认实际输出要求这些包后才执行：

```bash
apt-cache policy linux-modules-extra-5.15.0-119-generic linux-firmware
apt download linux-modules-extra-5.15.0-119-generic:amd64 linux-firmware:amd64
```

`linux-firmware` 等包可能是 `Architecture: all`，属于跨 CPU 架构的数据包；按目标架构查询/解析时也应核对实际候选元数据。不要把它误认为可跨 Ubuntu 发行版随意混装。

如提示找不到包或没有候选版本，先核实软件源、目标发行版及旧内核包保留情况。不要随意从另一发行版下载同名包。必要时评估升级到受支持的新内核，而不是复制 Desktop 的模块强行加载。

### 8.2 离线依赖

`apt download` 只下载列出的包，不会自动准备所有依赖，也不代表这些包均缺失于 Server。

应根据 Server 已安装的软件包和目标包依赖补齐离线材料。联网环境中已经安装某个依赖，也不能证明离线 Server 已经安装。严格离线场景可评估发行版提供的 `apt-offline` 等工具，并按其工作流程准备；本脚本未实现自动依赖闭包。

### 8.3 传输与安装

将核对过的 `.deb` 包通过 U 盘或可用网络传至 Server 的专用目录。只安装该目录中明确准备的包，不要混入其他发行版或无关软件包。

在 Server 上进入该目录后，可按实际文件名执行：

```bash
sudo apt install ./实际模块包文件名.deb ./实际固件包文件名.deb
```

上面是占位示例，必须替换为真实文件名，并根据实际需求增减。完全离线时，APT 若报告缺依赖，应补齐后重试；不能把尝试在线修复依赖当成离线方案。

如果需要重启，应先安排维护窗口并确保有线网络或控制台回退通道，避免远程失联。

## 9. Server 修复后的验证

在 Server 检查：

```bash
uname -r
lsusb
ip -br link
sudo journalctl -k -b --no-pager | grep -Ei 'usb|firmware|wlan|wifi|80211|verification|key was rejected'
```

判断顺序：

| 现象 | 优先检查 |
|---|---|
| `lsusb` 看不到网卡 | USB 接口、供电、硬件连接、虚拟机 USB 直通 |
| USB 可见但没有无线接口 | 芯片支持、驱动模块、固件、模块签名及内核日志 |
| 无线接口存在但无法联网 | 射频禁用、Netplan、无线认证、地址与路由配置 |
| `Invalid module format` | 模块和运行内核不兼容 |
| `Key was rejected` 等签名错误 | Secure Boot、模块签名和密钥注册 |

如有 `rfkill`，还可执行：

```bash
rfkill list
```

确认实际模块名称后，可以检查：

```bash
modinfo 实际模块名
```

需要手工加载时再执行 `sudo modprobe 实际模块名`；该命令会改变模块加载状态，不属于本次只读诊断。

无线接口出现只是驱动层验证，完整成功还需要确认 Wi-Fi 关联、IP 地址、路由、DNS 及实际联网。更改网络配置前应保留现有 SSH 回退连接。

## 10. 当前状态与后续待办

- [x] 确认两台机器的角色和 SSH 地址。
- [x] 记录用户提供的目标内核和架构。
- [x] 尝试只读 SSH，记录认证失败。
- [x] 生成诊断脚本。
- [x] 完成 Bash 语法、参数与部分模拟分支测试。
- [x] 生成本操作记录。
- [ ] 确认 Server 的 Ubuntu `VERSION_ID`。
- [ ] 用户交互登录并上传脚本至 Desktop。
- [ ] 在真实 Desktop 网卡上执行脚本，保存完整输出和退出码。
- [ ] 核对 USB ID、实际模块、固件与 DKMS 情况。
- [ ] 验证目标内核芯片支持及软件包候选版本。
- [ ] 准备软件包及完整离线依赖。
- [ ] 在维护窗口安装并完成驱动与联网验证。

本记录未包含密码、私钥或其他认证凭据。两台主机地址属于本次操作环境信息；对外分享本文或诊断报告前，应按需要脱敏。
