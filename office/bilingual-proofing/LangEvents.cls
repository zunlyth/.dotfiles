Public WithEvents App As Word.Application

Private Sub App_DocumentOpen(ByVal Doc As Document)
    RedetectLanguage Doc
End Sub
