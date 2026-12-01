Option Explicit
Dim sh, fs, base
Set sh = CreateObject("WScript.Shell")
Set fs = CreateObject("Scripting.FileSystemObject")
base = fs.GetParentFolderName(WScript.ScriptFullName)
sh.Run """" & base & "\EshmaVideoDownloader.exe" & """", 1, False