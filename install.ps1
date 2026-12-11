<#
.SYNOPSIS
    Apply this dotfiles repo to the current Windows machine.

.DESCRIPTION
    Copies/merges configuration into place, backing up every file it replaces to
    %LOCALAPPDATA%\dotfiles-backups\<timestamp>\. Safe to re-run: files whose hash
    already matches are left alone.

    Never touches credentials - see README.md for the excluded files.

.PARAMETER SkipEnv
    Do not modify user environment variables (PATH, GHIDRA_INSTALL_DIR).

.EXAMPLE
    .\install.ps1
#>
[CmdletBinding()]
param(
    [switch]$SkipEnv,
    [string]$GitName,       # git identity for THIS machine (asked interactively if missing)
    [string]$GitEmail,
    [switch]$SkipGit        # leave ~/.gitconfig completely alone
)

$ErrorActionPreference = 'Stop'
$repo    = $PSScriptRoot
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$backup  = Join-Path $env:LOCALAPPDATA "dotfiles-backups\$stamp"
$changed = [System.Collections.Generic.List[string]]::new()

$docs     = [Environment]::GetFolderPath('MyDocuments')
$homeDir  = $env:USERPROFILE
$appData  = $env:APPDATA
$localApp = $env:LOCALAPPDATA

function Backup-Existing {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return }
    New-Item -ItemType Directory -Force -Path $backup | Out-Null
    $flat = ($Path -replace '^[A-Za-z]:\\', '') -replace '[\\/:*?"<>|]', '_'
    Copy-Item $Path (Join-Path $backup "$flat.bak") -Force
    Write-Host "      backed up -> $backup\$flat.bak"
}

function Install-Config {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Target,
        [Parameter(Mandatory)][string]$Label
    )
    if (-not (Test-Path $Source)) { Write-Warning "missing source for ${Label}: $Source"; return }

    $dir = Split-Path $Target -Parent
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }

    if ((Test-Path $Target) -and
        ((Get-FileHash $Source).Hash -eq (Get-FileHash $Target).Hash)) {
        Write-Host "      unchanged  $Label"
        return
    }
    Backup-Existing $Target
    Copy-Item $Source $Target -Force
    $changed.Add($Label)
    Write-Host "      installed  $Label -> $Target"
}

function Get-GitBashPath {
    $candidates = @(
        (Join-Path $localApp 'mise\installs\github-git-for-windows-git\latest\bin\bash.exe'),
        'C:\Program Files\Git\bin\bash.exe'
    )
    foreach ($c in $candidates) { if (Test-Path $c) { return $c } }
    $cmd = Get-Command bash.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Install-ClaudeSettings {
    $tpl  = Join-Path $repo 'claude\settings.json.template'
    $dest = Join-Path $homeDir '.claude\settings.json'
    if (-not (Test-Path $tpl)) { Write-Warning 'claude template missing'; return }

    $gitBash = Get-GitBashPath
    if (-not $gitBash) {
        Write-Warning 'bash.exe not found - the Bash tool path will be left blank.'
        $gitBash = ''
    }
    # backslashes must be escaped to stay valid JSON
    $rendered = (Get-Content $tpl -Raw).Replace('{{CLAUDE_CODE_GIT_BASH_PATH}}', $gitBash.Replace('\', '\\'))
    $incoming = $rendered | ConvertFrom-Json

    if (Test-Path $dest) {
        # merge: keep keys Claude Code added itself (theme, plugins, ...)
        $current = Get-Content $dest -Raw | ConvertFrom-Json
        foreach ($p in $incoming.PSObject.Properties) {
            $current | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force
        }
        $merged = $current
    } else {
        $merged = $incoming
    }

    $dir = Split-Path $dest -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    Backup-Existing $dest
    ($merged | ConvertTo-Json -Depth 20) + "`n" | Set-Content -Path $dest -Encoding utf8 -NoNewline
    $changed.Add('claude settings.json')
    Write-Host "      installed  claude settings.json -> $dest (bash: $gitBash)"
}

function Add-UserPathEntry {
    param([string]$Entry, [string]$Label)
    if (-not (Test-Path $Entry)) { Write-Host "      skipped    $Label (not installed yet: $Entry)"; return }
    $key  = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    $raw  = $key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $kind = $key.GetValueKind('Path')
    $parts = @($raw -split ';' | Where-Object { $_ -ne '' })
    if ($parts -contains $Entry) {
        $key.Close(); Write-Host "      ok         $Label already on PATH"; return
    }
    $key.SetValue('Path', (($Entry + ';' + ($parts -join ';'))), $kind)
    $key.Close()
    $changed.Add("PATH: $Label")
    Write-Host "      added      $Label -> $Entry"
}

function Set-UserVariable {
    param([string]$Name, [string]$Value)
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    $current = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    if ($current -eq $Value) { $key.Close(); Write-Host "      ok         $Name already set"; return }
    $key.SetValue($Name, $Value, 'String')
    $key.Close()
    $changed.Add("env: $Name")
    Write-Host "      set        $Name = $Value"
}

function Send-EnvChange {
    if (-not ('Win32.NativeMethods' -as [type])) {
        Add-Type -Namespace Win32 -Name NativeMethods -MemberDefinition @'
[DllImport("user32.dll", SetLastError=true, CharSet=CharSet.Auto)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@
    }
    $r = [UIntPtr]::Zero
    [void][Win32.NativeMethods]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$r)
}

function Initialize-HerdrShell {
    # herdr starts panes with $SHELL and, on Windows, falls back to Windows PowerShell 5.1, which never reads the
    # PowerShell 7 profile (no mise PATH, no starship, no PSReadLine setup). Point it at pwsh with a managed block.
    $cfg = Join-Path $appData 'herdr\config.toml'
    if (-not (Test-Path $cfg)) { Write-Host '      skipped    herdr pane shell (no herdr config yet)'; return }
    if (-not (Get-Command pwsh -ErrorAction Ignore)) {
        Write-Host '      skipped    herdr pane shell (PowerShell 7 is not installed yet; re-run after .\setup.ps1 default)'; return
    }
    $begin = '# >>> windows shell (install.ps1) >>>'
    $end   = '# <<< windows shell (install.ps1) <<<'
    $block = "$begin`n[terminal]`ndefault_shell = `"pwsh`"`n$end`n"
    $text  = (Get-Content -Path $cfg -Raw) -replace "`r`n", "`n"
    $rx    = [regex]::new('(?s)' + [regex]::Escape($begin) + '.*?' + [regex]::Escape($end) + "`n?")
    $rest  = $rx.Replace($text, '')
    if ($rest -match '(?m)^\[terminal\]') {
        Write-Warning "herdr config already has its own [terminal] table: set  default_shell = `"pwsh`"  there yourself ($cfg)"; return
    }
    $new = if ($rx.IsMatch($text)) { $rx.Replace($text, { param($m) $block }, 1) } else { $text.TrimEnd("`n") + "`n`n" + $block }
    if ($new -eq $text) { Write-Host '      unchanged  herdr panes already start PowerShell 7'; return }
    Backup-Existing $cfg
    [IO.File]::WriteAllText($cfg, $new, (New-Object Text.UTF8Encoding $false))   # no BOM: herdr parses TOML
    $changed.Add('herdr pane shell')
    Write-Host "      set        herdr panes now start PowerShell 7 -> $cfg"
}

function Test-GitConfigValue {
    # True when the [user] section of $File already has a non-empty $Key (no git needed).
    param([string]$File, [string]$Key)
    if (-not (Test-Path $File)) { return $false }
    $text = Get-Content -Path $File -Raw
    return [bool]($text -match "(?ims)^\[user\][^\[]*?^\s*$Key\s*=\s*\S")
}

function Initialize-GitConfig {
    # ~/.gitconfig stays a real, local file (credentials, identity). It only gets an
    # [include] of the shared settings in this repo; the name/email are asked for here
    # and never written into the repo.
    $cfg    = Join-Path $homeDir '.gitconfig'
    $shared = (Join-Path $repo 'git\.gitconfig').Replace('\', '/')
    if (-not (Test-Path (Join-Path $repo 'git\.gitconfig'))) { Write-Warning 'git\.gitconfig missing in repo'; return }

    $text = if (Test-Path $cfg) { Get-Content -Path $cfg -Raw } else { '' }
    if ($text -notmatch [regex]::Escape($shared)) {
        if ($text) { Backup-Existing $cfg }
        $sep = if ($text -and -not $text.EndsWith("`n")) { "`n" } else { '' }
        Set-Content -Path $cfg -Value ($text + $sep + "[include]`n`tpath = $shared`n") -Encoding utf8 -NoNewline
        $changed.Add('git include')
        Write-Host "      added      shared git settings -> $cfg (include $shared)"
    } else {
        Write-Host '      unchanged  git include already present'
    }

    $haveName  = Test-GitConfigValue $cfg 'name'
    $haveEmail = Test-GitConfigValue $cfg 'email'
    if ($haveName -and $haveEmail) { Write-Host '      ok         git identity already set'; return }

    $interactive = [Environment]::UserInteractive -and -not [Console]::IsInputRedirected
    if (-not $haveName)  { if (-not $GitName  -and $interactive) { $script:GitName  = Read-Host '      Git name for this machine (blank to skip)' } }
    if (-not $haveEmail) { if (-not $GitEmail -and $interactive) { $script:GitEmail = Read-Host '      Git email for this machine (blank to skip)' } }

    $lines = @()
    if (-not $haveName  -and $GitName)  { $lines += "`tname = $GitName" }
    if (-not $haveEmail -and $GitEmail) { $lines += "`temail = $GitEmail" }
    if ($lines) {
        Add-Content -Path $cfg -Value ("[user]`n" + ($lines -join "`n") + "`n") -Encoding utf8 -NoNewline
        $changed.Add('git identity')
        Write-Host "      set        git identity in $cfg (local only)"
    }
    if (($haveName -or $GitName) -and ($haveEmail -or $GitEmail)) { return }
    Write-Warning 'git identity is not complete. Set it with:  git config --global user.name "Your Name" ; git config --global user.email you@example.com'
}

# --- log of this run (everything printed below, including prompts) -------------------------
$logDir  = Join-Path $localApp 'dotfiles-logs'
$logFile = Join-Path $logDir "install-$stamp.log"
$transcribing = $false
try {
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    Start-Transcript -Path $logFile -Append | Out-Null
    $transcribing = $true
} catch { Write-Warning "could not start the log file: $($_.Exception.Message)" }

function Test-Prerequisites {
    # Things this script cannot fix itself: say what is missing, what it affects and how to fix it.
    $script:prereqCount = 0
    function Warn-Missing([string]$What, [string]$Affects, [string]$Fix) {
        $script:prereqCount++
        Write-Host "      MISSING    $What" -ForegroundColor Yellow
        Write-Host "                 affects: $Affects"
        Write-Host "                 fix:     $Fix"
    }
    Write-Host '[ prerequisites ]'
    if (-not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
        Warn-Missing 'PowerShell 7 (pwsh)' 'the profile installed below lives in Documents\PowerShell and only loads in PowerShell 7' `
            'run .\setup.ps1 default (installs it through mise) or: winget install --id Microsoft.PowerShell'
    }
    if ($PSVersionTable.PSVersion.Major -lt 7) {
        Write-Host '      note       this script is running in Windows PowerShell 5.1; open PowerShell 7 to use the installed profile'
    }
    if (-not (Get-Command mise -ErrorAction SilentlyContinue) -and -not (Test-Path (Join-Path $localApp 'Programs\mise\bin\mise.exe'))) {
        Warn-Missing 'mise' 'tools from mise/config.toml cannot be installed; the config is still copied' `
            'run .\bootstrap\mise.ps1 (or the get.ps1 one-liner), then .\bootstrap\install-tools.ps1'
    }
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Write-Host '      note       git is not installed yet; the git identity is written to ~/.gitconfig without it'
    }
    if ($script:prereqCount -eq 0) { Write-Host '      ok         PowerShell 7 and mise found' }
    return $script:prereqCount
}

Write-Host "`n=== dotfiles install ($repo) ==="
Write-Host "  backups: $backup"
if ($transcribing) { Write-Host "  log:     $logFile" }
Write-Host ''
$prereqWarnings = Test-Prerequisites
Write-Host ''

Write-Host '[ configs ]'
Install-Config (Join-Path $repo 'mise\config.toml')            (Join-Path $homeDir '.config\mise\config.toml') 'mise config.toml'
Install-Config (Join-Path $repo 'mise\extract-git-full.py')    (Join-Path $homeDir '.config\mise\extract-git-full.py') 'mise git extractor'
# Running mise inside this repo would otherwise stop with "config files are not trusted".
$miseExe = (Get-Command mise -ErrorAction Ignore).Source
if (-not $miseExe) { $miseExe = Join-Path $localApp 'Programs\mise\bin\mise.exe' }
if (Test-Path $miseExe) {
    & $miseExe trust (Join-Path $repo 'mise\config.toml') *> $null
    & $miseExe trust (Join-Path $homeDir '.config\mise\config.toml') *> $null
    Write-Host '      trusted    mise config (repo and ~/.config/mise)'
}
if (-not $SkipGit) { Initialize-GitConfig }
Install-Config (Join-Path $repo 'powershell\Microsoft.PowerShell_profile.ps1') (Join-Path $docs 'PowerShell\Microsoft.PowerShell_profile.ps1') 'pwsh profile'
Install-Config (Join-Path $repo 'herdr\config.toml')           (Join-Path $appData 'herdr\config.toml') 'herdr config.toml'
Initialize-HerdrShell
Install-Config (Join-Path $repo 'starship\starship.toml')      (Join-Path $homeDir '.config\starship.toml') 'starship.toml (prompt)'
Install-Config (Join-Path $repo 'gh\config.yml')               (Join-Path $appData 'GitHub CLI\config.yml') 'gh config.yml'
Install-ClaudeSettings

if (-not $SkipEnv) {
    Write-Host "`n[ user environment ]"
    Add-UserPathEntry (Join-Path $localApp 'Programs\mise\bin') 'mise bin'
    Add-UserPathEntry (Join-Path $localApp 'mise\shims')         'mise shims'

    $ghidra = Join-Path $localApp 'mise\installs\github-national-security-agency-ghidra\Ghidra_latest'
    if (Test-Path $ghidra) { Set-UserVariable 'GHIDRA_INSTALL_DIR' $ghidra }
    else { Write-Host '      skipped    GHIDRA_INSTALL_DIR (ghidra not installed yet)' }

    Send-EnvChange
}

Write-Host "`n=== summary ==="
if ($changed.Count -eq 0) {
    Write-Host '  everything already up to date - nothing changed.'
} else {
    Write-Host "  $($changed.Count) change(s):"
    $changed | ForEach-Object { Write-Host "    - $_" }
    if (Test-Path $backup) { Write-Host "`n  replaced files backed up in: $backup" }
    Write-Host "`n  Restart Windows Terminal so new shells pick up environment changes."
}
if ($prereqWarnings) { Write-Host "`n  $prereqWarnings prerequisite(s) are missing (see [ prerequisites ] above); the configs were still installed." -ForegroundColor Yellow }
Write-Host "`n=== Finished ===" -ForegroundColor Green
if ($transcribing) { Write-Host "log: $logFile"; try { Stop-Transcript | Out-Null } catch { } }
