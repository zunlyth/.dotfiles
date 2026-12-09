<#
.SYNOPSIS
    Launcher for setup.py (themes, fonts and tools) - see AGENTS.md.

.DESCRIPTION
    Uses mise's Python when mise is installed (so a fresh machine only needs
    bootstrap\mise.ps1 + bootstrap\install-tools.ps1 first), then falls back to a
    system Python 3.11+. All arguments are passed straight to setup.py.

.EXAMPLE
    .\setup.ps1 list
    .\setup.ps1 default
    .\setup.ps1 custom --theme softblue --fonts jetbrains-mono --apps herdr --yes
#>
$script = Join-Path $PSScriptRoot 'setup.py'

if (Get-Command mise -ErrorAction SilentlyContinue) {
    $env:MISE_YES = '1'   # let mise fetch Python without asking
    & mise exec python@3.12 -- python $script @args
    exit $LASTEXITCODE
}
foreach ($candidate in 'python', 'py') {
    if (Get-Command $candidate -ErrorAction SilentlyContinue) {
        & $candidate $script @args
        exit $LASTEXITCODE
    }
}
Write-Error 'Python 3.11+ not found. Run bootstrap\mise.ps1 and bootstrap\install-tools.ps1 first.'
exit 2
