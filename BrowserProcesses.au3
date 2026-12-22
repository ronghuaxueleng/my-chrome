#include-once
#include <WinAPIProc.au3>
#include <WinAPIShellEx.au3>
#include <WinAPISys.au3>

; Only the new process returned by ShellExecuteEx can join our private job.
; Never take ownership of an existing instance or reopen a PID at shutdown.
Func StartExternalApp($file, $args, $job)
	If Not FileExists($file) Or ProcessExists(StringRegExpReplace($file, '.*\\', '')) Then Return False
	Local $dir = StringRegExpReplace($file, '\\[^\\]+$', '')
	If Not $job Then Return ShellExecute($file, $args, $dir) <> 0

	Local $path = DllStructCreate("wchar[" & (StringLen($file) + 1) & "]")
	Local $params = DllStructCreate("wchar[" & (StringLen($args) + 1) & "]")
	Local $cwd = DllStructCreate("wchar[" & (StringLen($dir) + 1) & "]")
	DllStructSetData($path, 1, $file)
	DllStructSetData($params, 1, $args)
	DllStructSetData($cwd, 1, $dir)
	Local $info = DllStructCreate($tagSHELLEXECUTEINFO)
	$info.Size = DllStructGetSize($info)
	$info.Mask = $SEE_MASK_NOCLOSEPROCESS
	$info.File = DllStructGetPtr($path)
	$info.Parameters = DllStructGetPtr($params)
	$info.Directory = DllStructGetPtr($cwd)
	$info.Show = @SW_SHOWNORMAL
	If Not _WinAPI_ShellExecuteEx($info) Or Not $info.hProcess Then Return False
	Local $tracked = _WinAPI_AssignProcessToJobObject($job, $info.hProcess)
	_WinAPI_CloseHandle($info.hProcess)
	Return $tracked
EndFunc

; A thread-specific WH_MOUSE hook requires the same bitness in both processes.
Func BrowserMouseThread($window, $browserPID)
	Local $owner = 0, $thread = _WinAPI_GetWindowThreadProcessId($window, $owner)
	If Not $thread Or $owner <> $browserPID Then Return 0
	If @OSArch <> "X86" Then
		Local $wow64 = _WinAPI_IsWow64Process($owner)
		If @error Then Return 0
		If ($wow64 And @AutoItX64) Or (Not $wow64 And Not @AutoItX64) Then Return SetError(1, 0, 0)
	EndIf
	Return $thread
EndFunc

Func GethWndbyPID($pid, $class = ".*", $title = ".*")
	Local $list = WinList("[REGEXPCLASS:(?i)" & $class & "; REGEXPTITLE:(?i)" & $title & "]")
	For $i = 1 To $list[0][0]
		If Not BitAND(WinGetState($list[$i][1]), 2) Then ContinueLoop ; ignore hidden windows
		If $pid = WinGetProcess($list[$i][1]) Then
			;ConsoleWrite("--> " & $list[$i][1] & "-" & $list[$i][0] & @CRLF)
			Return $list[$i][1]
		EndIf
	Next
EndFunc

Func ProfileBrowserPID($dataDir)
	Local $window = DllCall("user32.dll", "hwnd", "FindWindowExW", "hwnd", -3, "hwnd", 0, "wstr", "Chrome_MessageWindow", "wstr", $dataDir)
	If @error Then Return SetError(1, 0, 0)
	If Not $window[0] Then Return 0
	Local $pid
	If Not _WinAPI_GetWindowThreadProcessId($window[0], $pid) Then Return SetError(1, 0, 0)
	Return $pid
EndFunc

Func OtherChromeUsesProfile($dataDir, $path)
	Local $pid = ProfileBrowserPID($dataDir)
	If Not $pid Then Return False
	Local $owner = GetProcPath($pid)
	Return $owner <> "" And $owner <> _WinAPI_GetFullPathName($path)
EndFunc

Func BrowserForProfile($dataDir, $path)
	Local $pid = ProfileBrowserPID($dataDir)
	If $pid And GetProcPath($pid) = _WinAPI_GetFullPathName($path) Then Return $pid
	Return 0
EndFunc

Func AppIsRunning($AppPath)
	$AppPath = _WinAPI_GetFullPathName($AppPath)
	Local $exe = StringRegExpReplace($AppPath, '.*\\', '')
	Local $list = ProcessList($exe)
	For $i = 1 To $list[0][0]
		If GetProcPath($list[$i][1]) = $AppPath Then
			Return $list[$i][1]
		EndIf
	Next
	Return 0
EndFunc   ;==>AppIsRunning

;~ 等待 chrome 浏览器关闭
Func ChromeIsRunning($AppPath, $msg, $parent = 0)
	$AppPath = _WinAPI_GetFullPathName($AppPath)
	If Not AppIsRunning($AppPath) Then Return 0
	Local $list, $pid, $var = MsgBox(52, 'MyChrome', $msg, 0, $parent)
	If $var <> 6 Then Return 1
	Local $exe = StringRegExpReplace($AppPath, '.*\\', '')
	For $j = 1 To 20
		; close chrome
		$list = WinList("[REGEXPCLASS:(?i)Chrome; REGEXPTITLE:\S+]")
		For $i = 1 To $list[0][0]
			$pid = WinGetProcess($list[$i][1])
			If GetProcPath($pid) = $AppPath Then
				WinClose($list[$i][1])
				WinWaitClose($list[$i][1], "", 2)
			EndIf
		Next
		; kill chrome processes
		Sleep(1000)
		$list = ProcessList($exe)
		For $i = 1 To $list[0][0]
			If GetProcPath($list[$i][1]) = $AppPath Then
				ProcessClose($list[$i][1])
			EndIf
		Next
		If Not AppIsRunning($AppPath) Then Return 0
	Next
	Return 1
EndFunc   ;==>ChromeIsRunning

; QueryFullProcessImageName works for both native and WOW64 targets.
Func GetProcPath($pid = @AutoItPID)
	Local $process = _WinAPI_OpenProcess(0x1000, False, $pid)
	If Not $process Then Return ""
	Local $result = DllCall("kernel32.dll", "bool", "QueryFullProcessImageNameW", "handle", $process, "dword", 0, "wstr", "", "dword*", 32768)
	Local $failed = @error
	_WinAPI_CloseHandle($process)
	If $failed Or Not $result[0] Then Return ""
	Return $result[3]
EndFunc

Func StartExternalApps($commands, $job = 0)
	If $commands = "" Then Return
	Local $items = StringSplit($commands, "||", 1)
	For $i = 1 To $items[0]
		Local $parts = StringRegExp($items[$i], '^"(.*?)" *(.*)', 1)
		If @error Then
			StartExternalApp(FullPath($items[$i]), "", $job)
		Else
			StartExternalApp(FullPath($parts[0]), $parts[1], $job)
		EndIf
	Next
EndFunc

Func SplitPath($path, ByRef $dir, ByRef $file)
	Local $pos = StringInStr($path, "\", 0, -1)
	If $pos = 0 Then
		$dir = "."
		$file = $path
	Else
		$dir = StringLeft($path, $pos - 1)
		$file = StringMid($path, $pos + 1)
	EndIf
EndFunc   ;==>SplitPath

;~ 绝对路径转成相对于脚本目录的相对路径，
;~ 如 .\dir1\dir2 或 ..\dir2
Func RelativePath($path)
	If $path = "" Then Return $path
	If StringLeft($path, 1) = "%" Then Return $path
	If Not StringInStr($path, ":") And StringLeft($path, 2) <> "\\" Then Return $path
	If StringLeft(@ScriptDir, 3) <> StringLeft($path, 3) Then Return $path ; different driver
	If StringRight($path, 1) <> "\" Then $path &= "\"
	Local $r = '.\'
	Local $pos, $dir = @ScriptDir & "\"
	While 1
		$path = StringReplace($path, $dir, $r)
		If @extended Then ExitLoop
		$pos = StringInStr($dir, "\", 0, -2)
		If $pos = 0 Then ExitLoop
		$dir = StringLeft($dir, $pos)
		If StringLeft($r, 2) = '.\' Then
			$r = '..\'
		Else
			$r = '..\' & $r
		EndIf
	WEnd
	If StringRight($path, 1) = "\" Then $path = StringTrimRight($path, 1)
	Return $path
EndFunc   ;==>RelativePath

;~ 相对于脚本目录的相对路径转换成绝对路径，输出结果结尾没有 “\”。
Func FullPath($path)
	If $path = "" Then Return $path
	If StringLeft($path, 1) = "%" Then Return $path
	If StringInStr($path, ":\") Or StringLeft($path, 2) = "\\" Then Return $path
	If StringRight($path, 1) <> "\" Then $path &= "\"
	Local $dir = @ScriptDir
	If StringLeft($path, 2) = ".\" Then
		$path = StringReplace($path, '.', $dir, 1)
	ElseIf StringLeft($path, 3) <> "..\" Then
		$path = $dir & "\" & $path
	Else
		Local $i, $n, $pos
		$path = StringReplace($path, "..\", "")
		$n = @extended
		For $i = 1 To $n
			$pos = StringInStr($dir, "\", 0, -1)
			If $pos = 0 Then ExitLoop
			$dir = StringLeft($dir, $pos - 1)
		Next
		$path = $dir & "\" & $path
	EndIf
	If StringRight($path, 1) = "\" Then $path = StringTrimRight($path, 1)
	Return $path
EndFunc   ;==>FullPath
