Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
winDir  = fso.GetParentFolderName(WScript.ScriptFullName)
exePath = winDir & "\AgentMITM.exe"
srcPath = winDir & "\TrayApp.cs"
batPath = winDir & "\build-exe.bat"

' Build on first run, and again when the source is newer (e.g. after git pull)
needBuild = Not fso.FileExists(exePath)
If Not needBuild Then
    needBuild = fso.GetFile(srcPath).DateLastModified > fso.GetFile(exePath).DateLastModified
End If
If needBuild Then
    sh.Run """" & batPath & """ /silent", 0, True
End If

If fso.FileExists(exePath) Then
    sh.Run """" & exePath & """", 0, False
Else
    MsgBox "AgentMITM.exe could not be built. Run windows\build-exe.bat to see the error.", 16, "Agent MITM"
End If
