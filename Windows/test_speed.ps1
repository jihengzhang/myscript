# 测试下载速度
$testUrl = "http://cachefly.cachefly.net/1mb.test"
Write-Host "Testing download speed..."

try {
    $startTime = Get-Date
    $webClient = New-Object System.Net.WebClient
    $data = $webClient.DownloadData($testUrl)
    $endTime = Get-Date
    $duration = ($endTime - $startTime).TotalSeconds
    
    Write-Host "Downloaded: $($data.Length) bytes"
    Write-Host "Duration: $duration seconds"
    
    if ($duration -gt 0) {
        $downloadSpeed = [math]::Round(8 / $duration, 2)
        Write-Host "Download Speed: $downloadSpeed Mbps"
    }
    $webClient.Dispose()
} catch {
    Write-Host "Error: $_"
}
