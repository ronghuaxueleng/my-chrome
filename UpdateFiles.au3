#include-once
#include <Crypt.au3>
#include <File.au3>
#include <WinAPIFiles.au3>
#include <WinAPIProc.au3>
#include <WinAPIMisc.au3>

Func LockDirectory($dir, $timeout = 30000)
	Local $path = StringLower(StringRegExpReplace(_WinAPI_GetFullPathName($dir), '[\\/]+$', ''))
	Local $mutex = _WinAPI_CreateMutex("Global\MyChrome-" & _WinAPI_HashString($path, 0, 16), False)
	If Not $mutex Then Return 0
	Local $wait = _WinAPI_WaitForSingleObject($mutex, $timeout)
	If $wait = 0 Or $wait = 128 Then Return $mutex ; acquired, including an abandoned mutex
	_WinAPI_CloseHandle($mutex)
	Return 0
EndFunc

Func UnlockDirectory($mutex)
	_WinAPI_ReleaseMutex($mutex)
	_WinAPI_CloseHandle($mutex)
EndFunc

; Require the upstream digest on both fresh downloads and retries. The local
; SHA-256 also binds the cache record to the bytes from the completed download.
Func VerifiedChromeDigest($file, $target, $expected)
	If StringLeft($target, 9) = "Chromium-" Then
		If Not StringRegExp($expected, '(?i)^[0-9a-f]{32}\z') Then Return ""
		Local $md5 = _Crypt_HashFile($file, $CALG_MD5)
		If @error Or Hex($md5) <> $expected Then Return ""
	Else
		If Not StringRegExp($expected, '(?i)^[0-9a-f]{64}\z') Then Return ""
	EndIf
	Local $hash = _Crypt_HashFile($file, $CALG_SHA_256)
	If @error Then Return ""
	If StringLen($expected) = 64 And Hex($hash) <> $expected Then Return ""
	Return Hex($hash)
EndFunc

Func RememberChromeInstaller($dir, $target, $expected)
	Local $digest = VerifiedChromeDigest($dir & "\chrome_installer.exe", $target, $expected)
	If $digest = "" Then Return False
	Return IniWriteSection($dir & "\Update.ini", "Complete", "Target=" & $target & @LF & "SHA256=" & $digest)
EndFunc

Func CachedChromeInstaller($dir, $target, $expected)
	Local $ini = $dir & "\Update.ini"
	If IniRead($ini, "Complete", "Target", "") <> $target Then Return False
	Local $digest = IniRead($ini, "Complete", "SHA256", "")
	If Not StringRegExp($digest, '(?i)^[0-9a-f]{64}\z') Then Return False
	Return VerifiedChromeDigest($dir & "\chrome_installer.exe", $target, $expected) = $digest
EndFunc

Func UnpackChromeInstaller($installer, $temp)
	Local $tool = $temp & "\7zr.exe"
	If Not FileInstall("7zr.exe", $tool, 1) Then Return False
	Local $result = RunWait('"' & $tool & '" x "' & $installer & '" -y', $temp, @SW_HIDE)
	If @error Or $result <> 0 Then Return False
	; Uncompressed Chrome installers already contain Chrome-bin. Chromium and older
	; installers wrap that directory in a second archive.
	If FileExists($temp & "\Chrome-bin\chrome.exe") Then Return True
	If Not FileExists($temp & "\chrome.7z") Then Return False
	$result = RunWait('"' & $tool & '" x "' & $temp & '\chrome.7z" -y', $temp, @SW_HIDE)
	Return Not @error And $result = 0 And FileExists($temp & "\Chrome-bin\chrome.exe")
EndFunc

Func ChromePayloadVersion($dir, $exe = "chrome.exe")
	Local $version = FileGetVersion($dir & "\chrome.dll")
	If @error Or $version = "0.0.0.0" Then Return ""
	If FileGetVersion($dir & "\" & $exe) <> $version Or @error Then Return ""
	Return $version
EndFunc

; The caller holds the browser-directory mutex during staging, recovery, application and launch.
Func RecoverChromeFiles($dir)
	Local $stage = $dir & "\~updated", $previous = $dir & "\~mychrome-previous"
	If FileExists($previous) Then
		If FileExists($stage) Then
			If Not DirRemove($previous, 1) Then Return False
		ElseIf Not _WinAPI_MoveFileEx($previous, $stage) Then
			Return False
		EndIf
	EndIf

	Local $undo = $dir & "\~mychrome-rollback"
	If Not FileExists($undo) Then Return True
	; Moving the stage into the rollback directory commits the complete installation.
	; After that point only garbage collection may be outstanding.
	If FileExists($stage) And FileExists($undo & "\entries") Then
		Local $entries = _FileListToArray($undo & "\entries", "*", $FLTA_FOLDERS)
		If @error And @error <> 4 Then Return False
		For $i = 1 To UBound($entries) - 1
			Local $entry = $undo & "\entries\" & $entries[$i], $target = $dir & "\" & $entries[$i]
			If Not FileExists($entry & "\old") And Not FileExists($entry & "\added") Then ContinueLoop
			If FileExists($target) Then
				If Not _WinAPI_MoveFileEx($target, $entry & "\discard") Then Return False
			EndIf
			If FileExists($entry & "\old") Then
				If Not _WinAPI_MoveFileEx($entry & "\old", $target) Then Return False
			EndIf
		Next
	EndIf
	Return DirRemove($undo, 1)
EndFunc

Func StageChromeFiles($dir, $payload)
	If Not ChromePayloadVersion($payload) Or Not RecoverChromeFiles($dir) Then Return False
	Local $stage = $dir & "\~updated", $previous = $dir & "\~mychrome-previous"
	If FileExists($stage) Then
		If Not _WinAPI_MoveFileEx($stage, $previous) Then Return False
	EndIf
	If Not _WinAPI_MoveFileEx($payload, $stage) Then
		If FileExists($previous) Then _WinAPI_MoveFileEx($previous, $stage)
		Return False
	EndIf
	If FileExists($previous) Then DirRemove($previous, 1)
	Return True
EndFunc

Func StageChromeLayout($source, $version, $payload, $dir)
	If FileGetVersion($source & "\" & $version & "\chrome.dll") <> $version Then Return False
	If Not DirCopy($source & "\" & $version, $payload) Then Return False
	Local $files = _FileListToArray($source, "*", $FLTA_FILES)
	If @error Then Return False
	For $i = 1 To $files[0]
		If Not FileCopy($source & "\" & $files[$i], $payload & "\" & $files[$i], 1) Then Return False
	Next
	Return StageChromeFiles($dir, $payload)
EndFunc

Func InstallChromeEntry($source, $target, $entry)
	If Not DirCreate($entry) Then Return False
	Local $candidate = $entry & "\incoming"
	If StringInStr(FileGetAttrib($source), "D") Then
		; Keep any existing files in this subdirectory that the package does not supply.
		If FileExists($target) Then
			If Not DirCopy($target, $candidate) Then Return False
		EndIf
		If Not DirCopy($source, $candidate, 1) Then Return False
	Else
		If Not FileCopy($source, $candidate) Then Return False
	EndIf
	If FileExists($target) Then
		If Not _WinAPI_MoveFileEx($target, $entry & "\old") Then Return False
	Else
		If Not FileWrite($entry & "\added", "1") Then Return False
	EndIf
	Return _WinAPI_MoveFileEx($candidate, $target)
EndFunc

; Error 1 leaves the previous installation usable. Error 2 requires recovery before launch.
Func ApplyChromeFiles($dir, $exe)
	If Not RecoverChromeFiles($dir) Then Return SetError(2, 0, "")
	Local $stage = $dir & "\~updated", $undo = $dir & "\~mychrome-rollback"
	If Not FileExists($stage) Then Return ""
	Local $version = ChromePayloadVersion($stage)
	If Not $version Then Return SetError(1, 0, "")
	If $exe <> "chrome.exe" And FileExists($stage & "\" & $exe) Then Return SetError(1, 0, "")
	Local $files = _FileListToArray($stage)
	If @error Then Return SetError(1, 0, "")

	For $i = 1 To $files[0]
		Local $name = $files[$i]
		If $name = "chrome.exe" Then $name = $exe
		If StringRegExp($name, '(?i)^~(?:updated?|mychrome-(?:rollback|previous))$') Then ExitLoop
		If Not InstallChromeEntry($stage & "\" & $files[$i], $dir & "\" & $name, $undo & "\entries\" & $name) Then ExitLoop
	Next
	If $i > $files[0] And ChromePayloadVersion($dir, $exe) = $version Then
		If _WinAPI_MoveFileEx($stage, $undo & "\applied") Then
			DirRemove($undo, 1)
			Return $version
		EndIf
	EndIf
	If Not RecoverChromeFiles($dir) Then Return SetError(2, 0, "")
	Return SetError(1, 0, "")
EndFunc
