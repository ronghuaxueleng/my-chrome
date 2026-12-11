#include-once
#include <FileConstants.au3>
#include <StringConstants.au3>
#include "WinHttp.au3"

Global Const $NutstoreHost = "dav.jianguoyun.com"
Global Const $NutstoreFileError = -1

Func NutstoreConfigPath($folder, $iniName)
	$folder = StringReplace(StringStripWS($folder, 3), "\", "/")
	$folder = StringRegExpReplace($folder, '^/+|/+$', '')
	If $folder = "" Or StringRegExp($folder, '(^|/)\.{1,2}(/|$)|//|[:\x00-\x1f\x7f]') Then Return ""
	Local $bytes = Hex(StringToBinary($folder & "/" & $iniName, $SB_UTF8)), $path = "/dav/"
	For $i = 1 To StringLen($bytes) Step 2
		Local $byte = StringMid($bytes, $i, 2), $char = Chr(Dec($byte))
		If StringRegExp($char, '^[A-Za-z0-9._~/-]$') Then
			$path &= $char
		Else
			$path &= "%" & $byte
		EndIf
	Next
	Return $path
EndFunc

Func UploadNutstoreConfig($file, $path, $account, $password, $proxy)
	Local $session
	If $proxy = "" Then
		$session = _WinHttpOpen("MyChrome")
	Else
		$session = _WinHttpOpen("MyChrome", $WINHTTP_ACCESS_TYPE_NAMED_PROXY, $proxy)
	EndIf
	If Not $session Then Return 0
	_WinHttpSetTimeouts($session, 5000, 5000, 10000, 15000)
	Local $connection = _WinHttpConnect($session, $NutstoreHost, $INTERNET_DEFAULT_HTTPS_PORT)
	Local $request, $status = 0
	If $connection Then
		$request = _WinHttpOpenRequest($connection, "PUT", $path, Default, Default, Default, BitOR($WINHTTP_FLAG_SECURE, $WINHTTP_FLAG_ESCAPE_DISABLE))
		If $request Then
			$status = NutstorePutFile($request, $file, $account, $password)
			_WinHttpCloseHandle($request)
		EndIf
		_WinHttpCloseHandle($connection)
	EndIf
	_WinHttpCloseHandle($session)
	Return $status
EndFunc

; Return the server's HTTP status, zero on transport failure or $NutstoreFileError on read failure.
Func NutstorePutFile($request, $file, $account, $password)
	Local $handle = FileOpen($file, $FO_BINARY)
	If $handle = -1 Then Return $NutstoreFileError
	Local $contents = FileRead($handle), $readError = @error
	FileClose($handle)
	Local $length = BinaryLen($contents)
	If $readError Or Not $length Then Return $NutstoreFileError

	If Not _WinHttpSetOption($request, $WINHTTP_OPTION_REDIRECT_POLICY, $WINHTTP_OPTION_REDIRECT_POLICY_NEVER) Then Return 0
	If Not _WinHttpSetCredentials($request, $WINHTTP_AUTH_TARGET_SERVER, $WINHTTP_AUTH_SCHEME_BASIC, $account, $password) Then Return 0
	If Not _WinHttpAddRequestHeaders($request, "Content-Type: application/octet-stream") Then Return 0
	If Not _WinHttpSendRequest($request, Default, Default, $length) Then Return 0
	If Not _WinHttpWriteData($request, $contents, 1) Or @extended <> $length Then Return 0
	If Not _WinHttpReceiveResponse($request) Then Return 0
	Return Number(_WinHttpQueryHeaders($request, $WINHTTP_QUERY_STATUS_CODE))
EndFunc
