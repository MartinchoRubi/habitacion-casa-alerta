# Instala tarea al iniciar sesión Windows (resiliencia al reiniciar la PC)
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$Root\START_ALL.ps1`""
$Trigger = New-ScheduledTaskTrigger -AtLogOn
$Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
Register-ScheduledTask -TaskName "CamaraAlertaCasa" -Action $Action -Trigger $Trigger -Settings $Settings -Force | Out-Null
Write-Host "OK: se iniciara solo al iniciar sesion (tarea CamaraAlertaCasa)"
