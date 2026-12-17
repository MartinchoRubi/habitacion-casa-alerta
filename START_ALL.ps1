$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $Root

Get-NetTCPConnection -LocalPort 8765 -ErrorAction SilentlyContinue |
  ForEach-Object { if ($_.OwningProcess -gt 0) { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue } }
Start-Sleep -Seconds 1

if (-not (Test-Path (Join-Path $Root "node_modules\ws"))) {
  npm install --omit=dev | Out-Host
}

Start-Process -WindowStyle Hidden -FilePath "node" -ArgumentList "server.js" -WorkingDirectory $Root
Start-Sleep -Seconds 2

$wd = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -match 'watchdog\.ps1' }
if (-not $wd) {
  Start-Process powershell -ArgumentList @("-NoProfile","-ExecutionPolicy","Bypass","-File",(Join-Path $Root "watchdog.ps1")) -WindowStyle Minimized
}

Set-Content -Path (Join-Path $Root "LINK.txt") -Value "https://martinchorubi.github.io/habitacion-casa-alerta/?mode=view" -Encoding UTF8
Start-Process "http://127.0.0.1:8765/?mode=broadcast"
Write-Host "LINK FIJO WhatsApp: https://martinchorubi.github.io/habitacion-casa-alerta/?mode=view"
Write-Host "ntfy topic: casa-alerta-corebi-78421"
