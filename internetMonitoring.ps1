# internetMonitoring.ps1
# 每20秒通过 ping 8.8.8.8 探测网络状态，结果保存到 internetLog.csv
# 用法:
#   .\internetMonitoring.ps1 -Start    # 后台启动（关闭终端不退出）
#   .\internetMonitoring.ps1 -Stop     # 停止后台进程
#   .\internetMonitoring.ps1 -Status   # 查看运行状态
#   .\internetMonitoring.ps1           # 前台运行

param(
    [string]$LogFile = "$PSScriptRoot\internetLog.csv",
    [int]$IntervalSeconds = 20,
    [string]$Target = "8.8.8.8",
    [switch]$Start,    # 以后台隐藏进程方式启动
    [switch]$Stop,     # 停止后台进程
    [switch]$Status    # 查看后台进程状态
)

$PidFile = "$PSScriptRoot\internetMonitor.pid"

# ── Stop ──────────────────────────────────────────────────────────────────────
if ($Stop) {
    if (Test-Path $PidFile) {
        $savedPid = Get-Content $PidFile -Raw | ForEach-Object { $_.Trim() }
        $proc = Get-Process -Id $savedPid -ErrorAction SilentlyContinue
        if ($proc) {
            Stop-Process -Id $savedPid -Force
            Write-Host "Internet monitor stopped (PID $savedPid)."
        } else {
            Write-Host "No running process found for PID $savedPid."
        }
        Remove-Item $PidFile -Force
    } else {
        Write-Host "No PID file found. Monitor may not be running."
    }
    return
}

# ── Status ────────────────────────────────────────────────────────────────────
if ($Status) {
    if (Test-Path $PidFile) {
        $savedPid = Get-Content $PidFile -Raw | ForEach-Object { $_.Trim() }
        $proc = Get-Process -Id $savedPid -ErrorAction SilentlyContinue
        if ($proc) {
            Write-Host "Internet monitor is RUNNING (PID $savedPid, Started: $($proc.StartTime))."
        } else {
            Write-Host "Internet monitor is NOT running (stale PID file: $savedPid)."
        }
    } else {
        Write-Host "Internet monitor is NOT running."
    }
    return
}

# ── Start (detached background process) ──────────────────────────────────────
if ($Start) {
    # 先清理所有残留的同名后台进程
    $scriptName = [System.IO.Path]::GetFileName($MyInvocation.MyCommand.Path)
    Get-CimInstance Win32_Process | Where-Object {
        $_.CommandLine -like "*$scriptName*" -and $_.ProcessId -ne $PID
    } | ForEach-Object {
        Write-Host "Stopping existing monitor (PID $($_.ProcessId))..."
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }

    $scriptPath = $MyInvocation.MyCommand.Path
    $args = "-NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`" " +
            "-LogFile `"$LogFile`" -IntervalSeconds $IntervalSeconds -Target $Target"

    $proc = Start-Process -FilePath "powershell.exe" `
                          -ArgumentList $args `
                          -WindowStyle Hidden `
                          -PassThru

    $proc.Id | Out-File -FilePath $PidFile -Encoding UTF8 -Force
    Write-Host "Internet monitor started in background (PID $($proc.Id))."
    Write-Host "Log file : $LogFile"
    Write-Host "Stop with: .\internetMonitoring.ps1 -Stop"
    return
}

# ── Foreground / worker loop ──────────────────────────────────────────────────

# 记录自身 PID（当由 -Start 启动时已由父进程写入，此处仅前台模式使用）
if (-not (Test-Path $PidFile)) {
    $PID | Out-File -FilePath $PidFile -Encoding UTF8 -Force
}

# 初始化 CSV 文件（写入标题行）
if (-not (Test-Path $LogFile)) {
    "TIME,InternetStatus,ResponseTime(ms),DownloadSpeed(Mbps)" | Out-File -FilePath $LogFile -Encoding UTF8
}

while ($true) {
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

    $pingOutput = (& ping -n 1 -w 2000 $Target 2>&1) | Out-String
    
    if ($pingOutput -match "TTL=") {
        $internetStatus = "Online"
        # 提取响应时间，匹配 "time=123ms" 或 "time<1ms"
        if ($pingOutput -match "time[=<](\d+)ms") {
            $responseTime = $matches[1]
        } elseif ($pingOutput -match "time<1ms") {
            $responseTime = "<1"
        } else {
            $responseTime = 0
        }
        
        # 测试下载速度 - 下载一个小文件（约1MB）
        try {
            $testUrl = "http://cachefly.cachefly.net/1mb.test"  # 1MB 测试文件
            $startTime = Get-Date
            $webClient = New-Object System.Net.WebClient
            $webClient.DownloadData($testUrl) | Out-Null
            $endTime = Get-Date
            $duration = ($endTime - $startTime).TotalSeconds
            
            if ($duration -gt 0) {
                # 1 MB = 8 Mbits, 速度 = 8 / 秒数
                $downloadSpeed = [math]::Round(8 / $duration, 2)
            } else {
                $downloadSpeed = 0
            }
            $webClient.Dispose()
        } catch {
            $downloadSpeed = 0
        }
    } else {
        $internetStatus = "Offline"
        $responseTime = 0
        $downloadSpeed = 0
    }

    "$timestamp,$internetStatus,$responseTime,$downloadSpeed" | Out-File -FilePath $LogFile -Encoding UTF8 -Append

    Start-Sleep -Seconds $IntervalSeconds
}
