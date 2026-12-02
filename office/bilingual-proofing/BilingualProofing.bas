' Global add-in: on every document open, discard the language tags baked into the file
' and let Word re-detect English/Spanish per paragraph, so mixed documents proof correctly.
Private evt As LangEvents

Public Sub AutoExec()
    Application.CheckLanguage = True   ' "Detect language automatically" while typing
    Set evt = New LangEvents
    Set evt.App = Word.Application
End Sub

Public Sub RedetectLanguage(Optional ByVal Doc As Document)
    On Error Resume Next
    If Doc Is Nothing Then Set Doc = ActiveDocument
    If Doc.ProtectionType <> wdNoProtection Then Exit Sub
    Dim wasSaved As Boolean: wasSaved = Doc.Saved
    Dim st As Range
    For Each st In Doc.StoryRanges
        Do While Not st Is Nothing
            st.LanguageDetected = False
            st.DetectLanguage
            Set st = st.NextStoryRange
        Loop
    Next
    ' Re-detection only changes proofing tags; don't prompt to save unchanged documents
    If wasSaved Then Doc.Saved = True
End Sub
