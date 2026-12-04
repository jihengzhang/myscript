#!/bin/bash
echo "警告：此演示包含过时和不安全的配置，已停用；请查看 README.md。" >&2
exit 1

#################################################################################
# 演示脚本：如何使用 set-static-ip.sh
# 此脚本展示各种使用场景
#################################################################################

echo ""
echo "╔════════════════════════════════════════════════════════════════╗"
echo "║   Ubuntu 静态 IP 配置脚本 - 使用演示                           ║"
echo "╚════════════════════════════════════════════════════════════════╝"
echo ""

echo "📋 本演示包含的文件："
echo "   1. set-static-ip.sh           - 自动化配置脚本（主工具）"
echo "   2. how-to-set-static-ip.html  - 完整图形化指南"
echo "   3. QUICK_REFERENCE.sh         - 快速命令参考"
echo "   4. README.md                  - 详细说明文档"
echo "   5. DEMO.sh                    - 本演示脚本"
echo ""

echo "═══════════════════════════════════════════════════════════════"
echo ""

# 演示 1：显示脚本帮助
echo "【演示 1】查看脚本帮助信息"
echo "─────────────────────────────────────"
echo "命令："
echo "  sudo bash set-static-ip.sh --help"
echo ""
echo "按 Enter 继续..."
read

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""

# 演示 2：当前系统配置命令
echo "【演示 2】为当前系统配置静态 IP（实际场景）"
echo "─────────────────────────────────────"
echo "网络信息："
echo "  IP 地址：10.189.131.205/24"
echo "  网关：10.189.130.1"
echo "  DNS：8.8.8.8, 114.114.114.114"
echo ""
echo "命令："
cat << 'EOF'
sudo bash set-static-ip.sh \
  --interface enp4s0f2np2 \
  --ip 10.189.131.205 \
  --netmask 24 \
  --gateway 10.189.130.1 \
  --dns "8.8.8.8 114.114.114.114"
EOF
echo ""
echo "说明：这个命令会："
echo "  ✓ 验证网卡 enp4s0f2np2 是否存在"
echo "  ✓ 生成 Netplan 配置文件"
echo "  ✓ 验证配置文件语法"
echo "  ✓ 应用配置"
echo "  ✓ 验证是否生效"
echo ""
echo "按 Enter 继续..."
read

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""

# 演示 3：常见场景
echo "【演示 3】其他常见场景"
echo "─────────────────────────────────────"
echo ""
echo "🏠 场景 A：家庭网络"
cat << 'EOF'
sudo bash set-static-ip.sh \
  --interface eth0 \
  --ip 192.168.1.100 \
  --netmask 24 \
  --gateway 192.168.1.1
EOF
echo ""

echo "🏢 场景 B：公司网络"
cat << 'EOF'
sudo bash set-static-ip.sh \
  --interface enp4s0f2np2 \
  --ip 10.0.0.50 \
  --netmask 24 \
  --gateway 10.0.0.1 \
  --dns "10.0.0.254"
EOF
echo ""

echo "⚡ 场景 C：自动执行（无需确认）"
cat << 'EOF'
sudo bash set-static-ip.sh \
  --interface eth0 \
  --ip 192.168.1.100 \
  --netmask 24 \
  --gateway 192.168.1.1 \
  --yes
EOF
echo ""

echo "🌐 场景 D：多 DNS 配置"
cat << 'EOF'
sudo bash set-static-ip.sh \
  --interface eth0 \
  --ip 10.0.0.100 \
  --netmask 24 \
  --gateway 10.0.0.1 \
  --dns "8.8.8.8 1.1.1.1 114.114.114.114"
EOF
echo ""

echo "按 Enter 继续..."
read

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""

# 演示 4：常用命令
echo "【演示 4】常用管理命令"
echo "─────────────────────────────────────"
echo ""
echo "查看网卡列表："
echo "  $ ip link show"
echo ""

echo "查看 IP 配置："
echo "  $ ip addr show"
echo ""

echo "查看网关/路由："
echo "  $ ip route show"
echo ""

echo "查看 DNS 配置："
echo "  $ cat /etc/resolv.conf"
echo ""

echo "验证配置文件："
echo "  $ sudo netplan validate"
echo ""

echo "查看配置文件内容："
echo "  $ cat /etc/netplan/01-network-manager-all.yaml"
echo ""

echo "重新应用配置："
echo "  $ sudo netplan apply"
echo ""

echo "重启网络服务："
echo "  $ sudo systemctl restart networking"
echo ""

echo "按 Enter 继续..."
read

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""

# 演示 5：恢复原配置
echo "【演示 5】恢复原配置"
echo "─────────────────────────────────────"
echo ""
echo "脚本会自动备份原配置。恢复方法："
echo ""
cat << 'EOF'
# 检查备份文件是否存在
ls -l /etc/netplan/01-network-manager-all.yaml.backup

# 恢复备份
sudo cp /etc/netplan/01-network-manager-all.yaml.backup \
       /etc/netplan/01-network-manager-all.yaml

# 应用配置
sudo netplan apply
EOF
echo ""

echo "按 Enter 继续..."
read

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""

# 演示 6：手动修改配置
echo "【演示 6】手动修改配置（高级用户）"
echo "─────────────────────────────────────"
echo ""
echo "如果需要更复杂的配置，可以手动编辑配置文件："
echo ""
echo "  $ sudo nano /etc/netplan/01-network-manager-all.yaml"
echo ""
echo "配置文件示例（单网卡）："
cat << 'EOF'
network:
  version: 2
  renderer: NetworkManager
  ethernets:
    enp4s0f2np2:
      dhcp4: no
      addresses: [10.189.131.205/24]
      routes:
        - to: default
          via: 10.189.130.1
      nameservers:
        addresses: [8.8.8.8, 114.114.114.114]
EOF
echo ""

echo "配置文件示例（多网卡）："
cat << 'EOF'
network:
  version: 2
  renderer: NetworkManager
  ethernets:
    eth0:
      dhcp4: no
      addresses: [192.168.1.100/24]
      routes:
        - to: default
          via: 192.168.1.1
    eth1:
      dhcp4: no
      addresses: [10.0.0.100/24]
      routes:
        - to: default
          via: 10.0.0.1
EOF
echo ""

echo "保存后运行："
echo "  $ sudo netplan validate     # 验证语法"
echo "  $ sudo netplan apply        # 应用配置"
echo ""

echo "按 Enter 继续..."
read

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""

# 演示 7：故障排查
echo "【演示 7】故障排查"
echo "─────────────────────────────────────"
echo ""
echo "如果配置后无法访问网络，请按以下步骤排查："
echo ""

echo "1️⃣  检查配置语法："
echo "   $ sudo netplan validate"
echo ""

echo "2️⃣  查看详细错误信息："
echo "   $ sudo netplan apply --debug"
echo ""

echo "3️⃣  检查 IP 地址是否设置正确："
echo "   $ ip addr show eth0"
echo ""

echo "4️⃣  检查网关是否正确："
echo "   $ ip route show"
echo ""

echo "5️⃣  测试网络连接："
echo "   $ ping 8.8.8.8"
echo ""

echo "6️⃣  检查是否有 IP 冲突："
echo "   $ ping 10.189.131.205"
echo ""

echo "7️⃣  查看 NetworkManager 状态："
echo "   $ systemctl status NetworkManager"
echo ""

echo "8️⃣  重启网络服务："
echo "   $ sudo systemctl restart networking"
echo ""

echo "按 Enter 继续..."
read

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""

# 总结
echo "【总结】"
echo "─────────────────────────────────────"
echo ""
echo "✅ 快速配置："
echo "   sudo bash set-static-ip.sh --interface <name> --ip <ip> \\";
echo "     --netmask <bits> --gateway <gw> [--dns <dns>]"
echo ""
echo "📖 查看完整指南："
echo "   用浏览器打开 how-to-set-static-ip.html"
echo ""
echo "📝 快速参考："
echo "   bash QUICK_REFERENCE.sh"
echo ""
echo "❓ 获取帮助："
echo "   sudo bash set-static-ip.sh --help"
echo ""
echo "🔧 下次直接使用这些工具就可以快速配置静态 IP 了！"
echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""
echo "🎉 演示完成！祝您使用愉快！"
echo ""
