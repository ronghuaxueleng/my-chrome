#include-once
#include <WinAPISys.au3>
#include "WinHttp.au3"

; Omaha needs major.minor.build.revision. A numeric "10.0" loses both the minor and build.
Func ChromeWindowsVersion()
	Local $os = DllStructCreate($tagOSVERSIONINFO)
	DllStructSetData($os, "OSVersionInfoSize", DllStructGetSize($os))
	Local $result = DllCall("ntdll.dll", "long", "RtlGetVersion", "struct*", $os)
	If @error Or $result[0] <> 0 Then $os = _WinAPI_GetVersionEx()
	If Not IsDllStruct($os) Then Return ""
	Return $os.MajorVersion & "." & $os.MinorVersion & "." & $os.BuildNumber & ".0"
EndFunc

Func ChromeTargetArch($x86)
	If Number($x86) Or @OSArch = "X86" Then Return "x86"
	Return "x64"
EndFunc

; A major selects the last available patch on that branch. A four-part version is exact.
Func ValidChromeTarget($target)
	Return $target = "" Or StringRegExp($target, '^[1-9][0-9]{0,3}(?:(?:\.[0-9]{1,5}){3})?\z')
EndFunc

Func ChromeVersionMatches($version, $target)
	If $target = "" Then Return True
	If StringInStr($target, ".") Then Return $version == $target
	Return StringLeft($version, StringLen($target) + 1) == $target & "."
EndFunc

; Keep ChromePath as the default installation. Only the executable directory changes.
Func ChromeVersionPath($path, $channel, $x86, $target)
	If $target = "" Then Return $path
	If Not ValidChromeTarget($target) Or Not StringRegExp($channel, '^(Stable|Beta|Dev|Canary)\z') Then Return ""
	Local $pos = StringInStr($path, "\", 0, -1)
	If $pos = StringLen($path) Then Return ""
	Return StringLeft($path, $pos) & "Versions\" & $channel & "-" & ChromeTargetArch($x86) & "-" & $target & "\" & StringTrimLeft($path, $pos)
EndFunc

Func ChromeUpdateRequest($channel, $arch, ByRef $appId, $target = "")
	If Not ValidChromeTarget($target) Then Return ""
	Local $ap = "", $version = ChromeWindowsVersion()
	If $version = "" Then Return ""
	$appId = "{8A69D345-D564-463C-AFF1-A69D9E530F96}"
	Switch $channel
		Case "Stable"
			If $arch = "x64" Then $ap = "x64-stable-multi-chrome"
		Case "Beta"
			$ap = ($arch = "x64") ? "x64-beta-multi-chrome" : "1.1-beta"
		Case "Dev"
			$ap = ($arch = "x64") ? "x64-dev-statsdef_1" : "2.0-dev"
		Case "Canary"
			$appId = "{4EA16AC7-FD5A-47C3-875B-DBF4A2008C20}"
			If $arch = "x64" Then $ap = "x64-canary"
		Case Else
			Return ""
	EndSwitch

	Local $attributes = ""
	If $target <> "" Then
		If Not StringInStr($target, ".") Then $target &= "."
		$attributes = ' targetversionprefix="' & $target & '" rollback_allowed="true"'
	EndIf
	; Request the complete installer even when switching from a newer channel.
	Return '<?xml version="1.0" encoding="UTF-8"?>' & _
			'<request protocol="3.0" version="1.3.32.7" ismachine="0" installsource="update3web-ondemand" dedup="cr">' & _
			'<os platform="win" version="' & $version & '" sp="" arch="' & $arch & '"/>' & _
			'<app appid="' & $appId & '" version="0.0.0.0" ap="' & $ap & '" lang="zh-CN"><updatecheck' & $attributes & '/></app></request>'
EndFunc

Func ChromiumSnapshotBase($arch, $alternate = False)
	Local $base = "https://storage.googleapis.com/chromium-browser-snapshots/"
	If $alternate Then $base = "https://chromium-browser-snapshots.storage.googleapis.com/"
	If $arch = "x86" Then Return $base & "Win/"
	Return $base & "Win_x64/"
EndFunc

Func ParseChromiumSnapshot($body, $arch, $alternate, ByRef $version, ByRef $urls)
	$version = ""
	$urls = ""
	Local $revision = StringStripWS($body, 3)
	If Not StringRegExp($revision, '^[1-9]\d*\z') Then Return ""
	Local $file = $revision & "/mini_installer.exe"
	$urls = ChromiumSnapshotBase($arch, $alternate) & $file & " " & ChromiumSnapshotBase($arch, Not $alternate) & $file
	$version = $revision
	Return "ok"
EndFunc

Func ChromiumSnapshotDigest($headers)
	; Google Cloud Storage can return CRC32C and MD5 in separate or combined headers.
	Local $hash = StringRegExp($headers, '(?im)^x-goog-hash:[ \t]*(?:[^\r\n]*,[ \t]*)?md5=([a-z0-9+/]{22}==)[ \t]*(?=,|\r?$)', 1)
	If @error Then Return ""
	Local $bytes = DllStructCreate("byte[16]")
	Local $result = DllCall("crypt32.dll", "bool", "CryptStringToBinaryW", "wstr", $hash[0], "dword", 0, "dword", 1, _
			"struct*", $bytes, "dword*", 16, "ptr", 0, "ptr", 0)
	If @error Or Not $result[0] Or $result[5] <> 16 Then Return ""
	Return Hex(DllStructGetData($bytes, 1))
EndFunc

Func ReadChromiumDigest($session, $url)
	Local $parts = StringRegExp($url, '^https://([^/]+)(/.*)$', 1)
	If @error Then Return ""
	Local $connection = _WinHttpConnect($session, $parts[0], $INTERNET_DEFAULT_HTTPS_PORT)
	If Not $connection Then Return ""
	Local $request = _WinHttpOpenRequest($connection, "HEAD", $parts[1], Default, Default, Default, $WINHTTP_FLAG_SECURE)
	Local $digest = ""
	If $request Then
		If _WinHttpSetOption($request, $WINHTTP_OPTION_REDIRECT_POLICY, $WINHTTP_OPTION_REDIRECT_POLICY_NEVER) And _
				_WinHttpSendRequest($request) And _WinHttpReceiveResponse($request) And _WinHttpQueryHeaders($request, $WINHTTP_QUERY_STATUS_CODE) = 200 Then
			$digest = ChromiumSnapshotDigest(_WinHttpQueryHeaders($request))
		EndIf
		_WinHttpCloseHandle($request)
	EndIf
	_WinHttpCloseHandle($connection)
	Return $digest
EndFunc

Func ReadChromeUpdate($session, $host, $path, $data, ByRef $status)
	$status = 0
	Local $connection = _WinHttpConnect($session, $host, $INTERNET_DEFAULT_HTTPS_PORT)
	If Not $connection Then Return ""
	Local $method = ($data = "") ? "GET" : "POST", $body = ""
	Local $request = _WinHttpOpenRequest($connection, $method, $path, Default, Default, Default, $WINHTTP_FLAG_SECURE)
	If $request Then
		If $method = "POST" Then _WinHttpAddRequestHeaders($request, "Content-Type: text/xml")
		If _WinHttpSendRequest($request, Default, $data) And _WinHttpReceiveResponse($request) Then
			$status = Number(_WinHttpQueryHeaders($request, $WINHTTP_QUERY_STATUS_CODE))
			If $status = 200 Then $body = _WinHttpSimpleReadData($request, 1)
		EndIf
		_WinHttpCloseHandle($request)
	EndIf
	_WinHttpCloseHandle($connection)
	Return $body
EndFunc

; Only pair a full installer with the URLs from the requested app's update check.
Func ParseChromeUpdate($body, $appId, ByRef $version, ByRef $urls, ByRef $sha256, $target = "")
	$version = ""
	$urls = ""
	$sha256 = ""
	Local $doc = ObjCreate("Msxml2.DOMDocument.6.0")
	If Not IsObj($doc) Then Return ""
	$doc.async = False
	$doc.resolveExternals = False
	$doc.setProperty("ProhibitDTD", True)
	If Not $doc.loadXML($body) Then Return ""

	Local $check = $doc.selectSingleNode('/response/app[@appid="' & $appId & '" and @status="ok"]/updatecheck')
	If Not IsObj($check) Then Return ""
	Local $status = $check.getAttribute("status")
	If $status = "noupdate" Then Return "noupdate"
	If $status <> "ok" Then Return ""

	Local $manifest = $check.selectSingleNode("manifest")
	If Not IsObj($manifest) Then Return ""
	Local $latest = $manifest.getAttribute("version")
	If Not StringRegExp($latest, '^\d+\.\d+\.\d+\.\d+\z') Then Return ""
	If Not ChromeVersionMatches($latest, $target) Then Return "noupdate"
	Local $name = ""
	For $package In $manifest.selectNodes("packages/package")
		Local $file = $package.getAttribute("name")
		If StringRegExp($file, '(?i)^[a-z0-9_.-]+\.exe\z') Then
			If Not IsObj($package.selectSingleNode("@hash_sha256")) Then Return "nohash"
			$sha256 = $package.getAttribute("hash_sha256")
			If Not StringRegExp($sha256, '(?i)^[0-9a-f]{64}\z') Then Return "nohash"
			$name = $file
			ExitLoop
		EndIf
	Next
	If $name = "" Then Return ""

	For $url In $check.selectNodes("urls/url")
		Local $base = $url.getAttribute("codebase")
		If Not StringRegExp($base, '(?i)^https://[a-z0-9.-]+/[a-z0-9._~%/-]*\z') Then ContinueLoop
		If StringRight($base, 1) <> "/" Then $base &= "/"
		$urls &= " " & $base & $name
	Next
	If $urls = "" Then Return ""
	$urls = StringTrimLeft($urls, 1)
	$version = $latest
	Return "ok"
EndFunc
