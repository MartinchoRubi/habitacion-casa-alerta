# Publica el link FIJO gratis en Surge
Set-Location $PSScriptRoot
Write-Host "Publicando https://habitacion-casa-alerta.surge.sh ..."
npx --yes surge . habitacion-casa-alerta.surge.sh
