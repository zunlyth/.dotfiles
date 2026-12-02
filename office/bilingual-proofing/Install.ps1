# Builds and installs the Word and PowerPoint bilingual-proofing add-ins, then self-tests them.
# Uninstall: delete the two add-in files below and HKCU\Software\Microsoft\Office\16.0\PowerPoint\AddIns\BilingualProofing
$ErrorActionPreference = 'Stop'
$src     = $PSScriptRoot
$wordDest = "$env:APPDATA\Microsoft\Word\STARTUP\BilingualProofing.dotm"   # trusted location, auto-loads
$pptDest  = "$env:APPDATA\Microsoft\AddIns\BilingualProofing.ppam"         # trusted location
# Build and test in a separate folder: the Office instances started here load the installed copies and lock them
$build   = Join-Path $env:TEMP 'bilingual-proofing-build'
New-Item $build -ItemType Directory -Force | Out-Null
$wordOut = Join-Path $build 'BilingualProofing.dotm'
$pptOut  = Join-Path $build 'BilingualProofing.ppam'
$secKeys = 'Word', 'PowerPoint' | % { "HKCU:\Software\Microsoft\Office\16.0\$_\Security" }

if (Get-Process WINWORD, POWERPNT -ErrorAction SilentlyContinue) { throw 'Close Word and PowerPoint first.' }
# Remove previously installed copies so the self-test can only run the freshly built ones
Remove-Item $wordDest, $pptDest -ErrorAction SilentlyContinue
Remove-Item 'HKCU:\Software\Microsoft\Office\16.0\PowerPoint\AddIns\BilingualProofing' -ErrorAction SilentlyContinue

function Add-Module($vbProject, $kind, $name, $file) {
    $c = $vbProject.VBComponents.Add($kind)   # 1 = standard module, 2 = class module
    $c.Name = $name
    $c.CodeModule.AddFromString((Get-Content (Join-Path $src $file) -Raw -Encoding UTF8))
}

# Programmatic VBA project access is needed only while building; switched back off in finally
$secKeys | % { New-ItemProperty $_ -Name AccessVBOM -Value 1 -PropertyType DWord -Force | Out-Null }
try {
    # ---------- Word ----------
    $w = New-Object -ComObject Word.Application
    try {
        $d = $w.Documents.Add()
        Add-Module $d.VBProject 2 'LangEvents' 'LangEvents.cls'
        Add-Module $d.VBProject 1 'BilingualProofing' 'BilingualProofing.bas'
        if (Test-Path $wordOut) { Remove-Item $wordOut }
        $d.SaveAs2($wordOut, 15)   # wdFormatXMLTemplateMacroEnabled
        $d.Close(0)

        # Self-test: everything tagged en-GB, Spanish paragraph should be re-detected
        $w.AddIns.Add($wordOut, $true) | Out-Null
        $t = $w.Documents.Add()
        $t.Content.Text = "This is an English paragraph about the quarterly report and the budget.`rEste es un párrafo en español sobre el informe trimestral y el presupuesto de la empresa."
        $t.Content.LanguageID = 2057
        $t.Saved = $true
        $w.Run('RedetectLanguage', $t) | Out-Null
        $p1 = $t.Paragraphs(1).Range.LanguageID; $p2 = $t.Paragraphs(2).Range.LanguageID
        Write-Host "Word test: EN paragraph=$p1, ES paragraph=$p2, still unmodified=$($t.Saved)"
        if (($p2 -band 0x3FF) -ne 0x0A) { Write-Warning 'Word did not re-detect the Spanish paragraph' }
        $t.Close(0)
    } finally { $w.Quit(0); [void][Runtime.InteropServices.Marshal]::ReleaseComObject($w) }

    # ---------- PowerPoint ----------
    $p = New-Object -ComObject PowerPoint.Application
    try {
        $pres = $p.Presentations.Add(0)   # no window
        Add-Module $pres.VBProject 2 'PptLangEvents' 'PptLangEvents.cls'
        Add-Module $pres.VBProject 1 'PptBilingual' 'PptBilingual.bas'
        if (Test-Path $pptOut) { Remove-Item $pptOut }
        $pres.SaveAs($pptOut, 30)   # ppSaveAsOpenXMLAddin
        $pres.Close()

        $ai = $p.AddIns.Add($pptOut); $ai.Loaded = -1
        $t = $p.Presentations.Add(0)
        $s = $t.Slides.Add(1, 2)   # ppLayoutText
        $s.Shapes(1).TextFrame.TextRange.Text = 'Informe trimestral de ventas'
        $s.Shapes(2).TextFrame.TextRange.Text = "The budget for the next quarter has been approved.`rEl presupuesto para el próximo trimestre ya está aprobado."
        foreach ($i in 1, 2) { $s.Shapes($i).TextFrame.TextRange.LanguageID = 2057 }
        $p.Run('BilingualProofing.ppam!PptBilingual.RetagPresentation', $t) | Out-Null
        $r = $s.Shapes(2).TextFrame.TextRange
        Write-Host "PowerPoint test: title=$($s.Shapes(1).TextFrame.TextRange.LanguageID), EN para=$($r.Paragraphs(1).LanguageID), ES para=$($r.Paragraphs(2).LanguageID)"
        $t.Saved = -1; $t.Close()
        $ai.Loaded = 0
    } finally { $p.Quit(); [void][Runtime.InteropServices.Marshal]::ReleaseComObject($p) }

    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    # COM instances can linger while PowerShell still holds references; give them 20s, then end the windowless ones
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Process WINWORD, POWERPNT -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
    Get-Process WINWORD, POWERPNT -ErrorAction SilentlyContinue | ? { -not $_.MainWindowTitle } | Stop-Process -Force
    Start-Sleep 1
    Copy-Item $wordOut $wordDest -Force
    Copy-Item $pptOut $pptDest -Force

    # Register the PowerPoint add-in to load at startup (Word STARTUP folder loads automatically)
    $k = 'HKCU:\Software\Microsoft\Office\16.0\PowerPoint\AddIns\BilingualProofing'
    New-Item $k -Force | Out-Null
    New-ItemProperty $k -Name Path -Value $pptDest -PropertyType String -Force | Out-Null
    New-ItemProperty $k -Name AutoLoad -Value 1 -PropertyType DWord -Force | Out-Null
}
finally {
    $secKeys | % { Remove-ItemProperty $_ -Name AccessVBOM -ErrorAction SilentlyContinue }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
}
Write-Host "Installed:`n  $wordDest`n  $pptDest"
