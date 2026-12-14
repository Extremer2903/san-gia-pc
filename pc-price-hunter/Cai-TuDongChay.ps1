param(
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$appDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$startupDir = [Environment]::GetFolderPath('Startup')
$vbsPath = Join-Path $startupDir 'PCPriceHunter_AutoStart.vbs'
$serverPs1 = Join-Path $appDir 'src\server.ps1'

if ($Uninstall) {
    if (Test-Path -LiteralPath $vbsPath) { Remove-Item -LiteralPath $vbsPath -Force }
    Write-Output "Đã gỡ tự động khởi động ($vbsPath)."
    exit 0
}

$vbsContent = @"
Set WshShell = CreateObject("WScript.Shell")
WshShell.Run "powershell.exe -WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File ""$serverPs1"" -Port 8787", 0, False
"@
[System.IO.File]::WriteAllText($vbsPath, $vbsContent, [System.Text.Encoding]::ASCII)

# Launch immediately if port 8787 is not already listening
$alive = $false
try {
    $h = Invoke-RestMethod -Uri 'http://127.0.0.1:8787/api/health' -TimeoutSec 2
    if ($h.ok) { $alive = $true }
} catch {}

if (-not $alive) {
    Start-Process -FilePath 'wscript.exe' -ArgumentList "`"$vbsPath`""
}

Write-Output "Đã cài tự chạy ngầm khi đăng nhập Windows (không cần Admin): $vbsPath"
Write-Output "Mở http://127.0.0.1:8787 trên trình duyệt để xem giao diện và nhập Bot Token Telegram."
