# Resiliencia: servidor local + tunel con subdominio fijo
$ErrorActionPreference = "SilentlyContinue"
Set-Location $PSScriptRoot
$port = 8765
$fixedHost = "https://habitacion-casa-alerta.loca.lt"

function Ensure-Server {
  $listening = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
  if (-not $listening) {
    Write-Host "[watchdog] Levantando servidor :$port"
    Start-Process -WindowStyle Hidden -FilePath "python" -ArgumentList "-m","http.server","$port","--bind","0.0.0.0" -WorkingDirectory $PSScriptRoot
    Start-Sleep -Seconds 2
  }
}

function Ensure-Tunnel {
  $ok = $false
  try {
    $r = Invoke-WebRequest -Uri $fixedHost -UseBasicParsing -TimeoutSec 12
    if ($r.StatusCode -eq 200) { $ok = $true }
  } catch {}
  if (-not $ok) {
    Write-Host "[watchdog] Tunel caido — relanzando localtunnel fijo..."
    Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object { $_.CommandLine -match 'localtunnel' } | ForEach-Object {
      Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }
    Start-Process -WindowStyle Hidden -FilePath "npx" -ArgumentList "--yes","localtunnel","--port","$port","--subdomain","habitacion-casa-alerta" -WorkingDirectory $PSScriptRoot
    Start-Sleep -Seconds 6
  }
}

@"
window.PUBLIC_BASE = "$fixedHost";
window.FIXED_ROOM = "habitacion-casa-alerta";
window.NTFY_TOPIC = "casa-alerta-corebi-78421";
window.ALERT_EMAIL = "";
"@ | Set-Content -Encoding UTF8 ".\config.js"

Write-Host "LINK FIJO: $fixedHost/?room=habitacion-casa-alerta"
Write-Host "PC transmite: $fixedHost/?broadcast=1"
Write-Host "Clave loca.lt (si pide): mirá https://loca.lt/mytunnelpassword desde esta PC"
Write-Host "Push gratis: app ntfy -> topic casa-alerta-corebi-78421"

while ($true) {
  Ensure-Server
  Ensure-Tunnel
  Start-Sleep -Seconds 20
}
