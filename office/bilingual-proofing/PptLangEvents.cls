Public WithEvents App As PowerPoint.Application
Private lastShape As Shape

Private Sub App_AfterPresentationOpen(ByVal Pres As Presentation)
    RetagPresentation Pres
End Sub

' When you click away from a shape, re-tag the text you just typed in it
Private Sub App_WindowSelectionChange(ByVal Sel As Selection)
    On Error Resume Next
    If Not lastShape Is Nothing Then RetagShape lastShape
    Set lastShape = Nothing
    If Sel.Type = ppSelectionText Or Sel.Type = ppSelectionShapes Then
        Set lastShape = Sel.ShapeRange(1)
    End If
End Sub
