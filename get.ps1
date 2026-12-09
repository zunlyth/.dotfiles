# One-line entry point for a Windows machine with NOTHING installed (no git, mise or Python).
#
#   powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.ps1 | iex"
#
# Works in the Windows PowerShell 5.1 that ships with Windows (no PowerShell 7 needed).
# With arguments for setup.py (use the scriptblock form so they are passed through):
#
#   powershell -ExecutionPolicy Bypass -c "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.ps1))) custom"
#   powershell -ExecutionPolicy Bypass -c "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.ps1))) list --json"
#
# What it does:
#   1. downloads this repo as a zip (no git needed) to ~\code\dotfiles
#   2. installs mise with bootstrap\mise.ps1 (SHA-256 verified) if it is missing
#   3. runs setup.ps1, which uses mise's Python 3.12 (mise downloads it on first use)
# With no arguments it runs `default`: it shows a plan and asks before changing anything.
#
# Optional environment variables:
#   DOTFILES_DEST     where to put the repo         (default ~\code\dotfiles)
#   DOTFILES_BRANCH   branch to download            (default main)
#   DOTFILES_LOCAL    copy from this folder instead of downloading (USB stick, offline)
#
# Written without `exit` and without a param block so it is safe under `| iex`.

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
# Windows PowerShell 5.1 on older builds does not offer TLS 1.2 by default, which GitHub requires.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

$dest      = if ($env:DOTFILES_DEST)   { $env:DOTFILES_DEST }   else { Join-Path $HOME 'code\dotfiles' }
$branch    = if ($env:DOTFILES_BRANCH) { $env:DOTFILES_BRANCH } else { 'main' }
$setupArgs = @(if ($args.Count) { $args } else { 'default' })   # @() keeps a single item an array (splatting a string passes its letters)

# --- 1. the repo (no git required) ------------------------------------------
if (Test-Path (Join-Path $dest 'setup.py')) {
    Write-Host "Using existing dotfiles at $dest"
} else {
    Write-Host "Getting dotfiles into $dest ..."
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("dotfiles-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
        if ($env:DOTFILES_LOCAL) {
            New-Item -ItemType Directory -Force -Path $dest | Out-Null
            Get-ChildItem -Force $env:DOTFILES_LOCAL | Where-Object { $_.Name -notin '.git', '__pycache__' } |
                Copy-Item -Recurse -Destination $dest
        } else {
            $zip = Join-Path $tmp 'dotfiles.zip'
            Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/zunlyth/.dotfiles/archive/refs/heads/$branch.zip" -OutFile $zip
            Expand-Archive -Path $zip -DestinationPath (Join-Path $tmp 'x') -Force
            $root = Get-ChildItem (Join-Path $tmp 'x') -Directory | Select-Object -First 1
            Move-Item -Path $root.FullName -Destination $dest
        }
    } finally {
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    }
}

# --- 2. mise ------------------------------------------------------------------
$miseBin = Join-Path $env:LOCALAPPDATA 'Programs\mise\bin'
if (-not (Get-Command mise -ErrorAction SilentlyContinue) -and -not (Test-Path (Join-Path $miseBin 'mise.exe'))) {
    Write-Host 'Installing mise ...'
    & (Join-Path $dest 'bootstrap\mise.ps1')
}
if ($env:PATH -notlike "*$miseBin*") { $env:PATH = "$miseBin;$env:PATH" }

# --- 3. setup.py through mise's Python ----------------------------------------
$env:MISE_YES = '1'
& (Join-Path $dest 'setup.ps1') @setupArgs
$rc = $LASTEXITCODE
if ($rc -ne 0 -and $rc -ne 3) { Write-Warning "setup.py exited with code $rc" }

Write-Host ''
Write-Host 'Next (copies shell/git/mise configs into place, backing up anything it replaces):'
Write-Host "  cd $dest ; .\install.ps1"
