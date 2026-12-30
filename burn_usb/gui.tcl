# IMG 烧录工具界面；设备检查和写盘由同目录的 img-writer.sh 完成。
package require Tk

encoding system utf-8
# 选文件时并不写盘（读取前另有确认），把文件框的“Save”改为“Select”，避免误以为会覆盖。
namespace eval ::tk { ::msgcat::mcset [::msgcat::mclocale] "&Save" "&Select" }
set backend [file join [file dirname [file normalize [info script]]] img-writer.sh]
set toolDir [file dirname $backend]
set gluDir [file join $toolDir GLU_DCU_OS]
if {![file isdirectory $gluDir]} { set gluDir [file normalize [file join $toolDir .. GLU_DCU_OS]] }
set installerBuilder [file join $gluDir EFI build-install-image.sh]
set installerOutput ""

set mode disk
set imagePath ""
set disks {}
set parts {}
set partTarget ""
set gap {}
set selectNew ""
set imageKind ""
set imageParts {}
set imageSize 0
set imagePart ""
set startup 1
set configHome [file join [file normalize ~] .config]
if {[info exists env(XDG_CONFIG_HOME)] && $env(XDG_CONFIG_HOME) ne ""} { set configHome $env(XDG_CONFIG_HOME) }
set lastImageFile [file join $configHome img-writer last-image]
set lastSaveFile [file join $configHome img-writer last-save-dir]
set busy 0
set lastNotes ""
set statusText "就绪"
set percent 0

wm title . "IMG 烧录工具"
wm resizable . 0 0
ttk::style theme use clam

# 下拉按钮（文件框的目录、类型）改为松开鼠标后才弹出。Tk 默认按下即弹出，菜单盖在按钮上，
# 同一次松开常会直接选中当前项，菜单随即关闭。
if {[tk windowingsystem] eq "x11"} {
    bind TMenubutton <Button-1> { %W instate !disabled {%W state pressed} }
    bind TMenubutton <B1-Leave> {}
    bind TMenubutton <ButtonRelease-1> {
        %W state !pressed
        if {[winfo containing %X %Y] eq "%W"} { ttk::menubutton::Popdown %W }
    }
}

ttk::frame .f -padding 14
grid .f -sticky nsew

ttk::button .f.about -text "关于" -command showAbout
ttk::label .f.deviceLabel -text "设备（U 盘）"
ttk::combobox .f.device -state readonly -width 62
ttk::button .f.refresh -text "刷新" -command refresh
ttk::label .f.info -foreground #555 -wraplength 600 -justify left
canvas .f.map -width 620 -height 92 -highlightthickness 0 -background white
ttk::frame .f.details
ttk::frame .f.volume
ttk::button .f.volume.mount -text "▶ 挂载" -command {volumeAction mount}
ttk::button .f.volume.unmount -text "■ 卸载" -command {volumeAction unmount}
ttk::button .f.volume.create -text "✚ 新建分区…" -command createPartitions
ttk::button .f.volume.delete -text "✖ 删除分区" -command deletePartitions
pack .f.volume.mount .f.volume.unmount .f.volume.create .f.volume.delete -side top -fill x -pady {0 6}

ttk::label .f.imageLabel -text "镜像文件（.img）：烧录的来源，或读取的保存位置"
ttk::entry .f.image -state readonly -textvariable imagePath -width 64
ttk::button .f.choose -text "选择…" -command chooseImage
ttk::label .f.imageInfo -foreground #555 -wraplength 600 -justify left
canvas .f.imageMap -width 620 -height 72 -highlightthickness 0 -background white
ttk::frame .f.imageDetails

ttk::label .f.modeLabel -text "读写范围"
ttk::frame .f.mode
ttk::radiobutton .f.mode.disk -text "整盘（启动盘用这个）" -variable mode -value disk -command showSelection
ttk::radiobutton .f.mode.partition -text "分区（分区图中点选，Ctrl+单击多选）" -variable mode -value partition -command showSelection
pack .f.mode.disk .f.mode.partition -side left -padx {0 16}
set trim 1
ttk::checkbutton .f.trim -text "读取整盘时去掉末尾空闲空间（只读到最后一个分区）" -variable trim

ttk::separator .f.separator
ttk::label .f.status -textvariable statusText
ttk::progressbar .f.progress -maximum 100 -variable percent
text .f.log -height 5 -width 76 -wrap word -state disabled -relief solid -borderwidth 1

ttk::frame .f.buttons
ttk::button .f.buttons.build -text "构建 GLU 安装镜像…" -command buildInstaller
ttk::button .f.buttons.read -text "读取" -command startRead
ttk::button .f.buttons.start -text "烧录" -command start
ttk::button .f.buttons.close -text "关闭" -command closeWindow
pack .f.buttons.close .f.buttons.start .f.buttons.read -side right -padx {8 0}
pack .f.buttons.build -side left

grid .f.deviceLabel -row 0 -column 0 -sticky w
grid .f.about -row 0 -column 1 -sticky ew -padx {8 0} -pady {0 6}
grid .f.device -row 1 -column 0 -sticky ew
grid .f.refresh -row 1 -column 1 -sticky ew -padx {8 0}
grid .f.info -row 2 -column 0 -columnspan 2 -sticky w -pady {4 6}
grid .f.map -row 3 -column 0 -columnspan 2 -sticky ew
grid .f.details -row 4 -column 0 -sticky w -pady {6 10}
grid .f.volume -row 4 -column 1 -sticky new -padx {8 0} -pady {6 0}
grid .f.imageLabel -row 5 -column 0 -columnspan 2 -sticky w
grid .f.image -row 6 -column 0 -sticky ew
grid .f.choose -row 6 -column 1 -sticky ew -padx {8 0}
grid .f.imageInfo -row 7 -column 0 -columnspan 2 -sticky w -pady {6 4}
grid .f.imageMap -row 8 -column 0 -columnspan 2 -sticky ew
grid .f.imageDetails -row 9 -column 0 -columnspan 2 -sticky w -pady {6 0}
grid remove .f.imageInfo .f.imageMap .f.imageDetails
grid .f.modeLabel -row 10 -column 0 -columnspan 2 -sticky w -pady {10 0}
grid .f.mode -row 11 -column 0 -columnspan 2 -sticky w
grid .f.trim -row 12 -column 0 -columnspan 2 -sticky w -pady {4 0}
grid .f.separator -row 13 -column 0 -columnspan 2 -sticky ew -pady 12
grid .f.status -row 14 -column 0 -columnspan 2 -sticky w
grid .f.progress -row 15 -column 0 -columnspan 2 -sticky ew -pady {4 8}
grid .f.log -row 16 -column 0 -columnspan 2 -sticky ew
grid .f.buttons -row 17 -column 0 -columnspan 2 -sticky e -pady {12 0}

# 镜像分区信息：三行两列。
for {set cell 0} {$cell < 6} {incr cell} {
    ttk::label .f.imageDetails.name$cell -foreground #777 -width 8 -anchor e
    entry .f.imageDetails.value$cell -width 30 -relief flat -borderwidth 0 -highlightthickness 0 \
        -readonlybackground [ttk::style lookup TFrame -background] -state readonly
    set column [expr {$cell % 2 * 2}]
    grid .f.imageDetails.name$cell -row [expr {$cell / 2}] -column $column -sticky e -padx {0 10}
    grid .f.imageDetails.value$cell -row [expr {$cell / 2}] -column [expr {$column + 1}] -sticky w
}

# 固定六行“名称：值”，值用只读输入框，便于复制 UUID 等内容。
for {set row 0} {$row < 6} {incr row} {
    ttk::label .f.details.name$row -foreground #777 -width 10 -anchor e
    entry .f.details.value$row -width 56 -relief flat -borderwidth 0 -highlightthickness 0 \
        -readonlybackground [ttk::style lookup TFrame -background] -state readonly
    grid .f.details.name$row -row $row -column 0 -sticky e -padx {0 10}
    grid .f.details.value$row -row $row -column 1 -sticky w
}

proc logLine {line} {
    .f.log configure -state normal
    .f.log insert end "$line\n"
    .f.log see end
    .f.log configure -state disabled
}

proc humanSize {bytes} {
    if {$bytes >= 1000000000} { return [format "%.1f GB" [expr {$bytes / 1e9}]] }
    return [format "%.1f MB" [expr {$bytes / 1e6}]]
}

proc selectedDisk {} {
    set index [.f.device current]
    if {$index < 0} { return {} }
    return [lindex $::disks $index]
}

proc diskPartitions {disk} {
    set result {}
    foreach item $::parts {
        if {$disk ne {} && [dict get $item disk] eq [dict get $disk target]} { lappend result $item }
    }
    return [lsort -command compareStart $result]
}

proc compareStart {a b} {
    set x [dict get $a startSector]
    set y [dict get $b startSector]
    return [expr {$x < $y ? -1 : ($x > $y ? 1 : 0)}]
}

# 当前读写目标：整盘模式为所选磁盘，分区模式为图中唯一点选的分区（多选时为空）。
proc selectedTarget {} {
    if {$::mode eq "disk"} { return [selectedDisk] }
    set items [selectedPartitions]
    if {[llength $items] == 1} { return [lindex $items 0] }
    return {}
}

proc selectedPartitions {} {
    set result {}
    foreach item [diskPartitions [selectedDisk]] {
        if {[dict get $item target] in $::partTarget} { lappend result $item }
    }
    return $result
}

# 单击只选这一个；按住 Ctrl 单击增减多选（从整盘模式点过来时只增加）。
proc choose {name value multi} {
    upvar #0 $name list
    set index [lsearch -exact $list $value]
    if {!$multi} {
        set list [list $value]
    } elseif {$index < 0} {
        lappend list $value
    } elseif {$::mode eq "partition"} {
        set list [lreplace $list $index $index]
    }
    set ::mode partition
    showSelection
}

proc selectPartition {target {multi 0}} {
    if {$::busy} return
    set ::gap {}
    choose partTarget $target $multi
}

proc selectGap {from to} {
    if {$::busy} return
    set disk [selectedDisk]
    set ::gap [list [dict get $disk target] [dict get $disk serial] $from $to]
    set ::partTarget {}
    set ::mode partition
    showSelection
}

# 按起始位置排列的分区和空闲区域：{起始字节 结束字节 分区}，空闲区域的分区为空。
proc diskSegments {disk} {
    set total [dict get $disk targetSize]
    set segments {}
    set end 0
    foreach item [diskPartitions $disk] {
        set begin [expr {[dict get $item startSector] * 512}]
        if {$begin - $end > 4194304} { lappend segments [list $end $begin {}] }
        set end [expr {$begin + [dict get $item targetSize]}]
        lappend segments [list $begin $end $item]
    }
    if {[llength $segments] == 0} {
        lappend segments [list 0 $total [expr {[dict get $disk fstype] ne "" ? $disk : {}}]]
    } elseif {$total - $end > 4194304} {
        lappend segments [list $end $total {}]
    }
    return $segments
}

# 当前点选且仍然存在的空闲区域 {起始字节 结束字节}。
proc selectedGap {} {
    set disk [selectedDisk]
    if {$::mode ne "partition" || $disk eq {} || [llength $::partTarget]} { return {} }
    lassign $::gap target serial from to
    if {$target ne [dict get $disk target] || $serial ne [dict get $disk serial]} { return {} }
    foreach segment [diskSegments $disk] {
        lassign $segment begin end item
        if {$item eq {} && $begin == $from && $end == $to} { return [list $from $to] }
    }
    return {}
}

proc partitionNumber {target} {
    regexp {(\d+)$} $target -> number
    return $number
}

proc targetNumbers {items} {
    set result {}
    foreach item $items { lappend result [partitionNumber [dict get $item target]] }
    return [lsort -integer $result]
}

# 多个分区按分区号对应；只选一个来源和一个目标时可任意指定。
# 返回 {来源分区 目标分区} 列表，不能配对时抛出说明。
proc writePairs {sources targets} {
    if {![llength $sources]} { error "请先在镜像分区图中点选要写入的分区。" }
    if {![llength $targets]} { error "请先在设备分区图中点选目标分区。" }
    if {[llength $sources] == 1 && [llength $targets] == 1} {
        return [list [list [lindex $sources 0] [lindex $targets 0]]]
    }
    set numbers {}
    foreach part $sources { lappend numbers [dict get $part number] }
    set numbers [lsort -integer $numbers]
    set wanted [targetNumbers $targets]
    if {$numbers ne $wanted} {
        error "多个分区按分区号对应，两边须选中相同的分区号。\n镜像选了分区 [join $numbers 、]，U 盘选了分区 [join $wanted 、]。"
    }
    set pairs {}
    foreach part $sources {
        foreach item $targets {
            if {[partitionNumber [dict get $item target]] == [dict get $part number]} {
                lappend pairs [list $part $item]
            }
        }
    }
    return $pairs
}

# 按容量比例画分区和空闲空间；每块保留最小宽度，避免小分区看不见。
proc drawMap {} {
    set map .f.map
    $map delete all
    set disk [selectedDisk]
    if {$disk eq {}} return
    set segments [diskSegments $disk]
    set gap [selectedGap]
    set width [winfo width $map]
    if {$width <= 1} { set width [$map cget -width] }
    set sizes {}
    foreach segment $segments { lappend sizes [expr {[lindex $segment 1] - [lindex $segment 0]}] }
    set edges [segmentEdges $width $sizes]
    set index 0
    foreach segment $segments size $sizes {
        lassign $segment from to item
        lassign [lrange $edges $index $index+1] x next
        set fill #f2f2f2
        set color #555555
        set lines [list "空闲空间" [humanSize $size]]
        if {$item eq {} && $gap eq [list $from $to]} {
            set fill #e95420
            set color white
        }
        if {$item ne {}} {
            set fill white
            set color black
            set name [dict get $item label]
            set type [expr {[dict get $item fstype] ne "" ? [dict get $item fstype] : "未知"}]
            set title [expr {[dict get $item target] eq [dict get $disk target] ?
                "整盘文件系统" : "分区 [partitionNumber [dict get $item target]]"}]
            set lines [list $title "[humanSize $size] $type"]
            if {$name ne ""} { set lines [linsert $lines 0 $name] }
            if {[dict get $item mounts] ne ""} { lappend lines "▶ 已挂载" }
            if {$::mode eq "partition" && [dict get $item target] in $::partTarget} {
                set fill #e95420
                set color white
            }
        }
        if {$::mode eq "disk"} { set fill #fbe3d9 }
        set tag segment$index
        $map create rectangle $x 1 $next 90 -fill $fill -outline #999999 -tags $tag
        $map create text [expr {($x + $next) / 2}] 45 -text [join $lines "\n"] -fill $color \
            -width [expr {$next - $x - 4}] -justify center -font TkSmallCaptionFont -tags $tag
        if {$item eq {}} {
            $map bind $tag <Button-1> [list selectGap $from $to]
        } elseif {[dict get $item target] ne [dict get $disk target]} {
            $map bind $tag <Button-1> [list selectPartition [dict get $item target]]
            $map bind $tag <Control-Button-1> [list selectPartition [dict get $item target] 1]
        }
        incr index
    }
    if {$::mode eq "disk"} {
        $map create rectangle 1 1 [expr {$width - 1}] 90 -outline #e95420 -width 3
    }
}

proc showDetails {} {
    set item [selectedTarget]
    set rows {}
    set many [expr {$::mode eq "partition" ? [selectedPartitions] : {}}]
    set gap [selectedGap]
    if {$gap ne {}} {
        lassign $gap from to
        set rows [list 已选 "空闲空间" 大小 "[humanSize [expr {$to - $from}]]（[expr {$to - $from}] 字节）"]
    } elseif {[llength $many] > 1} {
        set names {}
        set total 0
        set mounted {}
        foreach part $many {
            lappend names [dict get $part target]
            incr total [dict get $part targetSize]
            if {[dict get $part mounts] ne ""} { lappend mounted [dict get $part mounts] }
        }
        set rows [list 已选 "[llength $many] 个分区" 设备 [join $names 、] \
            合计大小 "[humanSize $total]（$total 字节）" \
            挂载 [expr {[llength $mounted] ? "已挂载于 [join $mounted {, }]" : "未挂载"}]]
    } elseif {$item ne {}} {
        set size [dict get $item targetSize]
        set sizeText "[humanSize $size]（$size 字节）"
        set mounts [dict get $item mounts]
        set mountText [expr {$mounts ne "" ? "已挂载于 $mounts" : "未挂载"}]
        set content [string trim "[dict get $item fstype] [dict get $item fsver]"]
        if {$::mode eq "disk"} {
            set table [dict get $item pttype]
            if {$table eq "dos"} { set table "MBR (Master Boot Record)" }
            if {$table eq "gpt"} { set table GPT }
            if {$table eq ""} { set table "无分区表" }
            if {$content ne ""} { set table "无分区表，整盘为 $content 文件系统" }
            set rows [list 设备 [dict get $item target] 型号 [dict get $item model] \
                序列号 [dict get $item serial] 大小 $sizeText 分区表 $table 挂载 $mountText]
        } else {
            if {$content eq ""} { set content "未识别" }
            set type [dict get $item parttypename]
            if {$type eq ""} { set type [dict get $item parttype] }
            set rows [list 设备 [dict get $item target] 大小 $sizeText \
                内容 "$content — $mountText" 卷标 [dict get $item label] \
                UUID [dict get $item uuid_fs] 分区类型 $type]
        }
    }
    for {set row 0} {$row < 6} {incr row} {
        set name [lindex $rows [expr {$row * 2}]]
        set value [lindex $rows [expr {$row * 2 + 1}]]
        .f.details.name$row configure -text $name
        .f.details.value$row configure -state normal
        # 内容未变时不重写，保留用户正在复制的选区。
        if {[.f.details.value$row get] ne $value} {
            .f.details.value$row delete 0 end
            .f.details.value$row insert 0 $value
        }
        .f.details.value$row configure -state readonly
    }
}

proc showSelection {} {
    set disk [selectedDisk]
    set targets [expr {$::mode eq "partition" ? [selectedPartitions] : {}}]
    if {$disk eq {}} {
        set text [expr {[llength $::disks] ? "请在下拉框中选择设备。" : "未发现可用的 USB 设备，插入后会自动显示。"}]
    } elseif {$::mode eq "disk"} {
        set text "当前目标：[dict get $disk target]（整盘）"
    } elseif {[selectedGap] ne {}} {
        set text "已选空闲空间，可新建分区"
    } elseif {![llength $targets]} {
        set text [expr {[llength [diskPartitions $disk]] ? "请在下图中点选分区（Ctrl+单击多选）。" : "该盘没有可选分区，点选空闲空间可新建分区。"}]
    } else {
        set names {}
        foreach item $targets { lappend names [dict get $item target] }
        set text "当前目标：[join $names 、]（[llength $targets] 个分区）"
    }
    set sources [selectedImageParts]
    if {$::mode eq "partition" && $::imageKind eq "table"} {
        if {![llength $sources]} {
            append text "；请在镜像分区图中点选来源分区。"
        } else {
            set numbers {}
            set total 0
            foreach part $sources {
                lappend numbers [dict get $part number]
                incr total [dict get $part size]
            }
            append text "；来源：镜像分区 [join $numbers 、]（[humanSize $total]）"
            if {[llength $targets] && ![catch {writePairs $sources $targets} pairs]} {
                foreach pair $pairs {
                    lassign $pair part item
                    if {[dict get $part size] > [dict get $item targetSize]} {
                        append text "，大于目标，无法写入"
                        break
                    }
                }
            }
        }
    }
    .f.info configure -text $text
    drawMap
    drawImageMap
    showDetails
    showImageDetails
    updateVolumeButtons
    updateStartButton
}

# 尚未创建的文件只能作为读取目标。
proc updateStartButton {} {
    .f.buttons.start state [expr {$::busy || $::imageKind eq "new" ? "disabled" : "!disabled"}]
}

proc selectedImageParts {} {
    set result {}
    foreach part [lsort -command compareImageStart $::imageParts] {
        if {[dict get $part number] in $::imagePart} { lappend result $part }
    }
    return $result
}

proc selectImagePart {number {multi 0}} {
    if {$::busy} return
    choose imagePart $number $multi
}

proc showImageDetails {} {
    set parts [expr {$::mode eq "partition" ? [selectedImageParts] : {}}]
    if {![llength $parts]} {
        grid remove .f.imageDetails
        return
    }
    grid .f.imageDetails
    set total 0
    set numbers {}
    foreach part $parts {
        incr total [dict get $part size]
        lappend numbers [dict get $part number]
    }
    set sizeText "[humanSize $total]（$total 字节）"
    if {[llength $parts] > 1} {
        set rows [list 已选 "镜像分区 [join $numbers 、]" 合计大小 $sizeText]
    } else {
        set part [lindex $parts 0]
        set number [dict get $part number]
        set content [string trim "[dict get $part fstype] [dict get $part fsver]"]
        if {$content eq ""} { set content "未识别" }
        set source "整个镜像（无分区表）"
        if {$number != 0} { set source "分区 $number，起始于 [humanSize [dict get $part start]]" }
        set type [dict get $part typename]
        if {$type eq ""} { set type [dict get $part type] }
        set rows [list 来源 $source 大小 $sizeText 内容 $content \
            卷标 [dict get $part label] UUID [dict get $part uuid] 分区类型 $type]
    }
    for {set cell 0} {$cell < 6} {incr cell} {
        set value [lindex $rows [expr {$cell * 2 + 1}]]
        .f.imageDetails.name$cell configure -text [lindex $rows [expr {$cell * 2}]]
        .f.imageDetails.value$cell configure -state normal
        if {[.f.imageDetails.value$cell get] ne $value} {
            .f.imageDetails.value$cell delete 0 end
            .f.imageDetails.value$cell insert 0 $value
        }
        .f.imageDetails.value$cell configure -state readonly
    }
}

# 分区模式操作选中分区；整盘模式操作全部分区（无分区表时为整盘文件系统）。
proc volumeTargets {action} {
    if {$::mode eq "partition"} {
        set candidates [selectedPartitions]
    } else {
        set disk [selectedDisk]
        if {$disk eq {}} { return {} }
        set candidates [diskPartitions $disk]
        if {![llength $candidates]} { set candidates [list $disk] }
    }
    set result {}
    foreach volume $candidates {
        set mounted [expr {[dict get $volume mounts] ne ""}]
        set mountable [expr {[dict get $volume fstype] ni {"" swap crypto_LUKS LVM2_member linux_raid_member}}]
        if {$action eq "mount" ? !$mounted && $mountable : $mounted} {
            lappend result [dict get $volume target]
        }
    }
    return $result
}

proc updateVolumeButtons {} {
    foreach action {mount unmount} {
        set enabled [expr {!$::busy && [llength [volumeTargets $action]] > 0}]
        .f.volume.$action state [expr {$enabled ? "!disabled" : "disabled"}]
    }
    set disk [selectedDisk]
    set create [expr {!$::busy && [selectedGap] ne {}}]
    .f.volume.create state [expr {$create ? "!disabled" : "disabled"}]
    set delete [expr {!$::busy && $::mode eq "partition" && [llength [deletable]]}]
    .f.volume.delete state [expr {$delete ? "!disabled" : "disabled"}]
}

proc deletable {} {
    set result {}
    foreach item [selectedPartitions] {
        if {[dict get $item target] ne [dict get $item disk]} { lappend result $item }
    }
    return $result
}

proc diskArguments {disk} {
    set result [list [dict get $disk target]]
    foreach key {serial path size sector seq} { lappend result [dict get $disk $key] }
    return $result
}

# 修改分区表：与挂载共用结束处理。
proc runTable {name arguments} {
    set ::percent 0
    set ::statusText "等待管理员授权…"
    set command [list pkexec /bin/bash $::backend {*}$arguments]
    if {[catch {open |[concat $command {2>@1}] r} channel]} {
        setBusy 0
        set ::statusText "${name}失败"
        alert $channel
        return
    }
    set ::volumeOutput {}
    fconfigure $channel -blocking 0 -buffering line -encoding utf-8
    fileevent $channel readable [list readVolume $channel $name]
}

proc deletePartitions {} {
    set items [deletable]
    if {$::busy || ![llength $items]} return
    set disk [selectedDisk]
    set lines {}
    set groups {}
    foreach item $items {
        lappend lines "[dict get $item target]  [humanSize [dict get $item targetSize]]  [dict get $item fstype] [dict get $item label]"
        foreach key {target targetSize start uuid} { lappend groups [dict get $item $key] }
    }
    set detail "[dict get $disk model]
序列号：[dict get $disk serial]

[join $lines \n]

删除后这些分区中的数据将无法访问。该盘所有分区会先被卸载。"
    if {[dict get $disk pttype] eq "dos" && [lindex [targetNumbers $items] end] > 4} {
        append detail "\n注意：删除逻辑分区后，后面逻辑分区的编号会前移。"
    }
    setBusy 1
    set answer [tk_messageBox -parent . -icon warning -type yesno -default no \
        -title "确认删除" -message "删除 [llength $items] 个分区？此操作无法恢复。" -detail $detail]
    if {$answer ne "yes"} { setBusy 0; return }
    set ::partTarget ""
    runTable "删除分区" [list --delete {*}[diskArguments $disk] {*}$groups]
}

# 新分区的类型：分区表类型相同时沿用镜像的，否则按内容选择。
proc partitionType {part table imageTable} {
    set type [dict get $part type]
    if {$table eq $imageTable && $type ne ""} { return $type }
    if {[string tolower $type] in {ef 0xef c12a7328-f81f-11d2-ba4b-00a0c93ec93b}} { return U }
    switch -- [dict get $part fstype] {
        vfat { return [expr {$table eq "gpt" ? "EBD0A0A2-B9E5-4433-87C0-68B6F72699C7" : "c"}] }
        ntfs - exfat { return [expr {$table eq "gpt" ? "EBD0A0A2-B9E5-4433-87C0-68B6F72699C7" : "7"}] }
        default { return L }
    }
}

# 返回输入的大小（MiB），取消返回空。
proc askSize {default minimum} {
    set ::sizeValue $default
    set ::sizeDone ""
    toplevel .size
    wm title .size "新建分区"
    wm transient .size .
    wm resizable .size 0 0
    ttk::frame .size.f -padding 14
    pack .size.f
    set hint "分区大小（MiB，1 MiB = 1048576 字节）"
    if {$minimum} { append hint "\n写入所选镜像分区至少需要 $minimum MiB。" }
    ttk::label .size.f.hint -text $hint
    ttk::entry .size.f.entry -textvariable ::sizeValue -width 16
    ttk::button .size.f.ok -text "确定" -command {set ::sizeDone ok}
    ttk::button .size.f.cancel -text "取消" -command {set ::sizeDone cancel}
    grid .size.f.hint -columnspan 2 -sticky w
    grid .size.f.entry -columnspan 2 -sticky w -pady 8
    grid .size.f.ok .size.f.cancel -padx 4
    wm protocol .size WM_DELETE_WINDOW {set ::sizeDone cancel}
    bind .size <Return> {set ::sizeDone ok}
    bind .size <Escape> {set ::sizeDone cancel}
    tkwait visibility .size
    grab .size
    focus .size.f.entry
    .size.f.entry selection range 0 end
    vwait ::sizeDone
    destroy .size
    return [expr {$::sizeDone eq "ok" ? [string trim $::sizeValue] : ""}]
}

# 空闲区域内可用的大小（MiB，按 1 MiB 对齐，盘首尾各留 1 MiB）。
proc gapSize {disk from to} {
    set begin [expr {max(1, ($from + 1048575) / 1048576)}]
    set end [expr {min($to, [dict get $disk targetSize] - 1048576) / 1048576}]
    return [expr {max(0, $end - $begin)}]
}

# 在选中的空闲区域按所选镜像分区新建；没有选镜像分区时新建一个任意大小的分区。
proc createPartitions {} {
    set disk [selectedDisk]
    set gap [selectedGap]
    if {$::busy || $gap eq {}} return
    set available [gapSize $disk {*}$gap]
    set table [dict get $disk pttype]
    set imageTable ""
    set sources {}
    if {$::imageKind in {table filesystem}} {
        set sources [selectedImageParts]
        if {$::imageKind eq "filesystem"} { set sources $::imageParts }
    }
    if {$::imageKind eq "table" && [llength $::imageParts]} {
        set imageTable [expr {[string match *-* [dict get [lindex $::imageParts 0] type]] ? "gpt" : "dos"}]
    }
    if {$table eq ""} { set table [expr {$imageTable eq "" ? "dos" : $imageTable}] }

    set used {}
    foreach item [diskPartitions $disk] {
        if {[dict get $item target] ne [dict get $disk target]} {
            lappend used [partitionNumber [dict get $item target]]
        }
    }
    set requests {}
    set lines {}
    setBusy 1
    if {[llength $sources] > 1} {
        # 保持分区号，之后才能按号对应写入。
        set needed 0
        foreach part $sources {
            set number [dict get $part number]
            if {$number in $used || ($table eq "dos" && $number > 4)} {
                setBusy 0
                alert "无法新建分区 $number：该编号已被占用或超出 MBR 主分区范围。请先删除 U 盘上的分区 $number。"
                return
            }
            set mib [expr {([dict get $part size] + 1048575) / 1048576}]
            lappend requests $number [expr {$mib * 1048576}] [partitionType $part $table $imageTable]
            lappend lines "分区 $number：$mib MiB"
            incr needed $mib
        }
        if {$needed > $available} {
            setBusy 0
            alert "所选空闲空间只有 $available MiB，放不下选中的镜像分区（共 $needed MiB）。"
            return
        }
    } else {
        set minimum 0
        set number 0
        set type L
        set default $available
        if {[llength $sources]} {
            set part [lindex $sources 0]
            set minimum [expr {([dict get $part size] + 1048575) / 1048576}]
            set default $minimum
            set type [partitionType $part $table $imageTable]
            set wanted [dict get $part number]
            if {$wanted ni $used && ($table ne "dos" || $wanted <= 4)} { set number $wanted }
        }
        set mib [askSize $default $minimum]
        if {$mib eq ""} { setBusy 0; return }
        if {![string is digit -strict $mib] || [scan $mib %d mib] != 1 || $mib < 1} {
            setBusy 0; alert "请输入正整数（MiB）。"; return
        }
        if {$mib > $available} {
            setBusy 0; alert "所选空闲空间只有 $available MiB，放不下 $mib MiB 的分区。"; return
        }
        lappend requests $number [expr {$mib * 1048576}] $type
        lappend lines "一个分区：$mib MiB"
    }
    set detail "[dict get $disk model]  [dict get $disk target]
序列号：[dict get $disk serial]

[join $lines \n]

建在所选的空闲空间内，该区域的旧文件系统标识会被清除。
新分区没有格式化，写入镜像后才能使用。该盘所有分区会先被卸载。"
    if {[dict get $disk pttype] eq ""} {
        append detail "\n\n该盘没有分区表，将新建 [string toupper $table] 分区表，原有内容可能丢失。"
    }
    set answer [tk_messageBox -parent . -icon warning -type yesno -default no \
        -title "确认新建分区" -message "修改 [dict get $disk target] 的分区表？" -detail $detail]
    if {$answer ne "yes"} { setBusy 0; return }
    set before {}
    foreach item [diskPartitions $disk] { lappend before [dict get $item target] }
    set ::selectNew [list $before]
    runTable "新建分区" [list --create {*}[diskArguments $disk] $table {*}$gap {*}$requests]
}

proc volumeAction {action} {
    set targets [volumeTargets $action]
    if {$::busy || [llength $targets] == 0} return
    set disk [selectedDisk]
    set name [expr {$action eq "mount" ? "挂载" : "卸载"}]
    setBusy 1
    set ::percent 0
    set ::statusText "正在$name…"
    set command [list /bin/bash $::backend --volume $action [dict get $disk target] \
        [dict get $disk serial] {*}$targets]
    if {[catch {open |[concat $command {2>@1}] r} channel]} {
        setBusy 0
        set ::statusText "${name}失败"
        alert $channel
        return
    }
    set ::volumeOutput {}
    fconfigure $channel -blocking 0 -buffering line -encoding utf-8
    fileevent $channel readable [list readVolume $channel $name]
}

proc readVolume {channel name} {
    while {[gets $channel line] >= 0} {
        regsub {^STATUS } $line "" line
        logLine $line
        lappend ::volumeOutput $line
    }
    if {![eof $channel]} return
    fconfigure $channel -blocking 1
    set failed [catch {close $channel}]
    set ::statusText [expr {$failed ? "${name}失败" : "${name}完成"}]
    if {$failed} { alert "${name}失败：\n[join $::volumeOutput \n]" }
    setBusy 0
    refresh
    # 自动选中刚新建的分区，便于直接烧录。
    if {$::selectNew ne ""} {
        set before [lindex $::selectNew 0]
        set ::selectNew ""
        set added {}
        foreach item [diskPartitions [selectedDisk]] {
            if {[dict get $item target] ni $before} { lappend added [dict get $item target] }
        }
        if {[llength $added]} {
            set ::partTarget $added
            set ::mode partition
            showSelection
        }
    }
}

proc chooseDisk {} {
    set ::partTarget ""
    showSelection
}

proc parseList {output} {
    set targetKeys {target disk serial path size sector seq targetSize start uuid model mounts}
    # uuid 保存 PARTUUID（用于身份校验）；uuid_fs 是文件系统 UUID，仅用于显示。
    set infoKeys {fstype fsver label uuid_fs parttype parttypename pttype startSector}
    set items {}
    set notes {}
    foreach line [split $output "\n"] {
        set fields [split $line "\t"]
        switch -- [lindex $fields 0] {
            TARGET {
                set item {}
                foreach key $targetKeys value [lrange $fields 1 end] { dict set item $key $value }
                foreach key $infoKeys { dict set item $key "" }
                dict set item startSector 0
                dict set items [dict get $item target] $item
            }
            INFO {
                set target [lindex $fields 1]
                if {![dict exists $items $target]} continue
                foreach key $infoKeys value [lrange $fields 2 end] { dict set items $target $key $value }
            }
            default { if {$line ne ""} { lappend notes $line } }
        }
    }
    return [list [dict values $items] [join $notes "\n"]]
}

proc refresh {} {
    if {$::busy} return
    set previous [selectedDisk]
    set previousParts [selectedPartitions]
    if {[catch {exec /bin/bash $::backend --list 2>@1} output]} {
        logLine $output
        set output ""
    }
    lassign [parseList $output] items notes
    set ::disks {}
    set ::parts {}
    set labels {}
    foreach item $items {
        if {[dict get $item target] ne [dict get $item disk]} {
            lappend ::parts $item
            continue
        }
        lappend ::disks $item
        set model [dict get $item model]
        if {$model eq ""} { set model "USB 设备" }
        lappend labels "$model  [humanSize [dict get $item targetSize]]  ([dict get $item target])"
    }
    if {$notes ne $::lastNotes} {
        if {$notes ne ""} { logLine $notes }
        set ::lastNotes $notes
    }
    .f.device configure -values $labels
    set selected -1
    set index 0
    foreach item $::disks {
        if {$previous ne {} && [dict get $item target] eq [dict get $previous target]
            && [dict get $item serial] eq [dict get $previous serial]} {
            set selected $index
        }
        incr index
    }
    # 启动时选中第一个磁盘；运行中有多个候选时不自动挑选，避免换盘后误选另一只。
    if {$selected < 0 && $previous eq {} && ($::startup ? [llength $::disks] > 0 : [llength $::disks] == 1)} {
        set selected 0
    }
    set ::startup 0
    if {$selected < 0} { .f.device set "" } else { .f.device current $selected }
    # 分区身份变化后取消选择，需要用户重新点选。
    set keep {}
    if {$selected >= 0} {
        foreach item [diskPartitions [selectedDisk]] {
            foreach previousPart $previousParts {
                set same 1
                foreach key {target serial uuid start targetSize} {
                    if {[dict get $item $key] ne [dict get $previousPart $key]} { set same 0 }
                }
                if {$same} { lappend keep [dict get $item target] }
            }
        }
    }
    set ::partTarget $keep
    showSelection
}

proc autoRefresh {} {
    # 下拉列表展开时不刷新，避免选项在点击时跳动。
    if {[catch {set popup [ttk::combobox::PopdownWindow .f.device]}] || ![winfo ismapped $popup]} {
        refresh
    }
    after 2000 autoRefresh
}

# 返回各段的左右边界：按容量比例分配，每段保留最小宽度。
proc segmentEdges {width sizes} {
    set count [llength $sizes]
    set minimum [expr {min(92.0, ($width - 2.0) / $count)}]
    set sum 0.0
    foreach size $sizes { set sum [expr {$sum + $size}] }
    set spare [expr {$width - 2 - $minimum * $count}]
    set x 1.0
    set edges [list $x]
    foreach size $sizes {
        set x [expr {$x + $minimum + $spare * $size / $sum}]
        lappend edges $x
    }
    return $edges
}

proc readLayout {path} {
    set output [exec /bin/bash $::backend --image $path]
    set kind ""
    set table ""
    set size 0
    set parts {}
    foreach line [split $output "\n"] {
        set fields [split $line "\t"]
        if {[lindex $fields 0] eq "IMAGE"} {
            lassign $fields - kind table size
        } elseif {[lindex $fields 0] eq "PART"} {
            set part {}
            foreach key {number start size type fstype fsver label uuid typename} value [lrange $fields 1 end] {
                dict set part $key $value
            }
            lappend parts $part
        }
    }
    return [dict create kind $kind table $table size $size parts $parts]
}

# 已有镜像与读取来源的分区结构是否一致：整盘比较各分区起点和大小，单分区比较大小和文件系统。
proc sameLayout {path item} {
    if {[catch {readLayout $path} layout]} { return 0 }
    set partitions [expr {$::mode eq "disk" ? [diskPartitions $item] : [selectedPartitions]}]
    if {$::mode eq "partition" && [llength $partitions] < 2} { set partitions {} }
    if {[llength $partitions]} {
        set expected {}
        foreach part $partitions {
            lappend expected [list [expr {[dict get $part startSector] * 512}] [dict get $part targetSize]]
        }
        set actual {}
        foreach part [dict get $layout parts] {
            lappend actual [list [dict get $part start] [dict get $part size]]
        }
        return [expr {[dict get $layout kind] eq "table" && [lsort $actual] eq [lsort $expected]}]
    }
    if {[dict get $layout size] != [dict get $item targetSize]} { return 0 }
    set fstype [dict get $item fstype]
    if {$fstype eq ""} { return [expr {[dict get $layout kind] eq "unknown"}] }
    return [expr {[dict get $layout kind] eq "filesystem"
        && [dict get [lindex [dict get $layout parts] 0] fstype] eq $fstype}]
}

proc analyzeImage {} {
    set ::imageKind ""
    set ::imageParts {}
    set ::imagePart ""
    if {![file exists $::imagePath]} {
        set ::imageKind new
        set ::imageSize 0
        .f.imageInfo configure -text "新文件（尚不存在）：只能用“读取”把 U 盘内容保存到这里，不能烧录。"
        grid .f.imageInfo
        showSelection
        return
    }
    if {[catch {readLayout $::imagePath} layout]} {
        logLine $layout
        grid remove .f.imageInfo .f.imageMap .f.imageDetails
        showSelection
        return
    }
    set ::imageKind [dict get $layout kind]
    set ::imageSize [dict get $layout size]
    set ::imageParts [dict get $layout parts]
    set table [dict get $layout table]
    # 只有一个分区时自动选中。
    if {[llength $::imageParts] == 1} { set ::imagePart [dict get [lindex $::imageParts 0] number] }
    set total [humanSize $::imageSize]
    switch -- $::imageKind {
        table {
            set name [expr {$table eq "dos" ? "MBR" : [string toupper $table]}]
            set text "整盘镜像（$total）：$name 分区表，[llength $::imageParts] 个分区。可整盘烧录，或点选分区单独写入（Ctrl+单击多选）。"
        }
        filesystem {
            set text "单个文件系统镜像（$total）：没有分区表。请用“分区”烧录到现有分区。"
        }
        default {
            set text "未识别出分区表或文件系统（$total）。只能整盘原样写入，请先确认镜像来源。"
            if {$::imageSize == 0} { set text "文件是空的（0 字节），不能烧录。" }
        }
    }
    foreach part $::imageParts {
        if {[dict get $part start] + [dict get $part size] > $::imageSize} {
            append text "\n警告：有分区超出镜像末尾，文件可能不完整。"
            break
        }
    }
    .f.imageInfo configure -text $text
    grid .f.imageInfo
    showSelection
}

proc drawImageMap {} {
    set map .f.imageMap
    $map delete all
    if {$::imageKind eq "new"} {
        grid $map
        set width [winfo width .f.map]
        if {$width <= 1} { set width [$map cget -width] }
        $map create rectangle 1 1 [expr {$width - 2}] 70 -fill white -outline #999999 -dash {4 4}
        $map create text [expr {$width / 2}] 35 -text "空白文件" -fill #777777
        return
    }
    if {[llength $::imageParts] == 0} {
        grid remove $map
        return
    }
    grid $map
    set segments {}
    set end 0
    foreach part [lsort -command compareImageStart $::imageParts] {
        set begin [dict get $part start]
        if {$begin - $end > 4194304} { lappend segments [list [expr {$begin - $end}] {}] }
        lappend segments [list [dict get $part size] $part]
        set end [expr {$begin + [dict get $part size]}]
    }
    if {$::imageSize - $end > 4194304} { lappend segments [list [expr {$::imageSize - $end}] {}] }
    set width [winfo width .f.map]
    if {$width <= 1} { set width [$map cget -width] }
    set sizes {}
    foreach segment $segments { lappend sizes [lindex $segment 0] }
    set edges [segmentEdges $width $sizes]
    set index 0
    foreach segment $segments {
        lassign $segment size part
        lassign [lrange $edges $index $index+1] x next
        set fill #f2f2f2
        set color black
        set lines [list "未分配" [humanSize $size]]
        if {$part ne {}} {
            set fill #e8f0fb
            set type [expr {[dict get $part fstype] ne "" ? [dict get $part fstype] : "未识别"}]
            set number [dict get $part number]
            set lines [list [expr {$number == 0 ? "文件系统" : "分区 $number"}] "[humanSize $size] $type"]
            if {[dict get $part label] ne ""} { set lines [linsert $lines 0 [dict get $part label]] }
        }
        set tag image$index
        if {$part ne {} && $::mode eq "partition" && [dict get $part number] in $::imagePart} {
            set fill #e95420
            set color white
        }
        $map create rectangle $x 1 $next 70 -fill $fill -outline #999999 -tags $tag
        $map create text [expr {($x + $next) / 2}] 35 -text [join $lines "\n"] -fill $color \
            -width [expr {$next - $x - 4}] -justify center -font TkSmallCaptionFont -tags $tag
        if {$part ne {}} {
            $map bind $tag <Button-1> [list selectImagePart [dict get $part number]]
            $map bind $tag <Control-Button-1> [list selectImagePart [dict get $part number] 1]
        }
        incr index
    }
}

proc compareImageStart {a b} {
    set x [dict get $a start]
    set y [dict get $b start]
    return [expr {$x < $y ? -1 : ($x > $y ? 1 : 0)}]
}

proc chooseImage {} {
    set path [askImage "选择镜像，或输入新文件名"]
    if {$path eq ""} return
    loadImage $path
    if {[file exists $::imagePath]} { remember $::lastImageFile $::imagePath }
}

# 用保存对话框，既能选已有镜像，也能输入尚不存在的文件名。
proc askImage {title {directory ""} {name ""}} {
    set previous $::imagePath
    if {$previous eq ""} { set previous [recall $::lastImageFile] }
    if {$::imagePath ne ""} { set name [file tail $::imagePath] }
    if {$previous ne ""} { set directory [file dirname $previous] }
    if {![file isdirectory $directory]} { set directory [pwd] }
    set path [tk_getSaveFile -parent . -title $title -defaultextension .img \
        -initialdir $directory -initialfile $name -confirmoverwrite 0 \
        -filetypes {{{IMG 镜像} {.img .IMG}} {{所有文件} *}}]
    if {$path eq ""} { return "" }
    return [file normalize $path]
}

proc loadImage {path} {
    set ::imagePath [file normalize $path]
    .f.image xview end
    set ::percent 0
    if {[file exists $::imagePath]} {
        set ::statusText "就绪：镜像大小 [humanSize [file size $::imagePath]]"
    } else {
        set ::statusText "就绪：新文件，可读取"
    }
    analyzeImage
}

# 记录失败不影响使用。
proc remember {record value} {
    catch {
        file mkdir [file dirname $record]
        set channel [open $record w]
        fconfigure $channel -encoding utf-8
        puts -nonewline $channel $value
        close $channel
    }
}

proc recall {record} {
    if {[catch {
        set channel [open $record r]
        fconfigure $channel -encoding utf-8
        set value [read $channel]
        close $channel
    }]} { return "" }
    return $value
}

proc restoreImage {} {
    set path [recall $::lastImageFile]
    if {[file isfile $path] && [file readable $path]} { loadImage $path }
}

proc showAbout {} {
    tk_messageBox -parent . -icon info -title "关于" -message "IMG 烧录工具" -detail \
"版权所有 © 2026 GE Healthcare

作者：Zhang Jiheng（SSO: 212597558）
邮箱：jiheng.zhang@gehealthcare.com
公司：GE Healthcare

功能
• 把 .img 烧录到 USB 整盘或分区，回读校验
• 把整盘或分区读取为 .img
• 查看 U 盘和镜像的分区信息
• 挂载、卸载、删除和新建分区
• 从指定 GLU R6 原始镜像构建安装测试镜像

用法
1. 选择 U 盘和镜像文件。
2. 选“整盘”，或选“分区”后在分区图中点选（Ctrl+单击多选）。
3. 点“烧录”或“读取”，确认后授权。

注意：烧录和修改分区会覆盖数据，请先备份并核对目标。"
}

proc alert {message} {
    tk_messageBox -parent . -icon error -title "IMG 烧录工具" -message $message
}

proc setBusy {value} {
    set ::busy $value
    set state [expr {$value ? "disabled" : "!disabled"}]
    foreach widget {.f.refresh .f.choose .f.mode.disk .f.mode.partition .f.trim .f.buttons.build .f.buttons.read .f.buttons.close .f.device} {
        $widget state $state
    }
    updateStartButton
    updateVolumeButtons
}

proc buildInstaller {} {
    if {![imageUsable]} return
    if {![file isfile $::installerBuilder]} {
        alert "缺少 GLU 安装镜像构建脚本，请使用完整安装包。"
        return
    }
    set source $::imagePath
    set versionFile [file join [file dirname $::installerBuilder] installer-version]
    if {[catch {
        set stream [open $versionFile r]
        set version [string trim [read $stream]]
        close $stream
    }] || ![regexp {^[1-9][0-9]*$} $version]} {
        alert "安装器版本文件缺失或无效，请使用完整安装包。"
        return
    }
    set display [tk_messageBox -parent . -type yesnocancel -default yes -icon question \
        -title "显示配置" -message "是否使用已测试的单屏 fbdev 配置？" \
        -detail "选择“是”会在副本中备份并修改 Xorg 配置，不强制分辨率；选择“否”保留原配置。"]
    if {$display eq "cancel"} return
    set config [expr {$display eq "yes" ? "fbdev" : "original"}]
    set debug [tk_messageBox -parent . -type yesnocancel -default no -icon warning \
        -title "UI 调试模式" -message "是否启用 GLC_DEBUG 独立调试模式（仅用于测试）？" \
        -detail "默认选“否”：当前安装器已包含无网卡免等待和 CJ 机型识别，不需要 GLC_DEBUG。选择“是”会跳过 OS/设备版本匹配检查，不等待 OC/固件下载，直接显示应用界面；安装到本地盘后仍然有效。"]
    if {$debug eq "cancel"} return
    set suffix [expr {$debug eq "yes" ? "_install_debugui_v$version" : "_install_v$version"}]
    set output [tk_getSaveFile -parent . -title "保存新的 GLU 安装镜像（不能覆盖已有文件）" \
        -initialdir [file dirname $source] -initialfile "[file rootname [file tail $source]]$suffix.img" \
        -defaultextension .img -confirmoverwrite 0 \
        -filetypes {{{IMG 镜像} {.img .IMG}} {{所有文件} *}}]
    if {$output eq ""} return
    set output [file normalize $output]
    if {[file exists $output] || ![file isdirectory [file dirname $output]]} {
        alert "输出文件已存在或目录不可用；请指定新的文件名。"
        return
    }
    set answer [tk_messageBox -parent . -type yesno -default no -icon warning \
        -title "构建 GLU v$version 安装测试镜像" \
        -message "仅支持已验证的 GLU5332266-5-CF5332268-5R6 原始镜像。" \
        -detail "安装器版本：v$version\n来源：$source\n输出：$output\n调试模式：[expr {$debug eq "yes" ? "启用" : "未启用"}]\n\n安装 U 盘：一份源 OS、/usr/g、GLUBOOT、GLULOG。\n安装后的本地硬盘：EFI、OS-A（Main）、OS-B（Backup）、共享 /usr/g（10 GB）。\n剩余硬盘空间不分配；OS-A / OS-B 容量不变。\n复制时显示动态点号；更新脚本部署到 /usr/g/update。\n\n需要管理员授权、约 4 GiB 空间及支持硬链接的输出文件系统（建议本地 ext4）。原文件不会修改，不会直接写入 U 盘。用安装盘安装时会清空所选目标磁盘。继续？"]
    if {$answer ne "yes"} return
    set ::installerOutput $output
    setBusy 1
    logLine "开始构建 GLU v$version 安装测试镜像：$output"
    set command [list pkexec /bin/bash $::installerBuilder $source $output $config]
    if {$debug eq "yes"} { lappend command debug-ui }
    runBackend $command {} "GLU v$version 安装测试镜像已生成。" \
        "输出：$output\n已选中新镜像，可使用“整盘”烧录。\nU 盘仍是一份源 OS；安装到本地硬盘后才有 OS-A / OS-B。\n请先在隔离环境验证；安装会清空目标磁盘。" "构建失败，请查看日志。" {} {}
}

proc missingTarget {} {
    if {[selectedDisk] eq {}} { return "请先选择 U 盘。" }
    return "请先在分区图中点选一个分区。"
}

proc imageUsable {} {
    if {$::imageKind eq "new"} { alert "镜像文件尚不存在，只能读取，不能烧录。"; return 0 }
    if {![file isfile $::imagePath] || ![file readable $::imagePath]} {
        alert "请先选择可读取的镜像文件。"; return 0
    }
    if {[string tolower [file extension $::imagePath]] ne ".img"} {
        alert "仅支持未压缩的 .img 文件；.img.gz 请先解压。"; return 0
    }
    return 1
}

# 写入一个或多个分区：先全部检查，再一次授权写入。
proc startPartitions {} {
    set targets [selectedPartitions]
    if {![llength $targets]} { alert [missingTarget]; return }
    if {![imageUsable]} return
    if {$::imageKind ni {table filesystem}} {
        alert "镜像中未识别出分区或文件系统，不能按分区写入。"; return
    }
    set fileSize [file size $::imagePath]
    if {$::imageKind eq "filesystem"} {
        if {[llength $targets] != 1} { alert "单个文件系统镜像只能写入一个分区，请只选一个目标。"; return }
        set pairs [list [list [dict create number 0 start 0 size $fileSize] [lindex $targets 0]]]
    } elseif {[catch {writePairs [selectedImageParts] $targets} pairs]} {
        alert $pairs; return
    }

    set problems {}
    set mappings {}
    set mounted {}
    set unused {}
    foreach pair $pairs {
        lassign $pair part item
        set number [dict get $part number]
        set size [dict get $part size]
        set target [dict get $item target]
        set room [dict get $item targetSize]
        set name [expr {$number == 0 ? "镜像文件" : "镜像分区 $number"}]
        if {[dict get $part start] + $size > $fileSize} {
            lappend problems "$name 超出文件末尾，镜像可能不完整。"
        } elseif {$size > $room} {
            lappend problems "$name（$size 字节）大于目标 $target（$room 字节），无法写入。"
        } elseif {$size == 0 || $size % [dict get $item sector] != 0} {
            lappend problems "$name 为空，或大小未按目标扇区对齐。"
        }
        lappend mappings "$name（[humanSize $size]） → $target（[humanSize $room]）"
        if {[dict get $item mounts] ne ""} { lappend mounted [dict get $item mounts] }
        if {$size < $room} { lappend unused "$target 多出 [humanSize [expr {$room - $size}]]" }
    }
    if {[llength $problems]} { alert "未写入任何数据。\n[join $problems \n]"; return }

    set item [lindex $pairs 0 1]
    set detail "[dict get $item model]
序列号：[dict get $item serial]
镜像：$::imagePath

[join $mappings \n]"
    if {[llength $unused]} { append detail "\n\n目标比来源大的部分将无法使用：[join $unused ，]" }
    if {[llength $mounted]} { append detail "\n\n将先卸载：[join $mounted {, }]" }
    setBusy 1
    set scope [expr {[llength $pairs] == 1 ? "该分区的全部数据" : "这 [llength $pairs] 个分区的全部数据"}]
    set answer [tk_messageBox -parent . -icon warning -type yesno -default no \
        -title "确认覆盖" -message "$scope 将被覆盖，无法恢复。继续吗？" -detail $detail]
    if {$answer ne "yes"} { setBusy 0; return }

    set names {}
    foreach pair $pairs { lappend names [dict get [lindex $pair 1] target] }
    logLine "开始写入 $::imagePath -> [join $names 、]"
    set success "已写入 [join $names 、]，回读校验通过。"
    set failure "烧录或校验未成功，部分分区可能已改写或不完整。详情见窗口中的日志。"
    # 单个文件系统镜像以长度 0 表示整个文件。
    if {[llength $pairs] == 1} {
        lassign [lindex $pairs 0] part item
        set command [list pkexec /bin/bash $::backend --write $::imagePath partition \
            [dict get $item disk] [dict get $item target]]
        set extra [expr {[dict get $part number] == 0 ? {0 0} : [list [dict get $part start] [dict get $part size]]}]
        runBackend $command $item $success "" $failure $extra
        return
    }
    set command [list pkexec /bin/bash $::backend --write-multi $::imagePath [dict get $item disk]]
    set groups {}
    foreach pair $pairs {
        lassign $pair part target
        foreach key {target targetSize start uuid} { lappend groups [dict get $target $key] }
        lappend groups [dict get $part start] [dict get $part size]
    }
    runBackend $command $item $success "" $failure $groups {serial path size sector seq}
}

proc start {} {
    if {$::mode eq "partition"} { startPartitions; return }
    set item [selectedTarget]
    if {$item eq {}} { alert [missingTarget]; return }
    if {![imageUsable]} return
    set size [file size $::imagePath]
    if {$size > [dict get $item targetSize]} {
        alert "镜像（[humanSize $size]，$size 字节）大于目标 [dict get $item target]（[humanSize [dict get $item targetSize]]，[dict get $item targetSize] 字节），无法写入。"
        return
    }
    if {$size == 0 || $size % [dict get $item sector] != 0} {
        alert "镜像为空，或大小未按目标扇区对齐。"; return
    }
    set target [dict get $item target]
    set scope "整只磁盘的分区表和全部数据"
    set detail "目标：$target  [dict get $item model]  [humanSize [dict get $item targetSize]]
序列号：[dict get $item serial]
镜像：$::imagePath"
    if {$::imageKind eq "filesystem"} {
        append detail "\n\n注意：这是单个文件系统镜像，整盘写入后 U 盘将没有分区表。"
    }
    if {[dict get $item mounts] ne ""} {
        append detail "\n\n将先卸载：[dict get $item mounts]"
    }
    # 确认框打开期间暂停刷新，保证确认内容与实际写入目标一致。
    setBusy 1
    set answer [tk_messageBox -parent . -icon warning -type yesno -default no \
        -title "确认覆盖" -message "$scope 将被覆盖，无法恢复。继续吗？" -detail $detail]
    if {$answer ne "yes"} { setBusy 0; return }

    set command [list pkexec /bin/bash $::backend --write $::imagePath disk \
        [dict get $item disk] $target]
    logLine "开始写入 $::imagePath -> $target"
    runBackend $command $item "已写入 $target，回读校验通过。" "" \
        "烧录或校验未成功，请勿使用此 U 盘启动。详情见窗口中的日志。" {0 0}
}

# 整盘读取时只需读到最后一个分区末尾；0 表示读取全部。
proc trimLength {item} {
    if {$::mode ne "disk" || !$::trim} { return 0 }
    set end 0
    foreach part [diskPartitions $item] {
        set stop [expr {[dict get $part startSector] * 512 + [dict get $part targetSize]}]
        if {$stop > $end} { set end $stop }
    }
    return [expr {$end < [dict get $item targetSize] ? $end : 0}]
}

proc startRead {} {
    set many [expr {$::mode eq "partition" ? [selectedPartitions] : {}}]
    if {[llength $many] < 2} { set many {} }
    if {[llength $many]} {
        set item [selectedDisk]
        set names {}
        set size 0
        set length 0
        set mounted {}
        foreach part $many {
            lappend names [dict get $part target]
            incr size [dict get $part targetSize]
            set stop [expr {[dict get $part startSector] * 512 + [dict get $part targetSize]}]
            if {$stop > $length} { set length $stop }
            if {[dict get $part mounts] ne ""} { lappend mounted [dict get $part mounts] }
        }
        if {[dict get $item sector] != 512 ||
            ([dict get $item pttype] eq "dos" && [lindex [targetNumbers $many] end] > 4)} {
            alert "暂不支持把逻辑分区或 4K 扇区盘的多个分区读到一个镜像，请逐个读取。"; return
        }
        set target [join $names 、]
        set mounts [join $mounted {, }]
        set suffix [file tail [dict get $item target]]-p[join [targetNumbers $many] p]
    } else {
        set item [selectedTarget]
        if {$item eq {}} { alert [missingTarget]; return }
        set target [dict get $item target]
        set size [dict get $item targetSize]
        set length [trimLength $item]
        set mounts [dict get $item mounts]
        set suffix [file tail $target]
    }
    # 对话框打开期间暂停刷新，保证读取目标不变。
    setBusy 1
    # 使用文件框中指定的文件；未指定或不可用时才弹框。
    set output $::imagePath
    set ask [expr {$output eq ""}]
    while 1 {
        if {$ask} {
            set output [askImage "把 $target 保存为镜像" [recall $::lastSaveFile] \
                "usb-$suffix-[clock format [clock seconds] -format %Y%m%d].img"]
            if {$output eq ""} { setBusy 0; return }
            loadImage $output
        }
        set ask 1
        if {[string tolower [file extension $output]] ne ".img"} {
            alert "保存的文件名必须以 .img 结尾。"
            continue
        }
        set exists [file exists $output]
        if {!$exists || [sameLayout $output $item]} break
        alert "已有文件 [file tail $output] 的分区结构与 $target 不一致，请更改文件名。"
    }
    set amount "[humanSize $size]（与来源容量相同，含未使用空间）"
    if {[llength $many]} {
        set amount "文件长约 [humanSize $length]；带分区表，只含选中分区的数据（[humanSize $size]）"
    } elseif {$length} {
        set amount "约 [humanSize $length]（只读到最后一个分区末尾，不含其后的 [humanSize [expr {$size - $length}]]）"
    }
    set detail "来源：$target  [dict get $item model]
序列号：[dict get $item serial]
保存到：$output
镜像大小：$amount"
    if {$mounts ne ""} {
        append detail "\n\n将先卸载：$mounts"
    }
    if {$exists} {
        append detail "\n\n原文件大小 [humanSize [file size $output]]，读取成功后被替换，无法恢复。"
        set answer [tk_messageBox -parent . -icon warning -type yesno -default no \
            -title "确认覆盖文件" -message "文件已存在且分区结构一致，将被覆盖。继续吗？" -detail $detail]
    } else {
        set answer [tk_messageBox -parent . -icon question -type yesno -default yes \
            -title "确认读取" -message "读取 $target 到镜像文件？" -detail $detail]
    }
    if {$answer ne "yes"} { setBusy 0; return }
    remember $::lastSaveFile [file dirname $output]

    logLine "开始读取 $target -> $output"
    set failure "读取未成功，未生成镜像文件。详情见窗口中的日志。"
    if {[llength $many]} {
        set command [list /bin/bash $::backend --save-multi $output [dict get $item disk]]
        set groups {}
        foreach part $many {
            foreach key {target targetSize start uuid} { lappend groups [dict get $part $key] }
        }
        runBackend $command $item "已保存镜像并通过校验。" $output $failure $groups {serial path size sector seq}
        return
    }
    set command [list /bin/bash $::backend --save $output $::mode [dict get $item disk] $target]
    runBackend $command $item "已保存镜像并通过校验。" $output $failure [list $length]
}

# 返回完成框的说明和图标。
proc ejectDisk {disk serial} {
    set ::statusText "正在安全弹出 U 盘…"
    update idletasks
    if {[catch {exec /bin/bash $::backend --eject $disk $serial 2>@1} output]} {
        logLine $output
        return [list "安全弹出失败，请先不要拔出。\n请在文件管理器中弹出后再拔出 U 盘。\n\n$output" warning]
    }
    logLine "已安全弹出 $disk"
    return [list "U 盘已安全弹出，可以拔出。" info]
}

proc runBackend {command item success successDetail failure {extra {}} {keys {serial path size sector seq targetSize start uuid}}} {
    # 写入成功后自动弹出；读取不弹出。
    set ::ejectTarget {}
    set ::isBuild [expr {[lsearch -exact $command $::installerBuilder] >= 0}]
    if {[lsearch -regexp $command {^--write(-multi)?$}] >= 0} {
        set ::ejectTarget [list [dict get $item disk] [dict get $item serial]]
    }
    foreach key $keys {
        lappend command [dict get $item $key]
    }
    lappend command {*}$extra
    set ::checksum ""
    set ::percent 0
    set ::statusText "等待管理员授权…"
    if {[catch {open |[concat $command {2>@1}] r} channel]} {
        setBusy 0
        set ::statusText "失败"
        alert $channel
        return
    }
    fconfigure $channel -blocking 0 -buffering line -encoding utf-8
    fileevent $channel readable [list readBackend $channel $success $successDetail $failure]
}

proc readBackend {channel success successDetail failure} {
    while {[gets $channel line] >= 0} {
        if {[regexp {^PROGRESS (\d+)$} $line -> value]} {
            set ::percent $value
        } elseif {[regexp {^STATUS (.*)$} $line -> message]} {
            set ::statusText $message
            set ::percent 0
            logLine $message
        } elseif {[regexp {^SHA-256: ([0-9a-f]{64})$} $line -> value]} {
            set ::checksum $value
        } else {
            logLine $line
        }
    }
    if {![eof $channel]} return
    fconfigure $channel -blocking 1
    set failed [catch {close $channel} reason]
    if {!$failed && $::isBuild && ![file isfile $::installerOutput]} {
        set failed 1
        set reason "构建进程未生成输出镜像：$::installerOutput"
    }
    if {!$failed && $::checksum ne ""} {
        if {$::isBuild} {
            set ::mode disk
            loadImage $::installerOutput
            remember $::lastImageFile $::imagePath
        }
        # 读取成功后显示新镜像的分区并记住它。
        if {$successDetail eq $::imagePath} {
            loadImage $::imagePath
            remember $::lastImageFile $::imagePath
        }
        set ::percent 100
        logLine "SHA-256: $::checksum"
        set icon info
        if {[llength $::ejectTarget]} {
            lassign [ejectDisk {*}$::ejectTarget] successDetail icon
        }
        set ::statusText [expr {$::isBuild ? "完成：已生成镜像" : "完成：校验通过"}]
        tk_messageBox -parent . -icon $icon -title "完成" -message $success -detail $successDetail
    } else {
        if {$failed} { logLine $reason }
        set ::statusText "失败"
        alert $failure
    }
    setBusy 0
    refresh
}

proc closeWindow {} {
    if {$::busy} {
        alert "正在处理，请等待完成后再关闭。"
        return
    }
    exit
}

bind .f.device <<ComboboxSelected>> chooseDisk
wm protocol . WM_DELETE_WINDOW closeWindow
# 启动时窗口尚未布局，镜像分区图在尺寸确定后重画。
bind .f.imageMap <Configure> drawImageMap
autoRefresh
restoreImage
