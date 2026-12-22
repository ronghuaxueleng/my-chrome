#include-once
#include <FileConstants.au3>
#include <StringConstants.au3>
#include <WinAPI.au3>
#include "WinHttp.au3"
#include "ChromeChannels.au3"
#include <File.au3>
#include <WinAPIFiles.au3>

Global Const $NutstoreHost = "dav.jianguoyun.com"
Global Const $NutstoreFileError = -1
Global Const $NutstoreCredential = "dword Flags;dword Type;ptr TargetName;ptr Comment;dword WrittenLow;dword WrittenHigh;" & _
		"dword BlobSize;ptr Blob;dword Persist;dword AttributeCount;ptr Attributes;ptr TargetAlias;ptr UserName"

; Scope the Windows generic credential to this launcher configuration on this PC.
Func NutstoreCredentialTarget($file)
	Return "MyChrome:Nutstore:" & StringLower(_WinAPI_GetFullPathName($file))
EndFunc

Func NutstoreReadPassword($file, $account)
	If $account = "" Then Return ""
	Local $result = DllCall("advapi32.dll", "bool", "CredReadW", "wstr", NutstoreCredentialTarget($file), "dword", 1, "dword", 0, "ptr*", 0)
	If @error Or Not $result[0] Then Return ""
	Local $entry = DllStructCreate($NutstoreCredential, $result[4]), $password = ""
	If $entry.UserName And _WinAPI_GetString($entry.UserName) = $account And $entry.BlobSize > 0 Then
		Local $blob = DllStructCreate("byte[" & $entry.BlobSize & "]", $entry.Blob)
		$password = BinaryToString(DllStructGetData($blob, 1), $SB_UTF16LE)
	EndIf
	DllCall("advapi32.dll", "none", "CredFree", "ptr", $result[4])
	Return $password
EndFunc

Func NutstoreWritePassword($file, $account, $password)
	Local $target = NutstoreCredentialTarget($file), $result
	If $account = "" Or $password = "" Then
		$result = DllCall("advapi32.dll", "bool", "CredDeleteW", "wstr", $target, "dword", 1, "dword", 0)
		If @error Then Return False
		Return $result[0] Or _WinAPI_GetLastError() = 1168 ; already absent
	EndIf

	Local $name = DllStructCreate("wchar[" & (StringLen($target) + 1) & "]")
	Local $user = DllStructCreate("wchar[" & (StringLen($account) + 1) & "]")
	Local $secret = DllStructCreate("wchar[" & (StringLen($password) + 1) & "]")
	DllStructSetData($name, 1, $target)
	DllStructSetData($user, 1, $account)
	DllStructSetData($secret, 1, $password)
	Local $entry = DllStructCreate($NutstoreCredential)
	$entry.Type = 1 ; CRED_TYPE_GENERIC
	$entry.Persist = 2 ; CRED_PERSIST_LOCAL_MACHINE, current Windows user
	$entry.TargetName = DllStructGetPtr($name)
	$entry.UserName = DllStructGetPtr($user)
	$entry.Blob = DllStructGetPtr($secret)
	$entry.BlobSize = DllStructGetSize($secret) - 2
	$result = DllCall("advapi32.dll", "bool", "CredWriteW", "struct*", $entry, "dword", 0)
	Return Not @error And $result[0]
EndFunc

Func SaveNutstoreSettings($file, $account, $folder, $password)
	Local $previous = IniRead($file, "Nutstore", "Account", "")
	If Not ($previous == $account) Or Not (IniRead($file, "Nutstore", "Folder", "") == $folder) Then
		Local $settings = "Account=" & $account & @LF & "Folder=" & $folder
		If Not IniWriteSection($file, "Nutstore", $settings) Then Return False
	EndIf
	; Default means the user left the masked password untouched.
	If IsKeyword($password) Or ($previous = "" And $password = "") Then Return True
	Return NutstoreWritePassword($file, $account, $password)
EndFunc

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

Func TransferNutstoreConfig($file, $path, $account, $password, $proxy, $restore)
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
		$request = _WinHttpOpenRequest($connection, $restore ? "GET" : "PUT", $path, Default, Default, Default, BitOR($WINHTTP_FLAG_SECURE, $WINHTTP_FLAG_ESCAPE_DISABLE))
		If $request Then
			If $restore Then
				$status = NutstoreGetFile($request, $file, $account, $password)
			Else
				$status = NutstorePutFile($request, $file, $account, $password)
			EndIf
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

; Download to a new file beside the live INI. Do not follow redirects with credentials.
Func NutstoreGetFile($request, $file, $account, $password)
	If Not _WinHttpSetOption($request, $WINHTTP_OPTION_REDIRECT_POLICY, $WINHTTP_OPTION_REDIRECT_POLICY_NEVER) Then Return 0
	If Not _WinHttpSetCredentials($request, $WINHTTP_AUTH_TARGET_SERVER, $WINHTTP_AUTH_SCHEME_BASIC, $account, $password) Then Return 0
	If Not _WinHttpSendRequest($request) Or Not _WinHttpReceiveResponse($request) Then Return 0
	Local $status = Number(_WinHttpQueryHeaders($request, $WINHTTP_QUERY_STATUS_CODE))
	If $status <> 200 Then Return $status
	Local $length = Number(_WinHttpQueryHeaders($request, $WINHTTP_QUERY_CONTENT_LENGTH))
	Local $limit = 1024 * 1024, $data = Binary("")
	If $length > $limit Or FileExists($file) Then Return $NutstoreFileError
	While True
		Local $chunk = _WinHttpReadData($request, 2, 16384)
		If @error = -1 Then ExitLoop
		If @error Then Return 0
		$data &= $chunk
		If BinaryLen($data) > $limit Then Return $NutstoreFileError
	WEnd
	If Not BinaryLen($data) Or ($length And BinaryLen($data) <> $length) Then Return $NutstoreFileError
	Local $handle = FileOpen($file, $FO_BINARY + $FO_OVERWRITE)
	If $handle = -1 Then Return $NutstoreFileError
	Local $ok = FileWrite($handle, $data)
	FileClose($handle)
	If Not $ok Or FileGetSize($file) <> BinaryLen($data) Then Return $NutstoreFileError
	Return 200
EndFunc

Func ValidCloudConfig($file)
	Local $channel = IniRead($file, "Settings", "Channel", "")
	Local $target = IniRead($file, "Settings", "TargetVersion", "")
	Return StringRegExp(IniRead($file, "Settings", "AppVersion", ""), "^\d+(\.\d+){1,3}$") And _
			StringRegExp($channel, "^(Stable|Beta|Dev|Canary|Chromium)$") And ValidChromeTarget($target) And _
			($target = "" Or $channel <> "Chromium") And IniRead($file, "Settings", "ChromePath", "") <> "" And _
			IniRead($file, "Settings", "UserDataDir", "") <> "" And StringRegExp(IniRead($file, "Settings", "DownloadThreads", "3"), "^([1-9]|10)$")
EndFunc

Func RestoreCloudConfig($file, $candidate)
	If Not ValidCloudConfig($candidate) Then Return ""
	Local $dir = StringLeft($file, StringInStr($file, "\", 0, -1))
	Local $backup = _TempFile($dir, "MyChrome-before-restore-", ".bak")
	If Not FileCopy($file, $backup) Then Return ""
	If _WinAPI_MoveFileEx($candidate, $file, $MOVE_FILE_REPLACE_EXISTING) Then Return $backup
	FileDelete($backup)
	Return ""
EndFunc
