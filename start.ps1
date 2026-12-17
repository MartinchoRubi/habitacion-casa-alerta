$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
$port = 8765

Write-Host "Iniciando servidor local en http://127.0.0.1:$port ..."
$server = Start-Process -PassThru -WindowStyle Hidden -FilePath "python" -ArgumentList "-m","http.server",$port,"--bind","127.0.0.1"
Start-Sleep -Seconds 1

Write-Host "Abriendo tunel publico (puede pedir un clic la primera vez)..."
npx --yes localtunnel --port $port
