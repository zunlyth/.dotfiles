#Requires -RunAsAdministrator
# Office 16.0 + Windows telemetry/performance tweaks. Every prior value is saved to
# %LOCALAPPDATA%\dotfiles-backups\telemetry\backup.json; Revert.ps1 restores it.
$ErrorActionPreference = 'Stop'
$backupFile = Join-Path $env:LOCALAPPDATA 'dotfiles-backups\telemetry\backup.json'
New-Item (Split-Path $backupFile) -ItemType Directory -Force | Out-Null
if (Test-Path $backupFile) { throw "backup.json already exists - run Revert.ps1 first (or delete it) so the original state isn't overwritten." }
$backup = @{ Registry = @(); Services = @(); Tasks = @() }

function Set-Reg($Path, $Name, $Value, $Type = 'DWord') {
    $exists = Test-Path $Path
    $old = if ($exists) { Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue } else { $null }
    $script:backup.Registry += [pscustomobject]@{
        Path = $Path; Name = $Name; KeyExisted = $exists
        Existed = [bool]$old; Value = if ($old) { $old.$Name } else { $null }
        Type = if ($old) { (Get-Item $Path).GetValueKind($Name).ToString() } else { $Type }
    }
    if (-not $exists) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

function Disable-Svc($Name) {
    $svc = Get-Service $Name -ErrorAction SilentlyContinue
    if (-not $svc) { Write-Warning "Service $Name not found, skipped"; return }
    $script:backup.Services += [pscustomobject]@{ Name = $Name; StartType = $svc.StartType.ToString(); Running = $svc.Status -eq 'Running' }
    Stop-Service $Name -Force -ErrorAction SilentlyContinue
    Set-Service $Name -StartupType Disabled
}

function Disable-Task($Path, $Name) {
    $t = Get-ScheduledTask -TaskPath $Path -TaskName $Name -ErrorAction SilentlyContinue
    if (-not $t) { Write-Warning "Task $Path$Name not found, skipped"; return }
    $script:backup.Tasks += [pscustomobject]@{ Path = $Path; Name = $Name; State = $t.State.ToString() }
    Disable-ScheduledTask -TaskPath $Path -TaskName $Name | Out-Null
}

try {
    # ---------- Office 16.0 (HKCU policies) ----------
    $op = 'HKCU:\Software\Policies\Microsoft\Office\16.0'

    # Diagnostic data
    Set-Reg "$op\common\clienttelemetry" 'SendTelemetry' 3      # 3 = Neither (no optional/required diagnostic data beyond the minimum)
    Set-Reg "$op\common\clienttelemetry" 'DisableTelemetry' 1
    Set-Reg "$op\osm" 'EnableLogging' 0                         # Office Telemetry Agent logging
    Set-Reg "$op\osm" 'EnableUpload' 0
    Set-Reg "$op\common" 'QMEnable' 0                           # Customer Experience Improvement Program
    Set-Reg "$op\common" 'SendCustomerData' 0
    Set-Reg "$op\common" 'UpdateReliabilityData' 0
    Set-Reg "$op\common\ptwatson" 'PTWOptIn' 0                  # Watson crash reporting opt-in

    # Connected experiences (2 = disabled)
    Set-Reg "$op\common\privacy" 'usercontentdisabled' 2        # experiences that analyze content (Designer, Editor, etc.)
    Set-Reg "$op\common\privacy" 'downloadcontentdisabled' 2    # experiences that download online content
    Set-Reg "$op\common\privacy" 'controllerconnectedservicesenabled' 2  # optional connected experiences
    Set-Reg "$op\common\privacy" 'disconnectedstate' 2          # all connected experiences (also blocks OneDrive/SharePoint integration)

    # Feedback and surveys
    Set-Reg "$op\common\feedback" 'enabled' 0
    Set-Reg "$op\common\feedback" 'includescreenshot' 0
    Set-Reg "$op\common\feedback" 'surveyenabled' 0

    # Animations (policy + user setting)
    Set-Reg "$op\common\graphics" 'disableanimations' 1
    Set-Reg 'HKCU:\Software\Microsoft\Office\16.0\Common\Graphics' 'DisableAnimations' 1

    # Skip the start screen
    foreach ($app in 'word', 'excel', 'powerpoint') {
        Set-Reg "$op\$app\options" 'DisableBootToOfficeStart' 1
    }

    # Office scheduled tasks (NOT "Office Automatic Updates 2.0")
    Disable-Task '\Microsoft\Office\' 'Office Feature Updates'
    Disable-Task '\Microsoft\Office\' 'Office Feature Updates Logon'
    Disable-Task '\Microsoft\Office\' 'Office Performance Monitor'

    # ---------- Windows telemetry ----------
    $dc = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'
    Set-Reg $dc 'AllowTelemetry' 0                              # Security level (honoured on Enterprise/LTSC)
    Set-Reg $dc 'DoNotShowFeedbackNotifications' 1
    Set-Reg $dc 'LimitDiagnosticLogCollection' 1
    Set-Reg $dc 'LimitDumpCollection' 1
    Set-Reg $dc 'DisableOneSettingsDownloads' 1
    Set-Reg $dc 'AllowDeviceNameInTelemetry' 0
    Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' 'AllowTelemetry' 0

    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\SQMClient\Windows' 'CEIPEnable' 0
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat' 'AITEnable' 0          # Application Telemetry
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat' 'DisableInventory' 1   # Inventory Collector
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat' 'DisableUAR' 1         # Steps Recorder
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures' 1
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableActivityFeed' 0
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'PublishUserActivities' 0
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'UploadUserActivities' 0

    Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent' 'DisableTailoredExperiencesWithDiagnosticData' 1
    Set-Reg 'HKCU:\Software\Microsoft\Siuf\Rules' 'NumberOfSIUFInPeriod' 0                # feedback prompts: never
    Set-Reg 'HKCU:\Software\Microsoft\InputPersonalization\TrainedDataStore' 'HarvestContacts' 0
    Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'Start_TrackProgs' 0  # app-launch tracking

    Disable-Svc 'DiagTrack'          # Connected User Experiences and Telemetry
    Disable-Svc 'dmwappushservice'   # WAP push routing used by telemetry

    $ae = '\Microsoft\Windows\Application Experience\'
    Disable-Task $ae 'Microsoft Compatibility Appraiser'
    Disable-Task $ae 'ProgramDataUpdater'
    Disable-Task $ae 'MareBackup'
    Disable-Task '\Microsoft\Windows\Customer Experience Improvement Program\' 'Consolidator'
    Disable-Task '\Microsoft\Windows\Customer Experience Improvement Program\' 'UsbCeip'
    Disable-Task '\Microsoft\Windows\Autochk\' 'Proxy'
    Disable-Task '\Microsoft\Windows\DiskDiagnostic\' 'Microsoft-Windows-DiskDiagnosticDataCollector'
    Disable-Task '\Microsoft\Windows\Feedback\Siuf\' 'DmClient'
    Disable-Task '\Microsoft\Windows\Feedback\Siuf\' 'DmClientOnScenarioDownload'
    Disable-Task '\Microsoft\Windows\Windows Error Reporting\' 'QueueReporting'
    Disable-Task '\Microsoft\Windows\PI\' 'Sqm-Tasks'
    Disable-Task '\Microsoft\Windows\Device Information\' 'Device'
    Disable-Task '\Microsoft\Windows\Device Information\' 'Device User'
    Disable-Task '\Microsoft\Windows\Flighting\FeatureConfig\' 'UsageDataFlushing'
    Disable-Task '\Microsoft\Windows\Flighting\FeatureConfig\' 'UsageDataReporting'
    Disable-Task '\Microsoft\Windows\NetTrace\' 'GatherNetworkInfo'
    Disable-Task '\Microsoft\Windows\Power Efficiency Diagnostics\' 'AnalyzeSystem'
}
finally {
    $backup | ConvertTo-Json -Depth 4 | Set-Content $backupFile -Encoding UTF8
    Write-Host "Backup written: $backupFile ($($backup.Registry.Count) values, $($backup.Services.Count) services, $($backup.Tasks.Count) tasks)"
}
