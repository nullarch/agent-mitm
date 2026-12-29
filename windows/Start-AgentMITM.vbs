Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
winDir  = fso.GetParentFolderName(WScript.ScriptFullName)
exePath = winDir & "\AgentMITM.exe"
batPath = winDir & "\build-exe.bat"

If Not fso.FileExists(exePath) Then
    sh.Run """" & batPath & """", 0, True
End If

If fso.FileExists(exePath) Then
    sh.Run """" & exePath & """", 0, False
End If
