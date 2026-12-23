# 静态 IP 配置：Ubuntu 与 SLES

> **警告：以下旧文档和示例尚未更新。** 旧脚本已停用：它会在备份前覆盖配置，还调用本机不支持的 `netplan validate`。不要执行下方旧命令或依赖旧的 IP 和 DNS 说明。

此机器的 Ubuntu 已配置 `10.190.62.138/22`，网关 `10.190.60.1`，
DNS 为 `10.56.56.56` 和 `10.56.56.156`。另一套系统安装在同一台机器、
且不会与 Ubuntu 同时运行时，可以使用相同地址；请先向网络管理员确认地址已预留。
两套系统的网卡名可能不同。

Ubuntu 当前使用 Netplan 和 NetworkManager。SLES 15 SP6 通常使用 wicked；
请先使用 `systemctl is-active wicked` 和 `systemctl is-active NetworkManager`
检查实际管理器，不要把 Ubuntu 的 Netplan 配置用于 SUSE。
SLES 使用 YaST 的 Network Settings 配置静态地址、网关和 DNS；网络变更前
应确保有本机或带外控制台，以便连接中断时恢复。

企业 CA 可使用 `../../Certificates/installCA/install-ca.sh`，它会根据系统选择证书目录，
显示指纹并要求确认。应先与公司 IT 核对指纹；不应信任未知证书。

---

# 以下为旧版 Ubuntu 说明（仅供历史参考，请勿照此操作）

这个包包含了在 Ubuntu 20.04+ 系统上配置固定 IP 地址的完整解决方案。

## 📦 包含文件

| 文件 | 说明 |
|-----|-----|
| `set-static-ip.sh` | ⭐ **自动化配置脚本**（主工具） |
| `how-to-set-static-ip.html` | 📖 完整图形化指南（浏览器打开） |
| `QUICK_REFERENCE.sh` | 📝 快速命令参考 |
| `README.md` | 📋 本文件 |

## 🚀 快速开始

### 最简单的方式（推荐）

```bash
sudo bash set-static-ip.sh \
  --interface enp4s0f2np2 \
  --ip 10.189.131.205 \
  --netmask 24 \
  --gateway 10.189.130.1 \
  --dns "8.8.8.8 114.114.114.114"
```

**就这么简单！** 脚本会自动：
- ✅ 验证参数
- ✅ 检查网卡
- ✅ 生成配置文件
- ✅ 验证配置语法
- ✅ 应用配置
- ✅ 验证是否生效

### 查看快速参考

```bash
bash QUICK_REFERENCE.sh
```

这会显示所有常用命令和配置示例。

### 查看完整指南

用浏览器打开 `how-to-set-static-ip.html`：
```bash
# Linux
xdg-open how-to-set-static-ip.html

# macOS
open how-to-set-static-ip.html

# Windows (PowerShell)
start how-to-set-static-ip.html
```

## 📋 脚本用法

### 基本语法

```bash
sudo bash set-static-ip.sh [选项]
```

### 必需参数

| 参数 | 说明 | 示例 |
|-----|-----|-----|
| `--interface` | 网卡名称 | `enp4s0f2np2`, `eth0` |
| `--ip` | IP 地址 | `10.189.131.205` |
| `--netmask` | 子网掩码位数 | `24`, `25`, `16` |
| `--gateway` | 网关地址 | `10.189.130.1` |

### 可选参数

| 参数 | 说明 |
|-----|-----|
| `--dns` | DNS 服务器（空格分隔，默认不设置） |
| `--yes` | 跳过确认提示 |
| `--help` | 显示帮助信息 |

## 📚 常见场景

### 场景 1：当前系统配置

```bash
sudo bash set-static-ip.sh \
  --interface enp4s0f2np2 \
  --ip 10.189.131.205 \
  --netmask 24 \
  --gateway 10.189.130.1 \
  --dns "8.8.8.8 114.114.114.114"
```

### 场景 2：家庭网络（192.168.1.x）

```bash
sudo bash set-static-ip.sh \
  --interface eth0 \
  --ip 192.168.1.100 \
  --netmask 24 \
  --gateway 192.168.1.1
```

### 场景 3：公司网络（10.x.x.x）

```bash
sudo bash set-static-ip.sh \
  --interface enp4s0f2np2 \
  --ip 10.0.0.50 \
  --netmask 24 \
  --gateway 10.0.0.1 \
  --dns "10.0.0.254"
```

### 场景 4：自动执行（无需确认）

```bash
sudo bash set-static-ip.sh \
  --interface eth0 \
  --ip 192.168.1.100 \
  --netmask 24 \
  --gateway 192.168.1.1 \
  --yes
```

## 🔍 常用命令

```bash
# 查看所有网卡
ip link show

# 查看 IP 配置
ip addr show

# 查看网关
ip route show

# 查看 DNS
cat /etc/resolv.conf

# 验证 Netplan 配置
sudo netplan validate

# 应用配置
sudo netplan apply

# 查看配置文件
cat /etc/netplan/01-network-manager-all.yaml

# 查看 NetworkManager 状态
systemctl status NetworkManager

# 重启网络
sudo systemctl restart networking
```

## 🛠️ 手动配置（高级用户）

如果需要手动修改，可以直接编辑配置文件：

```bash
sudo nano /etc/netplan/01-network-manager-all.yaml
```

配置文件模板：

```yaml
network:
  version: 2
  renderer: NetworkManager
  ethernets:
    enp4s0f2np2:              # 替换为实际网卡名称
      dhcp4: no
      addresses: [10.189.131.205/24]  # IP/子网掩码
      routes:
        - to: default
          via: 10.189.130.1   # 网关地址
      nameservers:
        addresses: [8.8.8.8, 114.114.114.114]  # DNS
```

应用配置：

```bash
sudo netplan apply
```

## ⚠️ 常见问题

### Q: 如何查看我的网卡名称？

```bash
ip link show
# 或
ifconfig -a
```

### Q: 如何找到我的网关？

```bash
# 查看当前路由
ip route show

# 查看默认网关
ip route show | grep default
```

### Q: 如何恢复 DHCP？

脚本会自动备份原配置到 `/etc/netplan/01-network-manager-all.yaml.backup`

恢复方法：

```bash
sudo cp /etc/netplan/01-network-manager-all.yaml.backup \
       /etc/netplan/01-network-manager-all.yaml
sudo netplan apply
```

或手动编辑配置文件，改为 `dhcp4: yes`。

### Q: 配置后无法访问网络？

检查以下几点：

1. **检查 IP 地址是否与网络段匹配**
   ```bash
   ip addr show
   ```

2. **检查网关是否正确**
   ```bash
   ip route show
   ```

3. **尝试 ping 网关**
   ```bash
   ping 10.189.130.1
   ```

4. **检查是否有 IP 冲突**
   ```bash
   ping 10.189.131.205
   ```

5. **查看详细错误**
   ```bash
   sudo netplan apply --debug
   ```

### Q: DNS 无法解析？

```bash
# 检查 DNS 配置
cat /etc/resolv.conf

# 手动测试 DNS
nslookup google.com 8.8.8.8
dig @8.8.8.8 google.com

# 重启 NetworkManager
sudo systemctl restart NetworkManager
```

## 📊 子网掩码速查表

| CIDR | 掩码 | 主机数 |
|-----|-----|-------|
| /24 | 255.255.255.0 | 254 |
| /25 | 255.255.255.128 | 126 |
| /26 | 255.255.255.192 | 62 |
| /27 | 255.255.255.224 | 30 |
| /16 | 255.255.0.0 | 65534 |
| /8 | 255.0.0.0 | 16777214 |

## 🌐 DNS 推荐

| 服务商 | 主 DNS | 副 DNS |
|------|-------|-------|
| Google | 8.8.8.8 | 8.8.4.4 |
| Cloudflare | 1.1.1.1 | 1.0.0.1 |
| Aliyun | 223.5.5.5 | 223.6.6.6 |
| OpenDNS | 208.67.222.222 | 208.67.220.220 |
| Quad9 | 9.9.9.9 | 149.112.112.112 |

## 🔐 安全建议

- ✅ 在修改前备份原配置
- ✅ 在远程服务器上修改时，确保有物理/控制台访问
- ✅ 在生产环境前进行测试
- ✅ 保持配置文件权限安全（600）
- ✅ 使用可靠的 DNS 服务器

## 📞 获取帮助

```bash
# 查看脚本帮助
sudo bash set-static-ip.sh --help

# 查看快速参考
bash QUICK_REFERENCE.sh

# 阅读完整指南
# 用浏览器打开 how-to-set-static-ip.html
```

## 🔄 更新和维护

脚本支持所有 Ubuntu 20.04+ 版本（使用 Netplan）。

如需再次修改配置：
1. 修改参数后再次运行脚本
2. 或手动编辑 `/etc/netplan/01-network-manager-all.yaml`
3. 运行 `sudo netplan apply`

## 📝 配置文件位置

- **配置文件**：`/etc/netplan/01-network-manager-all.yaml`
- **备份文件**：`/etc/netplan/01-network-manager-all.yaml.backup`

## ✨ 下次快速使用

下次需要配置静态 IP 时，直接使用这些脚本和文档：

1. **快速配置**：
   ```bash
   sudo bash set-static-ip.sh --interface eth0 --ip 192.168.1.100 --netmask 24 --gateway 192.168.1.1
   ```

2. **查看参考**：
   ```bash
   bash QUICK_REFERENCE.sh
   ```

3. **阅读完整指南**：
   打开 `how-to-set-static-ip.html`

---

**祝您使用愉快！** 🎉

如有问题，请查看完整指南或运行 `sudo bash set-static-ip.sh --help`
