#NoTrayIcon
#include <File.au3>
#include "..\LauncherProfiles.au3"
#include "..\Downgrade.au3"
#include "..\SimpleMultiThreading.au3"

If $CmdLine[0] <> 2 Then Exit 1
Global $temp = _TempFile(@TempDir, "MyChrome-flow-")
Global $base = $temp & "\MyChrome", $ini = $base & ".ini", $exe = $base & ".exe"
Global $fixture = $CmdLine[2], $path = $temp & "\Chrome\browser.exe"
Global $pinned = ChromeVersionPath($path, "Stable", 1, "101")
Check(FileCopy($CmdLine[1], $exe, 8), "copy launcher")
Check(FileCopy($fixture, $path, 8) And FileCopy($fixture, $pinned, 8), "copy browsers")
Check(FileCopy($fixture, StringReplace($pinned, "browser.exe", "chrome.dll")), "version fixture")
Local $version = StringRegExpReplace(FileGetVersion($exe), "\.0$", "")
Local $data = $temp & "\User Data"
Check(DirCreate($data), "create data")
Local $options = "AppVersion=" & $version & @LF & "ChromePath=.\Chrome\browser.exe" & @LF & "UserDataDir=.\User Data" & @LF & _
		"Channel=Stable" & @LF & "x86=1" & @LF & "CheckDefaultBrowser=0" & @LF & "RunInBackground=1" & @LF & _
		"UpdateInterval=-1" & @LF & "AppUpdate=0" & @LF & "Bosskey=" & @LF & "BosskeyM=" & @LF & _
		"MouseClick2CloseTab=" & @LF & "Mouse2SwitchTab=" & @LF & "Language=zh-CN"
Check(IniWriteSection($ini, "Settings", $options), "create isolated settings")
Local $parent = GUICreate("MyChrome worker integration")
$iThreadPid = Run('"' & $exe & '" --mychrome-worker ' & $parent & " version", $temp, @SW_HIDE, BitOR($STDIN_CHILD, $STDOUT_CHILD))
Check($iThreadPid, "compiled version worker")
$workerProcess = _WinAPI_OpenProcess(0x00100001, False, $iThreadPid)
$workerLast = TimerInit()
Local $query = Hex(StringToBinary("Invalid|1|" & $ini & "|DIRECT|", 4)) & @LF
Check(StdinWrite($iThreadPid, $query) = StringLen($query), "send version query")
Local $reply
Do
	Sleep(30)
	$reply = WorkerPoll()
Until $reply[2] Or TimerDiff($workerLast) > 5000
WorkerStop()
GUIDelete($parent)
Check($reply[2] And Not $reply[3] And $reply[4] = "1" And $reply[5] <> "", "compiled worker returns invalid-channel error")
LaunchAndWait($path, $data)
Check(CreateLauncherProfile($base, $ini, "Work") And ActivateProfile($base, "Work"), "switch configuration")
Local $work = ProfileConfig($base, "Work")
Check(IniWrite($work, "Settings", "TargetVersion", "101"), "pin version")
Local $workData = FullPath(IniRead($work, "Settings", "UserDataDir", ""))
Check(DirCreate($workData), "create independent data")
LaunchAndWait($pinned, $workData)
Check(IniWrite($work, "Settings", "TargetVersion", ""), "unpin")
LaunchAndWait($path, $workData)
Local $history = AutomaticBackupRoot($base, "Work")
FileWrite($workData & "\Local State", "{}")
FileWrite($workData & "\Last Version", "103.0.0.1")
DirCreate($workData & "\Default\Extensions\fixture")
FileWrite($workData & "\Default\Bookmarks", "preserved")
FileWrite($workData & "\Default\Extensions\fixture\manifest.json", "{}")
Check(IniWrite($work, "Settings", "TargetVersion", "101"), "pin older browser")
LaunchAndWait($pinned, $workData, "cancel")
Check(Not FileExists($history) And DowngradeMode($work) = $DowngradeAsk, "cancel leaves policy and backups unchanged")
Check(FileWrite($temp & "\Backups", "blocked"), "block backup destination")
Check(SetDowngradeMode($work, $DowngradeBackup), "select backup mode")
LaunchAndWait($pinned, $workData, "failure")
Check(FileDelete($temp & "\Backups") And SetDowngradeMode($work, $DowngradeAsk), "unblock backup destination")
LaunchAndWait($pinned, $workData, "confirm")
Check(DowngradeMode($work) = $DowngradeBackup, "remember default choice")
Local $backups = AutomaticBackups($history)
Check($backups[0] = 1 And FileRead($history & "\" & $backups[1] & "\User Data\Default\Bookmarks") = "preserved", "downgrade backed up before shared launch")
LaunchAndWait($pinned, $workData)
$backups = AutomaticBackups($history)
Check($backups[0] = 1, "same version does not back up again")
FileDelete($workData & "\Last Version")
FileWrite($workData & "\Last Version", "104.0.0.1")
Check(SetDowngradeMode($work, $DowngradeSeparate), "separate mode")
Local $independent = IndependentProfilePath($workData, 101)
LaunchAndWait($pinned, $independent)
Check(FileExists($independent & "\Default\Extensions\fixture\manifest.json") And LastProfileVersion($workData) = "104.0.0.1", "independent launch leaves original unchanged")
Check(SetDowngradeMode($work, $DowngradeDirect), "direct mode")
LaunchAndWait($pinned, $workData)
$backups = AutomaticBackups($history)
Check($backups[0] = 1, "direct launch skips backup")
Check(DirRemove($temp, 1), "remove temporary files")
ConsoleWrite("PASS: compiled launcher start, exit, profile switch, pin, unpin and all downgrade modes" & @CRLF)

Func HandlePrompt($pid, $expected, $action)
	Local $timer = TimerInit()
	Do
		Local $windows = WinList()
		For $i = 1 To $windows[0][0]
			Local $wnd = $windows[$i][1]
			If WinGetProcess($wnd) <> $pid Or Not BitAND(WinGetState($wnd), 2) Then ContinueLoop
			If Not StringInStr(WinGetText($wnd), $expected) Then ContinueLoop
			If $action = "failure" Then Return ControlClick($wnd, "", "Button1")
			If ControlCommand($wnd, "", "Button1", "IsChecked") <> 1 Then Return False
			If $action = "cancel" Then Return ControlClick($wnd, "", "Button6")
			Return ControlClick($wnd, "", "Button4") And ControlClick($wnd, "", "Button5")
		Next
		Sleep(50)
	Until TimerDiff($timer) > 8000 Or Not ProcessExists($pid)
	Return False
EndFunc

Func LaunchAndWait($browser, $expected, $action = "")
	Local $log = $browser & ".log"
	If FileExists($log) Then FileDelete($log)
	Local $pid = Run('"' & $exe & '" --fixture', $temp, @SW_HIDE)
	Check($pid, "start launcher")
	If $action <> "" And Not HandlePrompt($pid, $expected, $action) Then
		If ProcessExists($pid) Then ProcessClose($pid)
		Check(False, "downgrade prompt " & $action)
	EndIf
	If Not ProcessWaitClose($pid, 15) Then
		Local $dialogs = WinList(), $details = ""
		For $i = 1 To $dialogs[0][0]
			If WinGetProcess($dialogs[$i][1]) = $pid Then $details &= " " & $dialogs[$i][0] & " " & WinGetText($dialogs[$i][1])
		Next
		ProcessClose($pid)
		Check(False, "launcher timed out: " & $browser & " " & $expected & $details)
	EndIf
	Local $result = @extended, $line = FileRead($log)
	If $action = "failure" Or $action = "cancel" Then
		Check($result = 1 And Not FileExists($log) And LastProfileVersion($expected) = "103.0.0.1", "no launch or version change on " & $action)
		Return
	EndIf
	Check($result = 0 And StringInStr($line, '--user-data-dir="' & $expected & '"') And StringInStr($line, "--fixture"), "launch arguments " & $line)
	Check(FileExists($expected & "\EnvId"), "environment marker")
EndFunc

Func Check($ok, $label)
	If $ok Then Return
	ConsoleWrite("FAIL: " & $label & " (" & $temp & ")" & @CRLF)
	Exit 1
EndFunc
