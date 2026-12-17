$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $Root

# Matar servidor viejo en 8765
Get-NetTCPConnection -LocalPort 8765 -ErrorAction SilentlyContinue |
  ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 1

if (-not (Test-Path (Join-Path $Root "node_modules\ws"))) {
  npm install --omit=dev | Out-Host
}

Start-Process -WindowStyle Hidden -FilePath "node" -ArgumentList "server.js" -WorkingDirectory $Root
Start-Sleep -Seconds 2

# Túnel fijo
$lt = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -match 'localtunnel.*casa-alerta-corebi' }
if (-not $lt) {
  Start-Process -WindowStyle Hidden -FilePath "npx" -ArgumentList @("--yes","localtunnel","--port","8765","--subdomain","casa-alerta-corebi") -WorkingDirectory $Root
}

# Watchdog
$wd = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -match 'watchdog\.ps1' }
if (-not $wd) {
  Start-Process powershell -ArgumentList @("-NoProfile","-ExecutionPolicy","Bypass","-File",(Join-Path $Root "watchdog.ps1")) -WindowStyle Minimized
}

Set-Content -Path (Join-Path $Root "LINK.txt") -Value "https://casa-alerta-corebi.loca.lt/?mode=view" -Encoding UTF8
Start-Process "http://127.0.0.1:8765/?mode=broadcast"
Write-Host "OK. Transmitiendo en PC. Link celular: https://casa-alerta-corebi.loca.lt/?mode=view"
