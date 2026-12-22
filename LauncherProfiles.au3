#include-once
#include "ChromeChannels.au3"
#include "BrowserProcesses.au3"
#include "PortableProfile.au3"

Func ValidProfileName($name)
	Return StringRegExp($name, '^[\p{L}\p{N}_-][\p{L}\p{N}_ -]{0,39}\z') And StringRight($name, 1) <> " " And _
			Not StringRegExp($name, '(?i)^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$')
EndFunc

Func ProfileConfig($base, $name)
	If $name = "" Then Return $base & ".ini"
	If Not ValidProfileName($name) Then Return ""
	Return $base & ".profiles\" & $name & ".ini"
EndFunc

Func ActiveProfile($base)
	Local $name = FileRead($base & ".profiles\active.txt")
	If ValidProfileName($name) And FileExists(ProfileConfig($base, $name)) Then Return $name
	Return ""
EndFunc

Func ProfileNames($base)
	Local $files = _FileListToArray($base & ".profiles", "*.ini", $FLTA_FILES), $names = ""
	If IsArray($files) Then
		For $i = 1 To $files[0]
			Local $name = StringTrimRight($files[$i], 4)
			If ValidProfileName($name) Then $names &= "|" & $name
		Next
	EndIf
	Return $names
EndFunc

Func ActivateProfile($base, $name)
	Local $dir = $base & ".profiles", $selector = $dir & "\active.txt"
	If $name = "" Then Return Not FileExists($selector) Or FileDelete($selector)
	If Not ValidProfileName($name) Or Not FileExists(ProfileConfig($base, $name)) Then Return False
	Local $tmp = _TempFile($dir, "~active-")
	Local $file = FileOpen($tmp, $FO_OVERWRITE + $FO_UTF8)
	If $file = -1 Then Return False
	Local $ok = FileWrite($file, $name)
	FileClose($file)
	If $ok And _WinAPI_MoveFileEx($tmp, $selector, $MOVE_FILE_REPLACE_EXISTING) Then Return True
	FileDelete($tmp)
	Return False
EndFunc

; Clone saved settings, never browser data or stored credentials.
Func CreateLauncherProfile($base, $source, $name)
	If Not ValidProfileName($name) Then Return False
	Local $dir = $base & ".profiles", $dest = ProfileConfig($base, $name)
	If FileExists($dest) Or FileExists($dir & "\" & $name) Or Not DirCreate($dir) Then Return False
	Local $tmp = _TempFile($dir, "~new-")
	Local $data = RelativePath($dir & "\" & $name & "\User Data")
	If Not FileCopy($source, $tmp) Then Return False
	If IniWrite($tmp, "Settings", "UserDataDir", $data) And IniWrite($tmp, "Settings", "CacheDir", "") And _
			IniRead($tmp, "Settings", "UserDataDir", "") = $data And _WinAPI_MoveFileEx($tmp, $dest) Then Return True
	FileDelete($tmp)
	Return False
EndFunc

Func PathInside($path, $parent)
	If $path = "" Or $parent = "" Then Return False
	Local $prefix = StringRegExpReplace(_WinAPI_GetFullPathName($parent), '[\\/]+$', '') & "\"
	Return StringLeft(_WinAPI_GetFullPathName($path) & "\", StringLen($prefix)) = $prefix
EndFunc

Func InstalledVersion($dir, $exe, $slot)
	Local $parts = StringRegExp($slot, '^(Stable|Beta|Dev|Canary)-(x86|x64)-([0-9.]+)\z', 1)
	If @error Or Not ValidChromeTarget($parts[2]) Then Return ""
	Local $path = $dir & "\Versions\" & $slot
	If StringInStr(FileGetAttrib($dir & "\Versions"), "L") Or StringInStr(FileGetAttrib($path), "L") Then Return ""
	Local $version = ChromePayloadVersion($path, $exe)
	If Not ChromeVersionMatches($version, $parts[2]) Then Return ""
	Return $version
EndFunc

Func VersionReferenced($base, $path)
	If PathInside($base, $path) Then Return True
	Local $names = StringSplit(ProfileNames($base), "|", 2)
	For $i = 0 To UBound($names) - 1
		Local $ini = ProfileConfig($base, $names[$i])
		Local $app = FullPath(IniRead($ini, "Settings", "ChromePath", ".\Chrome\chrome.exe"))
		Local $channel = IniRead($ini, "Settings", "Channel", "Stable")
		Local $target = StringStripWS(IniRead($ini, "Settings", "TargetVersion", ""), 3)
		$target = ChromeVersionPath($app, $channel, IniRead($ini, "Settings", "x86", 0), $target)
		If PathInside($app, $path) Or PathInside($target, $path) Or PathInside(FullPath(IniRead($ini, "Settings", "UserDataDir", "")), $path) Or _
				PathInside(FullPath(IniRead($ini, "Settings", "CacheDir", "")), $path) Then Return True
	Next
	Return False
EndFunc

Func CanRemoveVersion($base, $path, $exe, $selected)
	If PathInside($selected, $path) Or VersionReferenced($base, $path) Or AppIsRunning($path & "\" & $exe) Then Return False
	If FileExists($path & "\User Data") Or FileExists($path & "\~updated") Or FileExists($path & "\~mychrome-rollback") Or _
			FileExists($path & "\~mychrome-previous") Then Return False
	Return VersionTreeClear($path)
EndFunc

Func VersionTreeClear($dir)
	Local $attributes = _WinAPI_GetFileAttributes($dir)
	If @error Or BitAND($attributes, 0x400) Or FileExists($dir & "\Local State") Then Return False
	Local $folders = _FileListToArray($dir, "*", $FLTA_FOLDERS)
	If @error Then Return @error = 4
	For $i = 1 To $folders[0]
		If Not VersionTreeClear($dir & "\" & $folders[$i]) Then Return False
	Next
	Return True
EndFunc

Func RecycleVersion($base, $dir, $exe, $slot, $selected)
	If Not InstalledVersion($dir, $exe, $slot) Then Return False
	Local $path = $dir & "\Versions\" & $slot
	Local $download = LockDirectory($path & "\~update", 0)
	If Not $download Then Return False
	Local $lock = LockDirectory($path, 0), $ok = False
	If $lock Then
		If CanRemoveVersion($base, $path, $exe, $selected) Then $ok = FileRecycle($path)
		UnlockDirectory($lock)
	EndIf
	UnlockDirectory($download)
	Return $ok
EndFunc

Func ResolvedDirectory($path)
	Local $handle = DllCall("kernel32.dll", "handle", "CreateFileW", "wstr", $path, "dword", 0, "dword", 7, _
			"ptr", 0, "dword", 3, "dword", 0x02000000, "ptr", 0)
	If @error Or $handle[0] = Ptr(-1) Then Return ""
	Local $resolved = _WinAPI_GetFinalPathNameByHandleEx($handle[0])
	_WinAPI_CloseHandle($handle[0])
	Return $resolved
EndFunc

; Both operations publish a fresh directory. A restore never overwrites a live profile.
Func CopyUserSnapshot($source, $parent, $prefix)
	Local $dest = $parent & "\" & $prefix & "-" & @YEAR & @MON & @MDAY & "-" & @HOUR & @MIN & @SEC
	If $parent = "" Or Not CopySnapshotTo($source, $dest) Then Return ""
	Return $dest
EndFunc

Func CopySnapshotTo($source, $dest)
	Local $parent, $name
	SplitPath($dest, $parent, $name)
	If StringRight($parent, 1) = ":" Then $parent &= "\"
	If $source = "" Or $parent = "" Or Not FileExists($source & "\Local State") Or FileExists($dest) Then Return False
	$source = StringRegExpReplace(_WinAPI_GetFullPathName($source), '[\\/]+$', '')
	Local $root = IsProfileRoot($source)
	If $root Then $source &= "\"
	Local $from = ResolvedDirectory($source), $to = ResolvedDirectory($parent)
	If Not $from Or Not $to Then Return False
	If Not $root And (PathInside($parent, $source) Or PathInside($to, $from)) Then Return False
	Local $lock = LockDirectory($source, 0)
	If Not $lock Then Return False
	Local $temp = _TempFile($parent, "~copy-"), $ok = False
	If Not ProfileInUse($source) Then
		Local $copied = $root ? CopyRootProfile($source, $temp) : DirCopy($source, $temp)
		If $root And $copied Then
			Local $files[3] = ["EnvId", "Last Version", "MyChrome.last.ini"]
			For $file In $files
				If FileExists($source & $file) And Not FileCopy($source & $file, $temp & "\" & $file) Then $copied = False
			Next
		EndIf
		$ok = $copied And FileExists($temp & "\Local State") And Not ProfileInUse($source) And _WinAPI_MoveFileEx($temp, $dest)
	EndIf
	If Not $ok And FileExists($temp) Then DirRemove($temp, 1)
	UnlockDirectory($lock)
	Return $ok
EndFunc

Func ProfileInUse($dir)
	Local $pid = ProfileBrowserPID($dir)
	Return @error Or $pid <> 0
EndFunc
