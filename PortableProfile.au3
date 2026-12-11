#include-once
#include <Security.au3>
#include "UpdateFiles.au3"

Func ProfileEnvironment($machine)
	Local $token = _Security__OpenProcessToken(_WinAPI_GetCurrentProcess(), $TOKEN_QUERY)
	If Not $token Then Return ""
	Local $user = _Security__GetTokenInformation($token, $TOKENUSER)
	_WinAPI_CloseHandle($token)
	If Not IsDllStruct($user) Then Return ""
	Local $sid = _Security__SidToStringSid(DllStructGetData(DllStructCreate("ptr", DllStructGetPtr($user)), 1))
	If Not $sid Then Return ""
	Return $machine & "-" & StringTrimLeft(_WinAPI_HashString($sid, 0, 16), 2)
EndFunc

Func WriteProfileMarker($dir, $environment)
	If Not $environment Then Return False
	Local $temp = _TempFile($dir, "~env-")
	If Not FileWrite($temp, $environment) Then Return False
	If _WinAPI_MoveFileEx($temp, $dir & "\EnvId", $MOVE_FILE_REPLACE_EXISTING) Then Return True
	FileDelete($temp)
	Return False
EndFunc

; A legacy marker identifies only the machine. An unmarked existing profile has unknown origin.
; Return the proposed sibling path so that the caller can ask before copying it.
Func SelectProfile($dir, $machine, $environment)
	$dir = StringRegExpReplace(_WinAPI_GetFullPathName($dir), '[\\/]+$', '')
	If Not FileExists($dir) And Not DirCreate($dir) Then Return SetError(1, 0, "")
	Local $marker = FileRead($dir & "\EnvId")
	Local $root = IsProfileRoot($dir), $source = $dir
	If $root Then $source &= "\"
	If $marker = $environment Then Return $source
	If ($marker = $machine Or $marker = "") And Not FileExists($dir & "\Local State") Then
		If WriteProfileMarker($source, $environment) Then Return $source
		Return SetError(1, 0, "")
	EndIf
	Local $copy = $dir & ".MyChrome-" & $environment
	If $root Then $copy = @LocalAppDataDir & "\MyChrome\Profiles\" & StringTrimLeft(_WinAPI_HashString($dir, 0, 16), 2) & "-" & $environment
	If Not FileExists($copy) Then
		If $marker = $machine Then Return SetExtended(2, $copy)
		Return SetExtended(1, $copy)
	EndIf
	If FileRead($copy & "\EnvId") = $environment Then Return $copy
	Return SetError(1, 0, "")
EndFunc

Func IsProfileRoot($dir)
	Return StringRegExp($dir, '(?i)^(?:[a-z]:|\\\\[^\\]+\\[^\\]+)\\?$')
EndFunc

; A profile at a drive/share root can share its directory with unrelated files.
Func CopyRootProfile($dir, $temp)
	If Not DirCreate($temp) Then Return False
	If FileExists($dir & "\Local State") And Not FileCopy($dir & "\Local State", $temp & "\Local State") Then Return False
	Local $folders = _FileListToArray($dir, "*", $FLTA_FOLDERS)
	If @error Then Return @error = 4
	For $i = 1 To UBound($folders) - 1
		Local $from = $dir & "\" & $folders[$i]
		If FileExists($from & "\Preferences") Then
			If Not DirCopy($from, $temp & "\" & $folders[$i]) Then Return False
		EndIf
	Next
	Return True
EndFunc

Func CopyProfileForEnvironment($dir, $copy, $environment)
	$dir = StringRegExpReplace(_WinAPI_GetFullPathName($dir), '[\\/]+$', '')
	Local $parent = StringLeft($copy, StringInStr($copy, "\", 0, -1))
	If Not DirCreate($parent) Then Return False
	Local $temp = _TempFile($parent, "~profile-")
	Local $copied
	If IsProfileRoot($dir) Then
		$copied = CopyRootProfile($dir & "\", $temp)
	Else
		$copied = DirCopy($dir, $temp)
	EndIf
	If $copied Then
		If WriteProfileMarker($temp, $environment) And _WinAPI_MoveFileEx($temp, $copy) Then Return True
	EndIf
	If FileExists($temp) Then DirRemove($temp, 1)
	Return False
EndFunc
