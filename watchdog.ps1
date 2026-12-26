# Watchdog blindado: solo corre mientras exista .ACTIVADO.
# 1) Mantiene la PC despierta (sin suspension ni pantalla apagada) mientras esta activo.
# 2) NO mata cloudflared ante microcortes; solo recrea si murio el proceso o fallo 6 veces (~2 min).
# 3) Si rota el tunel, publica tunnel.json en GitHub para que el link fijo siga vivo sin cambiar de URL.
$ErrorActionPreference = "SilentlyContinue"
Set-Location $PSScriptRoot
$flag = Join-Path $PSScriptRoot ".ACTIVADO"
if (-not (Test-Path $flag)) { exit 0 }

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class PowerKeepAwake {
  [DllImport("kernel32.dll", SetLastError = true)]
  public static extern uint SetThreadExecutionState(uint esFlags);
}
"@ -ErrorAction SilentlyContinue

$ES_CONTINUOUS = [uint32]2147483648
$ES_SYSTEM_REQUIRED = [uint32]1
$ES_DISPLAY_REQUIRED = [uint32]2
$AWAKE_FLAGS = $ES_CONTINUOUS -bor $ES_SYSTEM_REQUIRED -bor $ES_DISPLAY_REQUIRED

function Keep-Awake {
  try { [PowerKeepAwake]::SetThreadExecutionState($AWAKE_FLAGS) | Out-Null } catch {}
}

function Release-Awake {
  try { [PowerKeepAwake]::SetThreadExecutionState($ES_CONTINUOUS) | Out-Null } catch {}
}

$port = 8765
$log = Join-Path $PSScriptRoot "watchdog.log"
$tunnelFile = Join-Path $PSScriptRoot "tunnel.json"
$permanent = "https://martinchorubi.github.io/habitacion-casa-alerta/?mode=view"
$failCount = 0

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

function Publish-Base([string]$base) {
  $obj = @{ base = $base; updated = (Get-Date).ToString("o") } | ConvertTo-Json -Compress
  Set-Content -Path $tunnelFile -Value $obj -Encoding UTF8
  Set-Content -Path (Join-Path $PSScriptRoot "LINK.txt") -Value $permanent -Encoding UTF8
  try {
    git add tunnel.json LINK.txt 2>$null
    git -c user.email="alerta@local" -c user.name="Alerta" commit -m "tunnel update" 2>$null
    git push origin master 2>$null
    Log "tunnel.json publicado en GitHub"
  } catch {
    Log "No se pudo pushear tunnel.json"
  }
}

function Ensure-Server {
  if (-not (Test-Path $flag)) { Release-Awake; exit 0 }
  $ok = $false
  try {
    $r = Invoke-WebRequest -Uri "http://127.0.0.1:$port/health" -UseBasicParsing -TimeoutSec 4
    $ok = ($r.StatusCode -eq 200)
  } catch { $ok = $false }
  if ($ok) { return }
  Log "Relay caido — reiniciando node"
  Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue |
    ForEach-Object { if ($_.OwningProcess -gt 0) { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue } }
  Start-Sleep -Seconds 1
  if (-not (Test-Path ".\node_modules\ws")) { npm install --omit=dev | Out-Null }
  Start-Process -WindowStyle Hidden -FilePath "node" -ArgumentList "server.js" -WorkingDirectory $PSScriptRoot
  Start-Sleep -Seconds 2
}

function Probe([string]$base) {
  if (-not $base) { return $false }
  $health = $base.TrimEnd('/') + "/health"
  try {
    $out = & curl.exe -s -m 12 --doh-url "https://1.1.1.1/dns-query" $health
    if ($out -match '"ok"\s*:\s*true') { return $true }
  } catch {}
  try {
    $r = Invoke-WebRequest -Uri $health -UseBasicParsing -TimeoutSec 10
    return ($r.StatusCode -eq 200)
  } catch { return $false }
}

function Ensure-Tunnel {
  if (-not (Test-Path $flag)) { Release-Awake; exit 0 }
  $cfProc = Get-Process -Name "cloudflared" -ErrorAction SilentlyContinue
  $base = Current-Base

  if ($cfProc -and (Probe $base)) {
    $script:failCount = 0
    return
  }

  if ($cfProc) {
    $script:failCount++
    # Tolera microcortes de red: cloudflared reconecta solo el mismo link
    if ($script:failCount -lt 6) {
      Log "Probe fallo $($script:failCount)/6 — esperando reconexion propia"
      return
    }
  }

  Log "Tunel caido — creando uno nuevo"
  $url = $null
  $cf = "C:\Program Files (x86)\cloudflared\cloudflared.exe"
  if (Test-Path $cf) {
    Get-Process -Name "cloudflared" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    $cfLog = Join-Path $PSScriptRoot "cf-out.txt"
    Remove-Item $cfLog -Force -ErrorAction SilentlyContinue
    Start-Process -FilePath $cf -ArgumentList "tunnel","--url","http://127.0.0.1:$port","--protocol","http2" -WorkingDirectory $PSScriptRoot -RedirectStandardError $cfLog -WindowStyle Hidden | Out-Null
    for ($i = 0; $i -lt 30 -and -not $url; $i++) {
      Start-Sleep -Seconds 1
      if (Test-Path $cfLog) {
        $txt = Get-Content $cfLog -Raw -ErrorAction SilentlyContinue
        if ($txt -match 'https://[a-z0-9.-]+\.trycloudflare\.com') { $url = $Matches[0] }
      }
    }
  }

  if ($url) {
    for ($j = 0; $j -lt 6; $j++) {
      if (Probe $url) {
        Publish-Base $url
        $script:failCount = 0
        Log "Nuevo tunel estable: $url"
        return
      }
      Start-Sleep -Seconds 2
    }
  }
  Log "No se obtuvo URL de tunel estable"
}

Keep-Awake
Log "Watchdog blindado activo (PC sin suspension hasta APAGAR)"
Ensure-Server
Ensure-Tunnel

try {
  while ($true) {
    if (-not (Test-Path $flag)) { break }
    Keep-Awake
    Ensure-Server
    Ensure-Tunnel
    Start-Sleep -Seconds 20
  }
} finally {
  Release-Awake
  Log "Watchdog detenido — suspension normal restaurada"
}
