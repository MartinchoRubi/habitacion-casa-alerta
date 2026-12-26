$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$flag = Join-Path $Root ".ACTIVADO"
Remove-Item $flag -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -match 'watchdog\.ps1|camara-vivo\\server\.js|cloudflared|localtunnel|lt\.js' -or ($_.Name -eq 'node.exe' -and $_.CommandLine -match 'server\.js') } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Get-NetTCPConnection -LocalPort 8765 -ErrorAction SilentlyContinue |
  ForEach-Object { if ($_.OwningProcess -gt 0) { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue } }
Write-Host "APAGADO (suspension normal restaurada)"
