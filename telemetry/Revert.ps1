#Requires -RunAsAdministrator
# Restores the state recorded by Apply.ps1 in backup.json.
$ErrorActionPreference = 'Continue'
$backupFile = Join-Path $env:LOCALAPPDATA 'dotfiles-backups\telemetry\backup.json'
$b = Get-Content $backupFile -Raw | ConvertFrom-Json

# Reverse order so keys created by Apply are removed after their values
[array]::Reverse($b.Registry)
foreach ($r in $b.Registry) {
    if ($r.Existed) {
        New-ItemProperty -Path $r.Path -Name $r.Name -Value $r.Value -PropertyType $r.Type -Force | Out-Null
    } else {
        Remove-ItemProperty -Path $r.Path -Name $r.Name -ErrorAction SilentlyContinue
        if (-not $r.KeyExisted -and (Test-Path $r.Path)) {
            $k = Get-Item $r.Path
            if ($k.ValueCount -eq 0 -and $k.SubKeyCount -eq 0) { Remove-Item $r.Path }
        }
    }
}
foreach ($s in $b.Services) {
    Set-Service $s.Name -StartupType $s.StartType
    if ($s.Running) { Start-Service $s.Name }
}
foreach ($t in $b.Tasks) {
    if ($t.State -ne 'Disabled') { Enable-ScheduledTask -TaskPath $t.Path -TaskName $t.Name | Out-Null }
}
Rename-Item $backupFile "backup.reverted-$(Get-Date -Format yyyyMMdd-HHmmss).json"
Write-Host 'Reverted.'
