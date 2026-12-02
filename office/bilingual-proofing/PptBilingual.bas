' PowerPoint add-in: PowerPoint has no automatic language detection, so tag each paragraph
' English or Spanish from its wording. Runs on open, and on each shape after you finish editing it.
Private evt As PptLangEvents

Private Const LANG_EN As Long = 2057     ' en-GB (preferred editing language)
Private Const LANG_ES As Long = 22538    ' es-419 Spanish (Latin America)

Private Const ES_WORDS As String = " de la que el en los se del las por un para con una su al lo como pero sus le ya este porque esta entre cuando muy sin sobre hasta hay donde quien desde todo nos durante todos uno les ni contra otros ese eso ante ellos esto antes algunos unos yo otro otras otra tanto esa estos mucho quienes nada muchos cual poco ella estar estas algunas algo nosotros es son y tiene puede hacer cada mismo bien vez parte ahora tiempo dos "
Private Const EN_WORDS As String = " the of and to is that for it with as was on be at by this are or from but not have an they which you were her all she there would their we him been has when who will more if out so said what up its about than into them can only other new some could time these two may then do first any my now such like our over even most made after also did many before must through back years where much your way well down should because each just those people how too little good very make world still own see work long get here between both life being under never day same another know while last might us great old year off come since against go came right used take three "

Public Sub Auto_Open()
    Set evt = New PptLangEvents
    Set evt.App = Application
End Sub

Public Sub RetagPresentation(Optional ByVal Pres As Presentation)
    On Error Resume Next
    If Pres Is Nothing Then Set Pres = ActivePresentation
    If Pres.ReadOnly Then Exit Sub
    Dim wasSaved As Long: wasSaved = Pres.Saved
    Dim sld As Slide, shp As Shape
    For Each sld In Pres.Slides
        For Each shp In sld.Shapes
            RetagShape shp
        Next
        If sld.HasNotesPage Then
            For Each shp In sld.NotesPage.Shapes
                RetagShape shp
            Next
        End If
    Next
    ' Only proofing tags changed; don't prompt to save unchanged presentations
    If wasSaved Then Pres.Saved = msoTrue
End Sub

Public Sub RetagShape(ByVal shp As Shape)
    On Error Resume Next
    Dim i As Long, r As Long, c As Long
    If shp.Type = msoGroup Then
        For i = 1 To shp.GroupItems.Count
            RetagShape shp.GroupItems(i)
        Next
    ElseIf shp.HasTable Then
        For r = 1 To shp.Table.Rows.Count
            For c = 1 To shp.Table.Columns.Count
                RetagText shp.Table.Cell(r, c).Shape.TextFrame.TextRange
            Next
        Next
    ElseIf shp.HasTextFrame Then
        If shp.TextFrame.HasText Then RetagText shp.TextFrame.TextRange
    End If
End Sub

Private Sub RetagText(ByVal tr As TextRange)
    On Error Resume Next
    Dim i As Long, p As TextRange, guess As Long, cur As Long
    For i = 1 To tr.Paragraphs.Count
        Set p = tr.Paragraphs(i)
        guess = GuessLang(p.Text)
        If guess <> 0 Then
            cur = p.LanguageID And &H3FF   ' primary language: &H09 English, &H0A Spanish
            If guess = 1 And cur <> &H9 Then p.LanguageID = LANG_EN
            If guess = 2 And cur <> &HA Then p.LanguageID = LANG_ES
        End If
    Next
End Sub

' 0 = undecided, 1 = English, 2 = Spanish
Private Function GuessLang(ByVal s As String) As Long
    Dim t As String, w As Variant, es As Long, en As Long, n As Long, ch As Long, k As Long
    t = LCase$(s)
    For k = 1 To Len(t)
        ch = AscW(Mid$(t, k, 1))
        Select Case ch
            Case 241, 225, 233, 237, 243, 250, 191, 161   ' ñ á é í ó ú ¿ ¡
                es = es + 2
        End Select
        If Not (ch >= 97 And ch <= 122) And ch < 192 Then Mid$(t, k, 1) = " "
    Next
    For Each w In Split(t, " ")
        If Len(w) > 0 Then
            n = n + 1
            If InStr(1, ES_WORDS, " " & w & " ", vbBinaryCompare) > 0 Then es = es + 1
            If InStr(1, EN_WORDS, " " & w & " ", vbBinaryCompare) > 0 Then en = en + 1
        End If
    Next
    If n = 0 Then Exit Function
    If es >= 2 And es >= 2 * en Then
        GuessLang = 2
    ElseIf en >= 2 And en >= 2 * es Then
        GuessLang = 1
    ElseIf n <= 6 Then
        ' short titles/labels: a single clear signal is enough
        If es >= 1 And en = 0 Then GuessLang = 2
        If en >= 1 And es = 0 Then GuessLang = 1
    End If
End Function
