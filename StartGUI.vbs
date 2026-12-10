' PC-Optimizer-7thGen VBS launcher
' Launch PowerShell GUI directly with admin rights (UAC prompt once at start):
' migrating programs / creating directory junctions need the Administrators
' token, and the GUI already self-elevates when started unprivileged.

Set objShell = CreateObject("Shell.Application")
strDir = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)

Set objFso = CreateObject("Scripting.FileSystemObject")
Set objWsh = CreateObject("WScript.Shell")
strPs = ""
arrPaths = Array( _
    objWsh.ExpandEnvironmentStrings("%LOCALAPPDATA%\Programs\PowerShell-7\pwsh.exe"), _
    objWsh.ExpandEnvironmentStrings("%ProgramFiles%\PowerShell\7\pwsh.exe"), _
    objWsh.ExpandEnvironmentStrings("%ProgramFiles(x86)%\PowerShell\7\pwsh.exe") _
)
For Each strCand In arrPaths
    If objFso.FileExists(strCand) Then
        strPs = strCand
        Exit For
    End If
Next
If strPs = "" Then strPs = "powershell.exe"

' Hide the pwsh console window: the GUI is the only window the user should see.
strArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File " & Chr(34) & strDir & "\OptimizeGUI.ps1" & Chr(34)
' "runas" triggers a single UAC prompt; show option 0 hides the console.
objShell.ShellExecute strPs, strArgs, strDir, "runas", 0
