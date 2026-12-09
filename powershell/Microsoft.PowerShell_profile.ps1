# =============================================================================
# PowerShell 7 profile
# Created during mise-en-place setup. Safe to edit or extend.
# =============================================================================

#region mise (mise-en-place)
# Activates mise version management for this shell: it prepends the bin paths of
# the tools pinned in ~/.config/mise/config.toml (globally) or the nearest
# mise.toml (per project) and exports their environment variables.
#
# The PATH guard keeps this idempotent if the profile is re-dotted in a session.
$MiseBinDir = Join-Path $env:LOCALAPPDATA 'Programs\mise\bin'
if ((Test-Path (Join-Path $MiseBinDir 'mise.exe')) -and ($env:PATH -notlike "*$MiseBinDir*")) {
    $env:PATH = "$MiseBinDir;$env:PATH"
}

if (Get-Command mise -ErrorAction SilentlyContinue) {
    (& mise activate pwsh) | Out-String | Invoke-Expression
}

# `mise activate` strips the shims dir from PATH, leaving only npm.cmd etc.
# Native (non-shell) programs such as the Laravel CLI can only spawn real .exe
# files, so they report "npm isn't installed". Re-append the shims as a fallback
# (at the end, so activated tool paths still win).
$MiseShimsDir = Join-Path $env:LOCALAPPDATA 'mise\shims'
if ((Test-Path $MiseShimsDir) -and ($env:PATH -notlike "*$MiseShimsDir*")) {
    $env:PATH = "$env:PATH;$MiseShimsDir"
}
#endregion

#region shortcuts
# `dev` jumps to the dev root (~/code). Uses $HOME so it works for any user name.
# mise's [shell_alias] is not supported in PowerShell, so this is a function.
function dev { Set-Location (Join-Path $HOME 'code') }
#endregion

#region shell niceties
# Persistent version of what terminal-config/psprofile.ps1 used to apply for one
# session only. Deliberately NOT defined here: grep/head/tail/which/df - Git for
# Windows (via mise) already provides the real ones and functions would shadow them.
$env:POWERSHELL_TELEMETRY_OPTOUT = '1'

if (Get-Module -ListAvailable -Name Terminal-Icons) {
    Import-Module Terminal-Icons -ErrorAction SilentlyContinue
}

if ($Host.Name -eq 'ConsoleHost' -and -not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected) {
    try {
        Set-PSReadLineOption -EditMode Windows -BellStyle None
        Set-PSReadLineOption -PredictionSource HistoryAndPlugin -PredictionViewStyle ListView
        Set-PSReadLineOption -Colors @{
            Command   = 'Yellow'
            Parameter = 'Green'
            String    = 'Magenta'
            Operator  = 'Cyan'
            Variable  = 'White'
            Number    = 'Blue'
            Type      = 'Gray'
            Comment   = 'DarkGreen'
            Keyword   = 'DarkCyan'
            Error     = 'Red'
        }
    } catch { }   # non-interactive or redirected host: skip silently
}

function ll { Get-ChildItem -Force | Format-Table -AutoSize }
function la { Get-ChildItem | Format-Table -AutoSize }
function uptime { (Get-Uptime).ToString() }
#endregion

#region prompt (starship)
# The Rose Pine prompt from starship/starship.toml: username, directory, git branch/status, language and time
# pills. Loads only where starship is installed (mise tool `starship`) and the session is interactive, so
# scripts and a machine without starship are not affected. Needs a Nerd Font in the terminal.
if ((Get-Command starship -ErrorAction Ignore) -and $Host.Name -eq 'ConsoleHost' -and
    -not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected) {
    Invoke-Expression (& starship init powershell)
}
#endregion

#region herdr (auto-launch)
# Opens herdr (the terminal workspace manager) automatically in a new terminal.
# `herdr` launches or attaches to the persistent session, so a second terminal
# attaches to the same session instead of starting an empty one.
#
# Deliberately skipped when any of these is true:
#   * HERDR_ENV=1     -> already inside a herdr pane. Without this guard, every
#                        pane shell would launch herdr inside herdr, recursively.
#                        herdr sets this for every process in a pane.
#   * redirected I/O  -> scripts, `pwsh -Command`, build tasks, MCP servers and
#                        other automation must never open an interactive TUI.
#   * IDE terminals   -> VS Code / JetBrains panels keep their normal shell.
#   * HERDR_AUTOSTART=0 -> manual override for a plain shell (set it in your
#                        environment or run `$env:HERDR_AUTOSTART='0'` first).
#
# When you quit herdr you land in a normal shell prompt, so nothing is lost.
if ($env:HERDR_ENV -ne '1' -and
    $env:HERDR_AUTOSTART -ne '0' -and
    -not [Console]::IsInputRedirected -and
    -not [Console]::IsOutputRedirected -and
    $env:TERM_PROGRAM -ne 'vscode' -and
    $env:TERMINAL_EMULATOR -notlike 'JetBrains*') {

    if (Get-Command herdr -ErrorAction SilentlyContinue) {
        try {
            herdr
        } catch {
            Write-Warning "herdr failed to start: $($_.Exception.Message)"
        }
    }
}
#endregion
