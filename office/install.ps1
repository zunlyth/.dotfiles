<#
.SYNOPSIS
    Apply the Microsoft 365 (Word / PowerPoint) user setup: English + Spanish (Latin America)
    proofing, the bilingual-proofing add-ins, an empty Normal.dotm style gallery and the
    "Tesis Académica" template.

.DESCRIPTION
    User scope, no admin. Word and PowerPoint must be closed. Telemetry lives separately in
    ..\telemetry (needs admin).

    The Spanish proofing tools cannot be installed from here (Click-to-Run rejects scripted
    ProofingTools installs on retail builds); this script checks for them and stops with the
    manual steps if they're missing.

.PARAMETER Skip
    Steps to skip: Languages, AddIns, NormalStyles, Tesis.

.EXAMPLE
    .\office\install.ps1
    .\office\install.ps1 -Skip NormalStyles
#>
[CmdletBinding()]
param(
    [ValidateSet('Languages', 'AddIns', 'NormalStyles', 'Tesis')]
    [string[]]$Skip = @()
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot

if (Get-Process WINWORD, POWERPNT -ErrorAction SilentlyContinue) { throw 'Close Word and PowerPoint first.' }

$c2r = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue
if (-not $c2r) { throw 'Microsoft 365 (Click-to-Run) not found.' }
$proof = Join-Path $c2r.InstallationPath 'root\Office16\PROOF\MSSP7ES.LEX'

Write-Host "`n=== office setup ($($c2r.ProductReleaseIds) $($c2r.VersionToReport)) ===`n"

if ('Languages' -notin $Skip) {
    Write-Host '[ languages ]'
    if (-not (Test-Path $proof)) {
        Write-Warning @'
Spanish proofing tools are not installed. Install them manually, then re-run:
  1. support.microsoft.com -> "Language Accessory Pack for Microsoft 365"
     -> Spanish (Mexico) -> 64-bit; run it with Office closed.
  2. Word -> File -> Options -> Language -> Add a language -> Spanish (Latin America).
'@
        return
    }
    Write-Host '      ok         Spanish proofing tools present'
    # Editing languages as Word's Language dialog writes them (shared by all Office apps)
    $k = 'HKCU:\Software\Microsoft\Office\16.0\Common\LanguageResources\EnabledEditingLanguages'
    New-Item $k -Force | Out-Null
    $langs = [ordered]@{ 'en-GB' = 1; 'en-US' = 2; 'es-es' = 1; 'es-419' = 3 }
    foreach ($l in $langs.Keys) { New-ItemProperty $k -Name $l -Value $langs[$l] -PropertyType DWord -Force | Out-Null }
    New-ItemProperty (Split-Path $k) -Name PreferredEditingLanguage -Value 'en-GB' -PropertyType String -Force | Out-Null
    Write-Host "      set        editing languages: $($langs.Keys -join ', ') (preferred en-GB)"
}

if ('AddIns' -notin $Skip) {
    Write-Host "`n[ bilingual-proofing add-ins ]"
    & (Join-Path $here 'bilingual-proofing\Install.ps1')
}

if ('NormalStyles' -notin $Skip) {
    Write-Host "`n[ Normal.dotm style gallery ]"
    & (Join-Path $here 'normal\Hide-BuiltInStyles.ps1')
}

if ('Tesis' -notin $Skip) {
    Write-Host "`n[ Tesis Académica template ]"
    & (Join-Path $here 'templates\Build-TesisTemplate.ps1')
}

Write-Host "`n  Done. Word: File -> New -> Personal -> Tesis Académica."
