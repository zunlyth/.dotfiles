<#
.SYNOPSIS
    Empty Word's style gallery in Normal.dotm so only "Normal" shows.

.DESCRIPTION
    Built-in styles cannot be deleted, so every one except Normal is removed from the
    Styles gallery and hidden in the Styles pane. UnhideWhenUsed stays on: a style
    reappears in a document that actually uses it (pasted text, other people's files).
    Normal.dotm is backed up to %LOCALAPPDATA%\dotfiles-backups\<timestamp>\ first.
#>
$ErrorActionPreference = 'Stop'
$tpl = Join-Path $env:APPDATA 'Microsoft\Templates\Normal.dotm'
if (Get-Process WINWORD -ErrorAction SilentlyContinue) { throw 'Close Word first.' }

if (Test-Path $tpl) {
    $bak = Join-Path $env:LOCALAPPDATA "dotfiles-backups\$(Get-Date -Format yyyyMMdd-HHmmss)"
    New-Item $bak -ItemType Directory -Force | Out-Null
    Copy-Item $tpl (Join-Path $bak 'Normal.dotm.bak')
    Write-Host "      backed up -> $bak\Normal.dotm.bak"
}

$w = New-Object -ComObject Word.Application
try {
    $d = $w.NormalTemplate.OpenAsDocument()   # creates Normal.dotm if it doesn't exist yet
    $fail = @()
    foreach ($s in @($d.Styles)) {
        if ($s.NameLocal -eq 'Normal') { continue }
        try {
            if ($s.QuickStyle) { $s.QuickStyle = $false }
            $s.Visibility = $true        # true = hidden in Styles pane
            $s.UnhideWhenUsed = $true    # reappears only in documents that actually use it
        } catch { $fail += $s.NameLocal }
    }
    $d.Save(); $d.Close(0)
    if ($fail) { Write-Warning "could not change: $($fail -join ', ')" }

    $v = $w.Documents.Add()
    Write-Host "      gallery now: $((@($v.Styles) | ? QuickStyle | % NameLocal) -join ', ')"
    $v.Close(0)
}
finally { $w.Quit(0); [void][Runtime.InteropServices.Marshal]::ReleaseComObject($w) }
