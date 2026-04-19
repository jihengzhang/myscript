$timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
Write-Host "Timestamp: $timestamp"

$pingOutput = (& ping -n 1 -w 2000 8.8.8.8 2>&1) | Out-String
Write-Host "Ping output length: $($pingOutput.Length)"
Write-Host "Contains TTL: $($pingOutput -match 'TTL=')"

if ($pingOutput -match "TTL=") {
    $status = "Online"
} else {
    $status = "Offline"
}

Write-Host "Status: $status"
Write-Host "Status type: $($status.GetType().Name)"

$logEntry = "$timestamp,$status"
Write-Host "Log entry: $logEntry"

$logEntry | Out-File -FilePath "test_log.csv" -Encoding UTF8
$writtenContent = Get-Content "test_log.csv"
Write-Host "Written content: $writtenContent"
