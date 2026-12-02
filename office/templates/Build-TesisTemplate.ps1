# Builds "Tesis Académica.dotx" (a selectable template, NOT Normal.dotm) from the styles of
# "COR-F-REC-VAC-05.15_9 - Trabajo final de tesis.docx", with its inconsistencies fixed.
$ErrorActionPreference = 'Stop'
$dir  = "$env:USERPROFILE\Documents\Custom Office Templates"
$out  = Join-Path $dir 'Tesis Académica.dotx'
$pdf  = Join-Path $env:TEMP 'Tesis Académica preview.pdf'
if (Get-Process WINWORD -ErrorAction SilentlyContinue) { throw 'Close Word first.' }
New-Item $dir -ItemType Directory -Force | Out-Null

# Make File > New show a "Personal" tab for this folder
$opt = 'HKCU:\Software\Microsoft\Office\16.0\Word\Options'
if (-not (Get-ItemProperty $opt).PersonalTemplates) {
    New-ItemProperty $opt -Name PersonalTemplates -Value $dir -PropertyType ExpandString -Force | Out-Null
}

$LANG_ES = 22538          # es-419 Spanish (Latin America)
$FONT    = 'Times New Roman'
$DARK    = 0x404040; $MID = 0x808080; $AUTO = -16777216   # wdColorAutomatic

$w = New-Object -ComObject Word.Application
try {
    $cm = { param($v) $w.CentimetersToPoints($v) }
    $d  = $w.Documents.Add()
    $st = $d.Styles

    function Get-Style($name, $type = 1) {   # 1 = paragraph
        try { $st.Item($name) } catch { $st.Add($name, $type) }
    }
    function Set-Common($s, $priority, $gallery) {
        $s.Visibility = $false; $s.UnhideWhenUsed = $false; $s.Priority = $priority; $s.QuickStyle = $gallery
        $s.LanguageID = $LANG_ES; $s.Font.Name = $FONT
    }

    # ---- Normal: body text ----
    $n = $st.Item(-1)
    Set-Common $n 1 $true
    $n.Font.Size = 12; $n.Font.Color = $AUTO
    $pf = $n.ParagraphFormat
    $pf.SpaceBefore = 12; $pf.SpaceAfter = 0; $pf.LineSpacingRule = 1   # 1.5 lines
    $pf.FirstLineIndent = (& $cm 1.25); $pf.LeftIndent = 0; $pf.Alignment = 0
    $pf.WidowControl = $true                                           # fix: was off

    # ---- Heading numbering 1 / 1.1 / 1.1.1 ----
    $lt = $d.ListTemplates.Add($true, 'TesisTitulos')
    $levels = @(
        @{ Fmt = '%1';       Style = -2; Text = 0;               Trail = 1 },   # space: H1 is centred
        @{ Fmt = '%1.%2';    Style = -3; Text = (& $cm 1.0);     Trail = 0 },   # tab
        @{ Fmt = '%1.%2.%3'; Style = -4; Text = (& $cm 1.25);    Trail = 0 })
    for ($i = 0; $i -lt 3; $i++) {
        $L = $lt.ListLevels.Item($i + 1); $c = $levels[$i]
        $L.NumberFormat = $c.Fmt; $L.NumberStyle = 0; $L.TrailingCharacter = $c.Trail
        $L.NumberPosition = [single]0; $L.TextPosition = [single]$c.Text; $L.TabPosition = [single]$c.Text
        $L.ResetOnHigher = $i; $L.StartAt = 1
        $L.LinkedStyle = $st.Item($c.Style).NameLocal
    }

    # ---- Headings (fix: no first-line indent, all Times New Roman, black) ----
    $h = @(
        @{ Id = -2; Pri = 2; Size = 12; Bold = $true;  Italic = $false; Align = 1; Before = 18; After = 4; Line = 0; Outline = 1 },
        @{ Id = -3; Pri = 3; Size = 12; Bold = $true;  Italic = $false; Align = 0; Before = 8;  After = 4; Line = 1; Outline = 2 },
        @{ Id = -4; Pri = 4; Size = 12; Bold = $true;  Italic = $true;  Align = 0; Before = 8;  After = 4; Line = 1; Outline = 3 })
    foreach ($c in $h) {
        $s = $st.Item($c.Id); Set-Common $s $c.Pri $true
        $s.BaseStyle = $n.NameLocal; $s.NextParagraphStyle = $n.NameLocal
        $s.Font.Size = [single]$c.Size; $s.Font.Bold = $c.Bold; $s.Font.Italic = $c.Italic; $s.Font.Color = $AUTO
        $p = $s.ParagraphFormat
        $p.Alignment = $c.Align; $p.SpaceBefore = [single]$c.Before; $p.SpaceAfter = [single]$c.After; $p.LineSpacingRule = $c.Line
        $p.KeepWithNext = $true; $p.KeepTogether = $true; $p.OutlineLevel = $c.Outline
    }
    $st.Item(-2).ParagraphFormat.PageBreakBefore = $true   # chapters start on a new page

    # ---- Unnumbered front-matter heading (new: Dedicatoria, Agradecimiento, Jurado...) ----
    $s = Get-Style 'Título sin número'; Set-Common $s 5 $true
    $s.BaseStyle = $n.NameLocal; $s.NextParagraphStyle = $n.NameLocal
    $s.Font.Size = 12; $s.Font.Bold = $true; $s.Font.Color = $AUTO
    $p = $s.ParagraphFormat
    $p.Alignment = 1; $p.FirstLineIndent = [single]0; $p.SpaceBefore = [single]18; $p.SpaceAfter = [single]4; $p.LineSpacingRule = 0
    $p.KeepWithNext = $true; $p.PageBreakBefore = $true; $p.OutlineLevel = 10  # body level: Word's TOC lists any outline-level paragraph

    # ---- Cover styles (fix: no inherited first-line indent) ----
    $cover = @(
        @{ Name = 'Título de portada';   Pri = 6; Size = 30; Bold = $false; Caps = $true;  Color = $MID;  Before = 6; Line = 0 },
        @{ Name = 'Título de la tesis';  Pri = 7; Size = 19; Bold = $true;  Caps = $true;  Color = $DARK; Before = 6; Line = 5 },
        @{ Name = 'Datos de portada';    Pri = 8; Size = 15.5; Bold = $true; Caps = $false; Color = $DARK; Before = 6; Line = 0 },
        @{ Name = 'Etiqueta de portada'; Pri = 9; Size = 12; Bold = $false; Caps = $false; Color = $DARK; Before = 6; Line = 0 })
    foreach ($c in $cover) {
        $s = Get-Style $c.Name; Set-Common $s $c.Pri $true
        $s.BaseStyle = $n.NameLocal; $s.NextParagraphStyle = $s.NameLocal
        $s.Font.Size = [single]$c.Size; $s.Font.Bold = $c.Bold; $s.Font.AllCaps = $c.Caps; $s.Font.Color = $c.Color
        $p = $s.ParagraphFormat
        $p.Alignment = 1; $p.FirstLineIndent = [single]0; $p.SpaceBefore = [single]$c.Before; $p.SpaceAfter = 0
        if ($c.Line -eq 5) { $p.LineSpacingRule = 5; $p.LineSpacing = [single](12 * 1.15) } else { $p.LineSpacingRule = 0 }
    }
    $st.Item('Título de portada').Font.Spacing = [single]-0.5

    # ---- List Paragraph (fix: inherited first-line indent) ----
    $s = $st.Item(-180); Set-Common $s 10 $true
    $s.ParagraphFormat.LeftIndent = (& $cm 1.27); $s.ParagraphFormat.FirstLineIndent = 0
    $s.NoSpaceBetweenParagraphsOfSameStyle = $true

    # ---- TOC heading (fix: was blue Aptos, now matches the headings) ----
    $s = $st.Item('TOC Heading'); Set-Common $s 11 $true
    $s.BaseStyle = $n.NameLocal; $s.NextParagraphStyle = $n.NameLocal
    $s.Font.Size = 12; $s.Font.Bold = $true; $s.Font.Color = $AUTO
    $p = $s.ParagraphFormat
    $p.Alignment = 1; $p.FirstLineIndent = [single]0; $p.SpaceBefore = [single]18; $p.SpaceAfter = [single]4; $p.LineSpacingRule = 0
    $p.OutlineLevel = 10; $p.PageBreakBefore = $true; $p.KeepWithNext = $true

    # ---- TOC levels (fix: inherited first-line indent and 12 pt space before) ----
    $textWidth = (& $cm 15)   # A4 21 cm - 3 cm - 3 cm
    foreach ($i in 0..2) {
        $s = $st.Item(-20 - $i); Set-Common $s (40 + $i) $false
        $p = $s.ParagraphFormat
        $p.FirstLineIndent = [single]0; $p.LeftIndent = (& $cm (0.42 * $i)); $p.SpaceBefore = [single]0; $p.SpaceAfter = [single]5
        $p.TabStops.ClearAll(); $p.TabStops.Add($textWidth, 2, 1) | Out-Null   # right-aligned, dot leader
        if ($i -gt 0) {   # number then title: 1.1 at 0.42 cm, title at +1.0 / +1.25 cm (matches heading numbering)
            $p.TabStops.Add([single](& $cm (0.42 * $i + @(0, 1.0, 1.25)[$i])), 0, 0) | Out-Null
        }
    }

    # ---- Header / footer (fix: inherited first-line indent) ----
    foreach ($id in -32, -33) {
        $s = $st.Item($id); Set-Common $s 99 $false
        $p = $s.ParagraphFormat
        $p.FirstLineIndent = [single]0; $p.SpaceBefore = 0; $p.LineSpacingRule = 0; $p.Alignment = 2   # right
    }

    # ---- Page setup: A4, 2.5 / 3 cm margins, cover without header ----
    $ps = $d.Sections(1).PageSetup
    $ps.PaperSize = 7   # A4
    $ps.TopMargin = (& $cm 2.5); $ps.BottomMargin = (& $cm 2.5)
    $ps.LeftMargin = (& $cm 3); $ps.RightMargin = (& $cm 3)
    $ps.HeaderDistance = (& $cm 1.25); $ps.FooterDistance = (& $cm 1.25)
    $ps.DifferentFirstPageHeaderFooter = $true

    # ---- Skeleton content ----
    $sel = $w.Selection
    function Add-Para($style, $text) { if ("$style" -match '^-\d+$') { $style = [int]$style }; try { $sty = $st.Item($style) } catch { throw "Style not found: [$style]" }; $sel.Style = $sty; $sel.TypeText($text); $sel.TypeParagraph() }
    Add-Para 'Título de portada'   '[Nombre de la universidad]'
    Add-Para 'Datos de portada'    '[Facultad de ...]'
    Add-Para 'Datos de portada'    '[Carrera de ...]'
    Add-Para 'Etiqueta de portada' ''
    Add-Para 'Título de la tesis'  '[Título de la tesis]'
    Add-Para 'Etiqueta de portada' ''
    Add-Para 'Etiqueta de portada' 'Tesis para optar al título profesional de:'
    Add-Para 'Datos de portada'    '[Título profesional]'
    Add-Para 'Etiqueta de portada' ''
    Add-Para 'Etiqueta de portada' 'Autor:'
    Add-Para 'Datos de portada'    '[Nombres y apellidos]'
    Add-Para 'Etiqueta de portada' ''
    Add-Para 'Etiqueta de portada' 'Asesor:'
    Add-Para 'Datos de portada'    '[Nombres y apellidos]'
    Add-Para 'Etiqueta de portada' '[https://orcid.org/0000-0000-0000-0000]'
    Add-Para 'Etiqueta de portada' ''
    Add-Para 'Etiqueta de portada' '[Ciudad] - [País]'
    Add-Para 'Datos de portada'    '[Año]'
    foreach ($t in 'Jurado evaluador', 'Informe de similitud', 'Dedicatoria', 'Agradecimiento') {
        Add-Para 'Título sin número' $t
        Add-Para 'Normal' '[Escriba aquí.]'
    }
    Add-Para 'TOC Heading' 'Índice'
    $tocRange = $sel.Range
    $sel.TypeParagraph()
    Add-Para -2 'Introducción'
    Add-Para -3 'Planteamiento del problema'
    Add-Para -4 'Problema general'
    $sel.Style = $n; $sel.TypeText('[Escriba aquí el texto del capítulo.]')
    # TOC: Heading 1-3 only (front-matter titles excluded), right-aligned page numbers, hyperlinks
    $d.TablesOfContents.Add($tocRange, $true, 1, 3, $false, [Type]::Missing, $true, $true, [Type]::Missing, $true, $true, $false) | Out-Null   # heading styles only, not outline levels

    # ---- Header: thesis title pulled from the cover; footer: page number ----
    $sec = $d.Sections(1)
    $hdr = $sec.Headers(1).Range                          # wdHeaderFooterPrimary
    $hdr.Style = $st.Item(-32)
    $d.Fields.Add($hdr, -1, 'STYLEREF "Título de la tesis" \* MERGEFORMAT', $false) | Out-Null
    $ftr = $sec.Footers(1).Range
    $ftr.Style = $st.Item(-33)
    $d.Fields.Add($ftr, 33, '', $false) | Out-Null       # wdFieldPage
    $d.Fields.Update() | Out-Null; $d.TablesOfContents(1).Update()

    $d.SaveAs2($out, 14)   # wdFormatXMLTemplate (.dotx, no macros)
    $d.Close(0)

    # ---- Verify: new document from the template ----
    $v = $w.Documents.Add($out)
    "Gallery: " + ((@($v.Styles) | ? QuickStyle | sort Priority | % NameLocal) -join ', ')
    $ps = $v.Sections(1).PageSetup
    "Page: {0:N1} x {1:N1} cm, margins T{2:N1} B{3:N1} L{4:N1} R{5:N1}" -f ($ps.PageWidth/28.3465), ($ps.PageHeight/28.3465), ($ps.TopMargin/28.3465), ($ps.BottomMargin/28.3465), ($ps.LeftMargin/28.3465), ($ps.RightMargin/28.3465)
    "Pages: $($v.ComputeStatistics(2))"
    $v.ExportAsFixedFormat($pdf, 17)
    $v.Close(0)
}
finally { $w.Quit(0); [void][Runtime.InteropServices.Marshal]::ReleaseComObject($w) }
"Saved: $out"






