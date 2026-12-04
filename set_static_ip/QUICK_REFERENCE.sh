#!/bin/bash
echo "警告：以下为过时的参考信息，旧脚本已停用；请查看 README.md 顶部说明。" >&2
exit 1

# ============================================================================
# 快速参考：Ubuntu 静态 IP 配置
# ============================================================================
# 此文件包含常用命令和快速配置示例

echo "=====================================================";
echo "Ubuntu 静态 IP 配置快速参考";
echo "=====================================================";
echo "";

# 场景 1：当前机器的配置（实际执行的命令）
echo "【场景 1】当前系统 (10.189.131.205/24)";
echo "-----";
echo "$ sudo bash set-static-ip.sh \\";
echo "    --interface enp4s0f2np2 \\";
echo "    --ip 10.189.131.205 \\";
echo "    --netmask 24 \\";
echo "    --gateway 10.189.130.1 \\";
echo "    --dns \"8.8.8.8 114.114.114.114\"";
echo "";

# 场景 2：常见家庭网络配置
echo "【场景 2】家庭网络 (192.168.x.x)";
echo "-----";
echo "$ sudo bash set-static-ip.sh \\";
echo "    --interface eth0 \\";
echo "    --ip 192.168.1.100 \\";
echo "    --netmask 24 \\";
echo "    --gateway 192.168.1.1 \\";
echo "    --dns \"8.8.8.8 1.1.1.1\"";
echo "";

# 场景 3：公司网络配置
echo "【场景 3】公司网络 (10.x.x.x)";
echo "-----";
echo "$ sudo bash set-static-ip.sh \\";
echo "    --interface enp4s0f2np2 \\";
echo "    --ip 10.0.0.50 \\";
echo "    --netmask 24 \\";
echo "    --gateway 10.0.0.1 \\";
echo "    --dns \"10.0.0.254 8.8.8.8\"";
echo "";

# 场景 4：跳过确认
echo "【场景 4】跳过确认提示（自动执行）";
echo "-----";
echo "$ sudo bash set-static-ip.sh \\";
echo "    --interface eth0 \\";
echo "    --ip 192.168.1.100 \\";
echo "    --netmask 24 \\";
echo "    --gateway 192.168.1.1 \\";
echo "    --yes";
echo "";

# 常用命令
echo "【常用命令】";
echo "-----";
echo "查看网卡列表:         ip link show";
echo "查看 IP 配置:         ip addr show";
echo "查看路由表:          ip route show";
echo "查看 DNS 配置:        cat /etc/resolv.conf";
echo "验证 Netplan 配置:    sudo netplan validate";
echo "查看配置文件:        cat /etc/netplan/01-network-manager-all.yaml";
echo "重新应用配置:        sudo netplan apply";
echo "重启网络服务:        sudo systemctl restart networking";
echo "查看 NetworkManager:  systemctl status NetworkManager";
echo "";

# 恢复原配置
echo "【恢复原配置】";
echo "-----";
echo "if [ -f /etc/netplan/01-network-manager-all.yaml.backup ]; then";
echo "  sudo cp /etc/netplan/01-network-manager-all.yaml.backup \\";
echo "         /etc/netplan/01-network-manager-all.yaml";
echo "  sudo netplan apply";
echo "fi";
echo "";

# 多网卡配置示例
echo "【多网卡配置】";
echo "-----";
echo "cat > /tmp/netplan-multi.yaml << 'EOF'";
echo "network:";
echo "  version: 2";
echo "  renderer: NetworkManager";
echo "  ethernets:";
echo "    eth0:";
echo "      dhcp4: no";
echo "      addresses: [192.168.1.100/24]";
echo "      routes:";
echo "        - to: default";
echo "          via: 192.168.1.1";
echo "    eth1:";
echo "      dhcp4: no";
echo "      addresses: [10.0.0.100/24]";
echo "      routes:";
echo "        - to: default";
echo "          via: 10.0.0.1";
echo "EOF";
echo "sudo cp /tmp/netplan-multi.yaml /etc/netplan/01-network-manager-all.yaml";
echo "sudo netplan apply";
echo "";

# 参数说明
echo "【参数说明】";
echo "-----";
echo "--interface    网卡名称（必需）";
echo "--ip           IP 地址（必需）";
echo "--netmask      子网掩码位数，如 24（必需）";
echo "--gateway      网关地址（必需）";
echo "--dns          DNS 服务器，空格分隔（可选）";
echo "--yes          跳过确认提示（可选）";
echo "--help         显示帮助信息";
echo "";

# 子网掩码速查
echo "【子网掩码速查】";
echo "-----";
echo "CIDR    掩码              主机数";
echo "/24     255.255.255.0       254";
echo "/25     255.255.255.128     126";
echo "/26     255.255.255.192      62";
echo "/16     255.255.0.0       65534";
echo "/8      255.0.0.0      16777214";
echo "";

# DNS 推荐
echo "【DNS 推荐】";
echo "-----";
echo "Google:        8.8.8.8, 8.8.4.4";
echo "Cloudflare:    1.1.1.1, 1.0.0.1";
echo "Aliyun:        223.5.5.5, 223.6.6.6";
echo "OpenDNS:       208.67.222.222, 208.67.220.220";
echo "Quad9:         9.9.9.9, 149.112.112.112";
echo "";

echo "=====================================================";
echo "更多信息请查看 how-to-set-static-ip.html";
echo "=====================================================";
