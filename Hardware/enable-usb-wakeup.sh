#!/bin/bash
# USB 唤醒配置脚本
# 用于启用 USB 鼠标和键盘的系统唤醒功能

echo "正在配置 USB 设备唤醒功能..."

# 启用所有 USB 控制器的唤醒
for usb in /sys/bus/usb/devices/usb*; do
    device=$(basename $usb)
    echo "启用 $device 唤醒功能"
    echo enabled | sudo tee $usb/power/wakeup > /dev/null
done

# 启用所有已连接 USB 设备的唤醒
for device in /sys/bus/usb/devices/*/power/wakeup; do
    current_status=$(cat $device 2>/dev/null)
    if [ "$current_status" = "disabled" ]; then
        device_name=$(dirname $device | xargs basename)
        echo "启用 $device_name 唤醒功能"
        echo enabled | sudo tee $device > /dev/null
    fi
done

echo ""
echo "当前 USB 唤醒状态:"
echo "=================="
for device in /sys/bus/usb/devices/*/power/wakeup; do
    device_name=$(dirname $device | xargs basename)
    status=$(cat $device 2>/dev/null)
    echo "$device_name: $status"
done

echo ""
echo "USB 唤醒已配置完成！"
echo "注意: 这些设置在重启后会失效,需要创建系统服务来自动启用"
