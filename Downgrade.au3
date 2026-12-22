#include-once
#include "LauncherProfiles.au3"
#include <WinAPIShPath.au3>

Global Const $DowngradeAsk = 0, $DowngradeBackup = 1, $DowngradeSeparate = 2, $DowngradeDirect = 3

; A later profile switch would send Chrome to a different directory from the one protected.
Func OverridesProfileDirectory($params)
	Local $args = _WinAPI_CommandLineToArgv("chrome.exe " & $params)
	If @error Or Not IsArray($args) Then Return True
	For $i = 2 To $args[0]
		If $args[$i] = "--" Then ExitLoop
		If StringRegExp($args[$i], "(?i)^(?:--?|/)user-data-dir(?:=|$)") Then Return True
	Next
	Return False
EndFunc

Func BrowserMajor($version)
	If Not StringRegExp($version, '^[1-9]\d{0,3}(?:\.\d{1,5}){3}\z') Then Return 0
	Return Number(StringLeft($version, StringInStr($version, ".") - 1))
EndFunc

Func ChromeLastVersion($dir)
	Local $value = StringStripWS(FileRead($dir & "\Last Version", 64), 3)
	If BrowserMajor($value) Then Return $value
	Return ""
EndFunc

; Chrome's file also reflects launches outside MyChrome. If Chrome has not
; changed it, use the actual executable recorded on the last successful Run.
Func LastProfileVersion($dir)
	If Not FileExists($dir & "\Local State") Then Return ""
	Local $native = ChromeLastVersion($dir), $state = $dir & "\MyChrome.last.ini"
	Local $last = IniRead($state, "Browser", "Version", "")
	If Not BrowserMajor($last) Then Return $native
	If $native <> "" And ($native <> IniRead($state, "Browser", "Native", "") Or _
			FileGetTime($dir & "\Last Version", 0, 1) <> IniRead($state, "Browser", "Modified", "")) Then Return $native
	Return $last
EndFunc

Func RecordProfileVersion($dir, $version, $native, $modified)
	If Not BrowserMajor($version) Then Return False
	Return IniWriteSection($dir & "\MyChrome.last.ini", "Browser", "Version=" & $version & @LF & "Native=" & $native & @LF & "Modified=" & $modified)
EndFunc

Func IsMajorDowngrade($previous, $next)
	Local $major = BrowserMajor($next)
	Return $major > 0 And BrowserMajor($previous) > $major
EndFunc

; Keep the decision local to this configuration. Restoring an INI from
; Nutstore must not silently opt a user out of backups.
Func DowngradeMode($file)
	Local $mode = IniRead($file & ".local", "Downgrade", "Mode", "")
	If Not StringRegExp($mode, "^[123]$") Then Return $DowngradeAsk
	Return Number($mode)
EndFunc

Func SetDowngradeMode($file, $mode)
	If $mode < $DowngradeAsk Or $mode > $DowngradeDirect Then Return False
	Return IniWrite($file & ".local", "Downgrade", "Mode", $mode)
EndFunc

Func IndependentProfilePath($source, $major)
	If Not $major Then Return ""
	Local $dir = StringRegExpReplace(_WinAPI_GetFullPathName($source), '[\\/]+$', '')
	If IsProfileRoot($dir) Then $dir = @LocalAppDataDir & "\MyChrome\Profiles\" & StringTrimLeft(_WinAPI_HashString($dir, 0, 16), 2)
	Return $dir & ".MyChrome-v" & $major
EndFunc

Func ExistingIndependentProfile($source, $major)
	Local $dir = IndependentProfilePath($source, $major)
	If Not FileExists($dir & "\Local State") Or BitAND(_WinAPI_GetFileAttributes($dir), 0x400) Then Return ""
	Local $environment = FileRead($source & "\EnvId")
	If $environment = "" Or FileRead($dir & "\EnvId") <> $environment Then Return ""
	If IniRead($dir & "\MyChrome.copy.ini", "Copy", "Major", "") <> String($major) Then Return ""
	Return $dir
EndFunc

Func PrepareIndependentProfile($source, $major)
	Local $dir = IndependentProfilePath($source, $major)
	If FileExists($dir) Then Return ExistingIndependentProfile($source, $major)
	Local $parent, $name
	SplitPath($dir, $parent, $name)
	If StringRight($parent, 1) = ":" Then $parent &= "\"
	If Not DirCreate($parent) Then Return ""
	Local $tmp = _TempFile($parent, "~independent-")
	If Not CopySnapshotTo($source, $tmp) Then Return ""
	If IniWrite($tmp & "\MyChrome.copy.ini", "Copy", "Major", $major) And _WinAPI_MoveFileEx($tmp, $dir) Then Return $dir
	DirRemove($tmp, 1)
	Return ""
EndFunc

Func AutomaticBackupRoot($base, $profile)
	Local $dir, $app
	SplitPath($base, $dir, $app)
	Return $dir & "\Backups\" & $app & ($profile = "" ? "" : "." & $profile)
EndFunc

Func BackupVersion($root, $name)
	Local $parts = StringRegExp($name, '^Chrome-\d{8}-\d{6}-\d{3}-(\d+(?:\.\d+){3})\z', 1)
	If @error Or Not BrowserMajor($parts[0]) Then Return ""
	Local $dir = $root & "\" & $name
	If BitAND(_WinAPI_GetFileAttributes($dir), 0x400) Or Not FileExists($dir & "\User Data\Local State") Then Return ""
	If IniRead($dir & "\auto.ini", "MyChrome", "Snapshot", "") <> $name Then Return ""
	Return $parts[0]
EndFunc

; Index zero holds the count. The timestamp precedes the version so sorting
; is independent of which Chrome branch was used.
Func AutomaticBackups($root)
	Local $names[1] = [0], $folders = _FileListToArray($root, "Chrome-*", $FLTA_FOLDERS)
	If Not IsArray($folders) Then Return $names
	ReDim $names[$folders[0] + 1]
	For $i = 1 To $folders[0]
		If BackupVersion($root, $folders[$i]) = "" Then ContinueLoop
		$names[0] += 1
		$names[$names[0]] = $folders[$i]
	Next
	ReDim $names[$names[0] + 1]
	If $names[0] > 1 Then _ArraySort($names, 1, 1)
	Return $names
EndFunc

Func BackupTreeSafe($path)
	Local $attr = _WinAPI_GetFileAttributes($path)
	If Not $attr Or BitAND($attr, 0x400) Then Return False
	Local $folders = _FileListToArray($path, "*", $FLTA_FOLDERS)
	If @error Then Return @error = 4
	For $i = 1 To $folders[0]
		If Not BackupTreeSafe($path & "\" & $folders[$i]) Then Return False
	Next
	Return True
EndFunc

Func RemoveAutomaticBackup($base, $root, $name, $recycle = True)
	If Not BackupVersion($root, $name) Then Return False
	Local $dir = $root & "\" & $name, $data = $dir & "\User Data"
	Local $lock = LockDirectory($data, 0), $ok = False
	If Not $lock Then Return False
	Local $entries = _FileListToArray($dir)
	If IsArray($entries) And $entries[0] = 2 And Not VersionReferenced($base, $dir) And Not ProfileInUse($data) And BackupTreeSafe($dir) Then
		If $recycle Then
			$ok = FileRecycle($dir)
		Else
			$ok = DirRemove($dir, 1)
		EndIf
	EndIf
	UnlockDirectory($lock)
	Return $ok
EndFunc

Func SaveAutomaticBackup($base, $root, $source, $version)
	If Not BrowserMajor($version) Or Not FileExists($source & "\Local State") Then Return ""
	If Not IsProfileRoot($source) And PathInside($root, $source) Then Return ""
	If Not DirCreate($root) Or BitAND(_WinAPI_GetFileAttributes($root), 0x400) Then Return ""
	Local $lock = LockDirectory($root, 0)
	If Not $lock Then Return ""
	Local $name = "Chrome-" & @YEAR & @MON & @MDAY & "-" & @HOUR & @MIN & @SEC & "-" & @MSEC & "-" & $version
	Local $temp = _TempFile($root, "~backup-"), $dest = $root & "\" & $name, $saved = ""
	If DirCreate($temp) And CopySnapshotTo($source, $temp & "\User Data") And _
			IniWrite($temp & "\auto.ini", "MyChrome", "Snapshot", $name) And _WinAPI_MoveFileEx($temp, $dest) Then
		$saved = $dest
		Local $names = AutomaticBackups($root)
		For $i = 4 To $names[0]
			If $names[$i] <> $name Then RemoveAutomaticBackup($base, $root, $names[$i], False)
		Next
	ElseIf FileExists($temp) Then
		DirRemove($temp, 1)
	EndIf
	UnlockDirectory($lock)
	Return $saved
EndFunc
