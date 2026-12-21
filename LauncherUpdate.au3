#include-once
#include <Crypt.au3>
#include <File.au3>
#include <WinAPIFiles.au3>
#include "WinHttp.au3"

Global Const $AppUpdateHost = "raw.githubusercontent.com"
Global Const $AppMaintainer = "ronghuaxueleng"
Global Const $AppRepository = $AppMaintainer & "/my-chrome"
Global Const $AppHomepage = "https://github.com/" & $AppRepository
Global Const $AppUpdateRoot = "/" & $AppRepository & "/master/"

; Both the manifest and archives come from this repository with normal TLS validation.
Func ReadReleaseManifest($agent, $server, $port)
	Local $session
	If Not $server Then
		$session = _WinHttpOpen($agent)
	Else
		$session = _WinHttpOpen($agent, $WINHTTP_ACCESS_TYPE_NAMED_PROXY, $server & ":" & $port)
	EndIf
	If Not $session Then Return ""
	_WinHttpSetTimeouts($session, 5000, 5000, 10000, 10000)
	Local $connection = _WinHttpConnect($session, $AppUpdateHost, 443), $request, $manifest = ""
	If $connection Then $request = _WinHttpOpenRequest($connection, "GET", $AppUpdateRoot & "Update.txt", Default, Default, Default, $WINHTTP_FLAG_SECURE)
	If $request And _WinHttpSetOption($request, $WINHTTP_OPTION_REDIRECT_POLICY, $WINHTTP_OPTION_REDIRECT_POLICY_NEVER) And _
			_WinHttpSendRequest($request) And _WinHttpReceiveResponse($request) And _WinHttpQueryHeaders($request, $WINHTTP_QUERY_STATUS_CODE) = 200 Then
		$manifest = _WinHttpSimpleReadData($request, 1)
	EndIf
	If $request Then _WinHttpCloseHandle($request)
	If $connection Then _WinHttpCloseHandle($connection)
	_WinHttpCloseHandle($session)
	Return $manifest
EndFunc

Func ReleaseField($manifest, $key)
	Local $values = StringRegExp($manifest, '(?m)^\x{FEFF}?' & $key & '=([^\r\n]*)\r?$', 3)
	If @error Or UBound($values) <> 1 Then Return ""
	Return StringStripWS($values[0], 3)
EndFunc

Func ReleaseArchiveURL($version, $suffix)
	If Not StringRegExp($version, '^\d+(?:\.\d+){1,3}$') Then Return ""
	Return "https://" & $AppUpdateHost & $AppUpdateRoot & "release/MyChrome_v" & $version & $suffix & ".7z"
EndFunc

Func VerifyReleaseArchive($file, $digest)
	If Not StringRegExp($digest, '(?i)^[a-f0-9]{64}$') Then Return False
	Local $actual = _Crypt_HashFile($file, $CALG_SHA_256)
	If @error Then Return False
	Return String($actual) = "0x" & $digest
EndFunc

Func InstallLauncherArchive($file, $digest, $exe, $temp)
	If Not VerifyReleaseArchive($file, $digest) Then Return False
	If Not FileInstall("7zr.exe", $temp & "\7zr.exe", 1) Then Return False
	Local $result = RunWait('"' & $temp & '\7zr.exe" e "' & $file & '" MyChrome.exe -y', $temp, @SW_HIDE)
	If @error Or $result <> 0 Or Not FileExists($temp & "\MyChrome.exe") Then Return False
	; Windows allows a running image to be renamed. Restore its original name if installation fails.
	If Not _WinAPI_MoveFileEx($exe, $exe & ".bak", $MOVE_FILE_REPLACE_EXISTING) Then Return False
	If _WinAPI_MoveFileEx($temp & "\MyChrome.exe", $exe) Then Return True
	_WinAPI_MoveFileEx($exe & ".bak", $exe)
	Return False
EndFunc
