#Requires -Version 7
<#
.SYNOPSIS
    Apply the UltraDark Windows Terminal look from this dotfiles repo.

.DESCRIPTION
    1. Installs the Terminal-Icons module (CurrentUser scope) if missing.
    2. Merges windows-terminal/settings.json into Windows Terminal's settings:
         - schemes     : UltraDark + UltraDark (Unfocused) added/updated by name
         - profiles.defaults, actions, keybindings and the other top-level options
           are taken from the repo
         - profiles.list and defaultProfile stay the machine's own (GUIDs differ)
       If Windows Terminal has no settings yet, the repo file is copied as-is.
       The previous settings.json is always backed up next to it first.

    It does NOT touch your PowerShell profile. Prompt features (PSReadLine
    predictions/colors, Terminal-Icons import, ll/la/uptime, telemetry opt-out) now
    live in powershell/Microsoft.PowerShell_profile.ps1, applied by ..\install.ps1.

    The font is CaskaydiaCove Nerd Font Mono. Install it from
    https://github.com/ryanoasis/nerd-fonts/releases (CascadiaCode.zip), otherwise
    Windows Terminal falls back to a default font.

.PARAMETER SkipIcons
    Do not install Terminal-Icons.

.PARAMETER SkipTheme
    Do not touch Windows Terminal settings.

.PARAMETER SettingsPath
    Target settings.json (default: auto-detected Windows Terminal / Preview).

.PARAMETER ThemeSource
    Source settings file or URL (default: ..\windows-terminal\settings.json next to
    this script, else the copy in github.com/zunlyth/.dotfiles).

.EXAMPLE
    .\terminal-config\psprofile.ps1
    irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/terminal-config/psprofile.ps1 | iex
#>
[CmdletBinding()]
param(
    [switch]$SkipIcons,
    [switch]$SkipTheme,
    [string]$SettingsPath,
    [string]$ThemeSource
)

$ErrorActionPreference = 'Stop'
$rawBase = 'https://raw.githubusercontent.com/zunlyth/.dotfiles/main'

# --- Terminal-Icons ----------------------------------------------------------
if (-not $SkipIcons) {
    if (Get-Module -ListAvailable -Name Terminal-Icons) {
        Write-Host '  ok         Terminal-Icons already installed'
    } else {
        Write-Host '  installing Terminal-Icons...'
        Install-Module -Name Terminal-Icons -Repository PSGallery -Scope CurrentUser -Force
        Write-Host '  installed  Terminal-Icons'
    }
}

if ($SkipTheme) { return }

# --- Locate source theme -----------------------------------------------------
if (-not $ThemeSource) {
    $local = if ($PSScriptRoot) { Join-Path $PSScriptRoot '..\windows-terminal\settings.json' } else { $null }
    $ThemeSource = if ($local -and (Test-Path $local)) { (Resolve-Path $local).Path }
                   else { "$rawBase/windows-terminal/settings.json" }
}
$sourceText = if ($ThemeSource -match '^https?://') {
    (Invoke-WebRequest -Uri $ThemeSource -UseBasicParsing).Content
} else {
    Get-Content -Path $ThemeSource -Raw
}
$source = $sourceText | ConvertFrom-Json     # pwsh 7 accepts the // comments

# --- Locate target settings.json ---------------------------------------------
if (-not $SettingsPath) {
    $candidates = @(
        "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json",
        "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json",
        "$env:LOCALAPPDATA\Microsoft\Windows Terminal\settings.json"
    )
    $SettingsPath = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $SettingsPath) {
        Write-Warning 'Windows Terminal settings.json not found - open Windows Terminal once, then re-run.'
        return
    }
}

if (-not (Test-Path $SettingsPath)) {
    New-Item -ItemType Directory -Force -Path (Split-Path $SettingsPath -Parent) | Out-Null
    Set-Content -Path $SettingsPath -Value $sourceText -Encoding utf8NoBOM
    Write-Host "  installed  Windows Terminal settings (fresh copy) -> $SettingsPath"
    return
}

# --- Merge into the existing settings ----------------------------------------
$backup = "$SettingsPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
Copy-Item $SettingsPath $backup
Write-Host "  backed up  $backup"

$target = Get-Content -Path $SettingsPath -Raw | ConvertFrom-Json

# schemes: add or replace by name, keep the user's other schemes
$schemes = @($target.schemes)
foreach ($s in $source.schemes) {
    $schemes = @($schemes | Where-Object { $_.name -ne $s.name }) + $s
}
$target | Add-Member -NotePropertyName schemes -NotePropertyValue $schemes -Force

# everything except machine-specific keys comes from the repo
$skip = '$help', '$schema', 'profiles', 'schemes', 'defaultProfile'
foreach ($p in $source.PSObject.Properties) {
    if ($p.Name -in $skip) { continue }
    $target | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force
}
$target.profiles | Add-Member -NotePropertyName defaults -NotePropertyValue $source.profiles.defaults -Force

$target | ConvertTo-Json -Depth 100 | Set-Content -Path $SettingsPath -Encoding utf8NoBOM
Write-Host "  applied    UltraDark theme -> $SettingsPath"
Write-Host '  Restart Windows Terminal if it was open.'
