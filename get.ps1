# One-line entry point for a Windows machine with NOTHING installed (no git, mise or Python).
#
#   powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.ps1 | iex"
#
# Works in the Windows PowerShell 5.1 that ships with Windows (no PowerShell 7 needed).
# With arguments for setup.py (use the scriptblock form so they are passed through):
#
#   powershell -ExecutionPolicy Bypass -c "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.ps1))) custom"
#   powershell -ExecutionPolicy Bypass -c "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.ps1))) doctor"
#
# What it does, step by step (each step says what it is doing and, if it fails, why and how to fix it):
#   1. downloads this repo as a zip (no git needed) to ~\code\dotfiles
#   2. installs mise with bootstrap\mise.ps1 (SHA-256 verified) if it is missing
#   3. makes sure Python 3.12 is available through mise (mise downloads it on first use)
#   4. runs setup.ps1 -> setup.py (with no arguments: `default`, which shows a plan and asks first)
# A log of the run is written to %LOCALAPPDATA%\dotfiles-logs\get-<time>.log.
#
# Optional environment variables:
#   DOTFILES_DEST   where to put the repo            (default ~\code\dotfiles)
#   DOTFILES_REF    branch, tag or commit to download (default main; pin a tag for a reproducible install)
#   DOTFILES_LOCAL  copy from this folder instead of downloading (USB stick, offline)
#
# Written without `exit` and without a param block so it is safe under `| iex`.

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
# Windows PowerShell 5.1 on older builds does not offer TLS 1.2 by default, which GitHub requires.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

$dest      = if ($env:DOTFILES_DEST) { $env:DOTFILES_DEST } else { Join-Path $HOME 'code\dotfiles' }
$ref       = if ($env:DOTFILES_REF) { $env:DOTFILES_REF } elseif ($env:DOTFILES_BRANCH) { $env:DOTFILES_BRANCH } else { 'main' }
$setupArgs = @(if ($args.Count) { $args } else { 'default' })   # @() keeps a single item an array (splatting a string passes its letters)

$started = Get-Date
$logDir  = Join-Path $env:LOCALAPPDATA 'dotfiles-logs'
$log     = Join-Path $logDir ('get-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
try { New-Item -ItemType Directory -Force -Path $logDir | Out-Null } catch { $log = $null }

function Write-Log([string]$Level, [string]$Message) {
    if ($log) { try { Add-Content -Path $log -Value ('{0} [{1}] {2}' -f (Get-Date -Format 's'), $Level, $Message) } catch { } }
}
function Write-Step([int]$N, [string]$Text) { Write-Host ('[{0}/4] {1}' -f $N, $Text) -ForegroundColor Cyan; Write-Log 'INFO' $Text }
function Write-Ok([string]$Text)            { Write-Host "      ok: $Text" -ForegroundColor Green; Write-Log 'INFO' "ok: $Text" }
function Stop-Step([string]$What, [string]$Why, [string]$Fix) { throw "STEPFAIL|$What|$Why|$Fix" }
function Get-LastLine([string]$Text) { $l = @($Text -split "`r?`n" | Where-Object { $_.Trim() }); if ($l.Count) { $l[-1].Trim() } else { '' } }

$problems = 0
try {
    Write-Log 'INFO' ('get.ps1 | PowerShell {0} | dest={1} | ref={2} | args={3}' -f $PSVersionTable.PSVersion, $dest, $ref, ($setupArgs -join ' '))

    # --- 1. the repo (no git required) ------------------------------------------
    Write-Step 1 'Getting the dotfiles (no git needed)'
    if (Test-Path (Join-Path $dest 'setup.py')) {
        Write-Ok "using the existing copy at $dest (delete that folder to download a fresh one)"
    } else {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('dotfiles-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        try {
            New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
            if ($env:DOTFILES_LOCAL) {
                if (-not (Test-Path $env:DOTFILES_LOCAL)) { Stop-Step 'the local folder does not exist' $env:DOTFILES_LOCAL 'check DOTFILES_LOCAL, or unset it to download from GitHub' }
                New-Item -ItemType Directory -Force -Path $dest | Out-Null
                Get-ChildItem -Force $env:DOTFILES_LOCAL | Where-Object { $_.Name -notin '.git', '__pycache__' } |
                    Copy-Item -Recurse -Destination $dest
                Write-Ok "copied from $($env:DOTFILES_LOCAL)"
            } else {
                $url = "https://github.com/zunlyth/.dotfiles/archive/$ref.zip"
                Write-Log 'INFO' "downloading $url"
                $zip = Join-Path $tmp 'dotfiles.zip'
                try { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip }
                catch { Stop-Step 'could not download the dotfiles from GitHub' $_.Exception.Message "check your internet connection, proxy or VPN; or copy the repo yourself and set DOTFILES_LOCAL (also check that '$ref' exists)" }
                Expand-Archive -Path $zip -DestinationPath (Join-Path $tmp 'x') -Force
                $root = Get-ChildItem (Join-Path $tmp 'x') -Directory | Select-Object -First 1
                Move-Item -Path $root.FullName -Destination $dest
                Write-Ok "downloaded to $dest"
            }
        } finally {
            Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
        }
        if (-not (Test-Path (Join-Path $dest 'setup.py'))) { Stop-Step 'the downloaded copy looks incomplete' "setup.py is missing in $dest" 'delete that folder and re-run' }
    }

    # --- 2. mise ------------------------------------------------------------------
    Write-Step 2 'Checking mise (the tool manager that also provides Python)'
    $miseBin = Join-Path $env:LOCALAPPDATA 'Programs\mise\bin'
    if (-not (Get-Command mise -ErrorAction SilentlyContinue) -and -not (Test-Path (Join-Path $miseBin 'mise.exe'))) {
        Write-Host '      mise is not installed: installing it now (SHA-256 verified)' -ForegroundColor Yellow
        try { & (Join-Path $dest 'bootstrap\mise.ps1') }
        catch { Stop-Step 'mise could not be installed' $_.Exception.Message 'run bootstrap\mise.ps1 yourself, or install mise from https://mise.jdx.dev, then re-run' }
    }
    if ($env:PATH -notlike "*$miseBin*") { $env:PATH = "$miseBin;$env:PATH" }
    if (-not (Get-Command mise -ErrorAction SilentlyContinue)) { Stop-Step 'mise is still not found' "expected it at $miseBin" 'restart the terminal (so PATH updates) and re-run' }
    Write-Ok ((& mise --version) 2>&1 | Out-String).Trim()

    # --- 3. Python through mise ----------------------------------------------------
    Write-Step 3 'Making sure Python 3.12 is available through mise (downloaded once, about 30 MB)'
    $env:MISE_YES = '1'
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $out = (& mise exec python@3.12 -- python --version 2>&1 | Out-String)
    $code = $LASTEXITCODE
    $ErrorActionPreference = $old
    Write-Log 'INFO' "mise exec python@3.12 -> exit $code : $out"
    if ($code -ne 0) { Stop-Step 'Python could not be set up through mise' (Get-LastLine $out) 'check your internet connection, then run: mise exec python@3.12 -- python --version' }
    Write-Ok (Get-LastLine $out)

    # --- 4. setup.py ---------------------------------------------------------------
    Write-Step 4 ('Running setup: ' + ($setupArgs -join ' '))
    & (Join-Path $dest 'setup.ps1') @setupArgs
    $rc = $LASTEXITCODE
    Write-Log 'INFO' "setup.ps1 exit code $rc"
    if ($rc -eq 3) { Write-Host '      nothing was applied (the plan was not confirmed). Re-run and answer y, or add --yes.' -ForegroundColor Yellow }
    elseif ($rc -ne 0) { $problems++; Write-Host "      setup reported problems (exit code $rc): see the summary and log path above" -ForegroundColor Red }
} catch {
    $problems++
    $m = $_.Exception.Message
    if ($m -like 'STEPFAIL|*') {
        $p = $m.Split('|')
        Write-Host "      FAILED: $($p[1])" -ForegroundColor Red
        Write-Host "      why:    $($p[2])"
        Write-Host "      fix:    $($p[3])"
        Write-Log 'ERROR' ("{0} | {1} | fix: {2}" -f $p[1], $p[2], $p[3])
    } else {
        Write-Host "      FAILED: $m" -ForegroundColor Red
        Write-Log 'ERROR' ($_ | Out-String)
    }
}

$secs = [int]((Get-Date) - $started).TotalSeconds
Write-Host ''
if ($problems) { Write-Host "=== Finished in ${secs}s with problems ===" -ForegroundColor Red }
else           { Write-Host "=== Finished in ${secs}s: all steps ok ===" -ForegroundColor Green }
if ($log) { Write-Host "log: $log" }
if (-not $problems -and (Test-Path (Join-Path $dest 'install.ps1'))) {
    Write-Host ''
    Write-Host 'Next (copies shell/git/mise configs into place, backing up anything it replaces; asks for your git name and email):'
    Write-Host "  cd $dest ; .\install.ps1"
}
