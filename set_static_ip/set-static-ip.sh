#!/bin/bash

echo "错误：旧版脚本可能覆盖网络配置，已停用；请勿用于 Ubuntu 或 SUSE。" >&2
echo "请先查看本目录 README.md 中的配置和恢复说明。" >&2
exit 1

#################################################################################
# Ubuntu 静态 IP 配置脚本
# 用途：自动配置 Ubuntu 系统的静态 IP 地址（使用 Netplan）
# 兼容版本：Ubuntu 20.04+ (Netplan)
# 使用示例：
#   sudo bash set-static-ip.sh \
#     --interface enp4s0f2np2 \
#     --ip 10.189.131.205 \
#     --netmask 24 \
#     --gateway 10.189.130.1 \
#     --dns "8.8.8.8 114.114.114.114"
#################################################################################

set -e

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 配置文件路径
NETPLAN_DIR="/etc/netplan"
CONFIG_FILE="$NETPLAN_DIR/01-network-manager-all.yaml"
BACKUP_FILE="$NETPLAN_DIR/01-network-manager-all.yaml.backup"

# 参数
INTERFACE=""
IP_ADDRESS=""
NETMASK=""
GATEWAY=""
DNS_SERVERS=""
SKIP_CONFIRM=false

#################################################################################
# 函数定义
#################################################################################

print_help() {
    cat << EOF
${BLUE}Ubuntu 静态 IP 配置脚本${NC}

用法：sudo bash set-static-ip.sh [选项]

必需参数：
  --interface <name>      网卡名称 (例如: enp4s0f2np2, eth0)
  --ip <address>          IP 地址 (例如: 10.189.131.205)
  --netmask <bits>        子网掩码位数 (例如: 24, 25, 16)
  --gateway <address>     网关地址 (例如: 10.189.130.1)

可选参数：
  --dns <servers>         DNS 服务器，空格分隔 (例如: "8.8.8.8 114.114.114.114")
  --yes                   跳过确认提示
  --help                  显示此帮助信息

示例：
  sudo bash set-static-ip.sh \\
    --interface enp4s0f2np2 \\
    --ip 10.189.131.205 \\
    --netmask 24 \\
    --gateway 10.189.130.1 \\
    --dns "8.8.8.8 114.114.114.114"

  sudo bash set-static-ip.sh \\
    --interface eth0 \\
    --ip 192.168.1.100 \\
    --netmask 24 \\
    --gateway 192.168.1.1 \\
    --yes
EOF
}

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[✓]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[!]${NC} $1"
}

log_error() {
    echo -e "${RED}[✗]${NC} $1"
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "此脚本需要 root 权限"
        log_info "请使用 'sudo bash set-static-ip.sh' 运行"
        exit 1
    fi
}

parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            --interface)
                INTERFACE="$2"
                shift 2
                ;;
            --ip)
                IP_ADDRESS="$2"
                shift 2
                ;;
            --netmask)
                NETMASK="$2"
                shift 2
                ;;
            --gateway)
                GATEWAY="$2"
                shift 2
                ;;
            --dns)
                DNS_SERVERS="$2"
                shift 2
                ;;
            --yes)
                SKIP_CONFIRM=true
                shift
                ;;
            --help)
                print_help
                exit 0
                ;;
            *)
                log_error "未知参数: $1"
                print_help
                exit 1
                ;;
        esac
    done
}

validate_arguments() {
    local valid=true

    if [[ -z "$INTERFACE" ]]; then
        log_error "缺少必需参数: --interface"
        valid=false
    fi

    if [[ -z "$IP_ADDRESS" ]]; then
        log_error "缺少必需参数: --ip"
        valid=false
    fi

    if [[ -z "$NETMASK" ]]; then
        log_error "缺少必需参数: --netmask"
        valid=false
    fi

    if [[ -z "$GATEWAY" ]]; then
        log_error "缺少必需参数: --gateway"
        valid=false
    fi

    if ! [[ "$NETMASK" =~ ^[0-9]+$ ]] || (( NETMASK < 1 || NETMASK > 32 )); then
        log_error "子网掩码必须在 1-32 之间: $NETMASK"
        valid=false
    fi

    if ! validate_ip "$IP_ADDRESS"; then
        log_error "无效的 IP 地址: $IP_ADDRESS"
        valid=false
    fi

    if ! validate_ip "$GATEWAY"; then
        log_error "无效的网关地址: $GATEWAY"
        valid=false
    fi

    if [[ -n "$DNS_SERVERS" ]]; then
        for dns in $DNS_SERVERS; do
            if ! validate_ip "$dns"; then
                log_error "无效的 DNS 地址: $dns"
                valid=false
            fi
        done
    fi

    if [[ "$valid" == false ]]; then
        exit 1
    fi
}

validate_ip() {
    local ip=$1
    local valid_ip_regex="^([0-9]{1,3}\.){3}[0-9]{1,3}$"
    
    if ! [[ $ip =~ $valid_ip_regex ]]; then
        return 1
    fi

    # 检查每个八位组是否在 0-255 范围内
    local IFS='.'
    read -ra OCTETS <<< "$ip"
    for octet in "${OCTETS[@]}"; do
        if (( octet > 255 )); then
            return 1
        fi
    done

    return 0
}

check_interface_exists() {
    log_info "检查网卡 '$INTERFACE' 是否存在..."
    
    if ! ip link show "$INTERFACE" > /dev/null 2>&1; then
        log_error "网卡不存在: $INTERFACE"
        log_info "可用的网卡列表："
        ip link show | grep "^[0-9]" | awk '{print "  " $2}' | sed 's/:$//'
        exit 1
    fi
    
    log_success "网卡 '$INTERFACE' 存在"
}

generate_config() {
    log_info "生成 Netplan 配置..."

    local dns_config=""
    if [[ -n "$DNS_SERVERS" ]]; then
        dns_config="      nameservers:"
        dns_config+=$'\n'"        addresses: ["
        local first=true
        for dns in $DNS_SERVERS; do
            if [[ "$first" == true ]]; then
                dns_config+="$dns"
                first=false
            else
                dns_config+=", $dns"
            fi
        done
        dns_config+="]"
    fi

    cat > "$CONFIG_FILE" << EOF
network:
  version: 2
  renderer: NetworkManager
  ethernets:
    $INTERFACE:
      dhcp4: no
      addresses: [$IP_ADDRESS/$NETMASK]
      routes:
        - to: default
          via: $GATEWAY
$dns_config
EOF

    log_success "配置文件已生成"
}

validate_config() {
    log_info "验证配置文件语法..."
    
    if ! netplan validate > /dev/null 2>&1; then
        log_error "配置文件验证失败"
        netplan validate
        exit 1
    fi
    
    log_success "配置文件验证通过"
}

show_config() {
    log_info "配置内容预览："
    echo ""
    cat "$CONFIG_FILE"
    echo ""
}

confirm_changes() {
    if [[ "$SKIP_CONFIRM" == true ]]; then
        return 0
    fi

    echo ""
    log_warning "即将应用以下网络配置："
    echo "  网卡：$INTERFACE"
    echo "  IP 地址：$IP_ADDRESS/$NETMASK"
    echo "  网关：$GATEWAY"
    if [[ -n "$DNS_SERVERS" ]]; then
        echo "  DNS：$DNS_SERVERS"
    fi
    echo ""
    
    read -p "是否继续? (y/n) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        log_info "已取消操作"
        exit 0
    fi
}

backup_config() {
    if [[ -f "$CONFIG_FILE" ]]; then
        log_info "备份原配置文件..."
        cp "$CONFIG_FILE" "$BACKUP_FILE"
        log_success "备份已保存到: $BACKUP_FILE"
    fi
}

apply_config() {
    log_info "应用配置..."
    
    if ! netplan apply; then
        log_error "配置应用失败"
        log_warning "恢复原配置..."
        if [[ -f "$BACKUP_FILE" ]]; then
            cp "$BACKUP_FILE" "$CONFIG_FILE"
            netplan apply
        fi
        exit 1
    fi
    
    log_success "配置已应用"
}

verify_config() {
    log_info "验证配置是否生效..."
    sleep 2
    
    local ip_output=$(ip addr show "$INTERFACE" 2>/dev/null | grep "inet " | awk '{print $2}')
    
    if [[ $ip_output == "$IP_ADDRESS/$NETMASK" ]]; then
        log_success "IP 地址配置正确: $ip_output"
    else
        log_warning "IP 地址不匹配"
        log_info "期望: $IP_ADDRESS/$NETMASK"
        log_info "实际: $ip_output"
    fi

    # 检查网关
    local gateway_output=$(ip route show | grep "default via" | grep "$INTERFACE" | awk '{print $3}')
    if [[ $gateway_output == "$GATEWAY" ]]; then
        log_success "网关配置正确: $gateway_output"
    else
        log_warning "网关配置可能不匹配"
        log_info "期望: $GATEWAY"
        log_info "实际: $gateway_output"
    fi

    # 显示完整的网络配置
    log_info "网络配置详情："
    ip addr show "$INTERFACE"
}

show_summary() {
    echo ""
    echo -e "${GREEN}========================================${NC}"
    echo -e "${GREEN}✓ 静态 IP 配置完成！${NC}"
    echo -e "${GREEN}========================================${NC}"
    echo ""
    echo "配置参数："
    echo "  网卡：$INTERFACE"
    echo "  IP 地址：$IP_ADDRESS/$NETMASK"
    echo "  网关：$GATEWAY"
    if [[ -n "$DNS_SERVERS" ]]; then
        echo "  DNS：$DNS_SERVERS"
    fi
    echo ""
    echo "配置文件：$CONFIG_FILE"
    echo "备份文件：$BACKUP_FILE"
    echo ""
    echo "常用命令："
    echo "  查看配置：cat $CONFIG_FILE"
    echo "  验证配置：sudo netplan validate"
    echo "  重新应用：sudo netplan apply"
    echo "  查看状态：ip addr show $INTERFACE"
    echo ""
}

#################################################################################
# 主程序
#################################################################################

main() {
    echo -e "${BLUE}╔════════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║   Ubuntu 静态 IP 配置脚本                  ║${NC}"
    echo -e "${BLUE}╚════════════════════════════════════════════╝${NC}"
    echo ""

    # 检查权限
    check_root

    # 解析参数
    parse_arguments "$@"

    # 验证参数
    validate_arguments

    # 检查网卡
    check_interface_exists

    # 生成配置
    generate_config

    # 验证配置
    validate_config

    # 显示配置预览
    show_config

    # 确认修改
    confirm_changes

    # 备份原配置
    backup_config

    # 应用配置
    apply_config

    # 验证配置
    verify_config

    # 显示总结
    show_summary
}

# 运行主程序
main "$@"
