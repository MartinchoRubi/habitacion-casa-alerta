$ErrorActionPreference = "SilentlyContinue"
Set-Location $PSScriptRoot
$port = 8765
$log = Join-Path $PSScriptRoot "watchdog.log"
$tunnelFile = Join-Path $PSScriptRoot "tunnel.json"
$permanent = "https://martinchorubi.github.io/habitacion-casa-alerta/?mode=view"

function Log($m) {
  $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $m
  Add-Content -Path $log -Value $line
  Write-Host $line
}

function Current-Base {
  if (Test-Path $tunnelFile) {
    try {
      $j = Get-Content $tunnelFile -Raw | ConvertFrom-Json
      if ($j.base) { return [string]$j.base }
    } catch {}
  }
  return ""
}

function Set-Base([string]$base) {
  $obj = @{ base = $base; updated = (Get-Date).ToString("o") } | ConvertTo-Json -Compress
  Set-Content -Path $tunnelFile -Value $obj -Encoding UTF8
  @"
window.PUBLIC_BASE = "$base";
window.NTFY_TOPIC = "casa-alerta-corebi-78421";
window.ALERT_EMAIL = "";
"@ | Set-Content -Encoding UTF8 ".\config.js"
  Set-Content -Path ".\LINK.txt" -Value $permanent -Encoding UTF8
}

function Ensure-Server {
  $listening = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
  if (-not $listening) {
    Log "Levantando node server.js"
    if (-not (Test-Path ".\node_modules\ws")) { npm install --omit=dev | Out-Null }
    Start-Process -WindowStyle Hidden -FilePath "node" -ArgumentList "server.js" -WorkingDirectory $PSScriptRoot
    Start-Sleep -Seconds 2
  }
}

function Probe([string]$base) {
  if (-not $base) { return $false }
  try {
    $r = Invoke-WebRequest -Uri ($base.TrimEnd('/') + "/health") -UseBasicParsing -TimeoutSec 12
    return ($r.StatusCode -eq 200)
  } catch { return $false }
}

function Ensure-Tunnel {
  $base = Current-Base
  if (Probe $base) { return }

  Log "Tunel caido — creando uno nuevo"
  Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match "localtunnel" } | ForEach-Object {
    Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
  }

  $out = Join-Path $PSScriptRoot "lt-out.txt"
  Remove-Item $out -Force -ErrorAction SilentlyContinue
  $p = Start-Process -FilePath "npx" -ArgumentList "--yes","localtunnel","--port","$port" -WorkingDirectory $PSScriptRoot -RedirectStandardOutput $out -WindowStyle Hidden -PassThru

  $url = $null
  for ($i = 0; $i -lt 30 -and -not $url; $i++) {
    Start-Sleep -Seconds 1
    if (Test-Path $out) {
      $txt = Get-Content $out -Raw -ErrorAction SilentlyContinue
      if ($txt -match 'https://[a-z0-9-]+\.loca\.lt') { $url = $Matches[0] }
    }
  }

  if ($url) {
    Set-Base $url
    Log "Nuevo tunel: $url"
    try {
      Invoke-WebRequest -Uri "https://ntfy.sh/casa-alerta-corebi-78421" -Method POST -Body ("Camara online. Link fijo: $permanent (relay $url)") -UseBasicParsing -TimeoutSec 10 | Out-Null
    } catch {}
    # Actualiza GitHub Pages (link fijo) con el nuevo tunnel.json
    try {
      git add tunnel.json config.js LINK.txt 2>$null
      git -c user.email="alerta@local" -c user.name="Alerta" commit -m "tunnel update" 2>$null
      git push 2>$null
      Log "tunnel.json publicado en GitHub Pages"
    } catch {
      Log "No pude pushear tunnel.json (git)"
    }
  } else {
    Log "No se obtuvo URL de localtunnel (pid=$($p.Id))"
  }
}

Log "Watchdog activo. LINK FIJO: $permanent"
Ensure-Server
Ensure-Tunnel

while ($true) {
  Ensure-Server
  Ensure-Tunnel
  Start-Sleep -Seconds 25
}
