#include-once
#Region get Chrome update info
; DLInfo: version | space-separated URLs | complete | success | error | message | official digest (Chrome SHA-256 or Chromium MD5)
Func get_latest_chrome_ver($Channel, $x86 = 0, $inifile = "MyChrome.ini", $Proxy = "", $target = "")
	AdlibRegister("ResetTimer", 1000)
	Local $arch = ChromeTargetArch($x86), $digest = ""
	Local $endpoints[2] = ["https://update.googleapis.com/service/update2", "https://tools.google.com/service/update2"]
	Local $data = "", $appId, $version, $urls, $status, $result
	If $Channel = "Chromium" Then
		$endpoints[0] = ChromiumSnapshotBase($arch) & "LAST_CHANGE"
		$endpoints[1] = ChromiumSnapshotBase($arch, True) & "LAST_CHANGE"
	Else
		$data = ChromeUpdateRequest($Channel, $arch, $appId, $target)
		If $data = "" Then
			WorkerSend("||1||1|" & lang("Update", "InvalidRequest", "请检查浏览器分支和 Windows 版本"))
			Return
		EndIf
	EndIf

	Local $session
	If StringLeft($Proxy, 5) = "HTTP:" Then
		$session = _WinHttpOpen($UserAgent, $WINHTTP_ACCESS_TYPE_NAMED_PROXY, StringTrimLeft($Proxy, 5), "localhost")
	Else
		$session = _WinHttpOpen($UserAgent)
	EndIf
	Local $noResponse = lang("Update", "NoServerResp", "服务器无响应")
	If Not $session Then
		WorkerSend("||1||1|" & $noResponse)
		Return
	EndIf
	_WinHttpSetTimeouts($session, 5000, 5000, 10000, 10000)
	Local $getting = lang("Update", "GetChromeChances", "从服务器获取 %s 更新信息... 第 %d 次尝试")
	Local $error
	For $i = 0 To UBound($endpoints) - 1
		WorkerSend("|||||" & StringFormat($getting, $Channel, $i + 1))
		Local $url = HttpParseUrl($endpoints[$i])
		Local $body = ReadChromeUpdate($session, $url[0], $url[1], $data, $status)
		If $status <> 200 Then
			$error = $noResponse
			If $status Then $error = "HTTP " & $status
			ContinueLoop
		EndIf
		If $Channel = "Chromium" Then
			$result = ParseChromiumSnapshot($body, $arch, $i = 1, $version, $urls)
			If $result = "ok" Then
				$digest = ReadChromiumDigest($session, StringLeft($urls, StringInStr($urls, " ") - 1))
				If $digest = "" Then $result = "nohash"
			EndIf
		Else
			$result = ParseChromeUpdate($body, $appId, $version, $urls, $digest, $target)
		EndIf
		If $result = "ok" Then ExitLoop
		If $result = "nohash" Then
			$error = lang("Update", "MissingDigest", "无法获取官方安装包校验值，已停止下载。")
			ContinueLoop
		EndIf
		If $result = "noupdate" Then
			If $target <> "" Then
				$error = StringFormat(lang("Update", "TargetUnavailable", "Google 暂未提供 %s 安装包，请更换分支或版本。"), $Channel & " " & $target)
			Else
				$error = StringFormat(lang("Update", "NoPackage", "当前系统暂无可用的 %s 安装包"), $Channel)
			EndIf
			ExitLoop
		EndIf
		$error = lang("Update", "ParseInfoFailed", "服务器返回的更新信息无法解析")
	Next
	_WinHttpCloseHandle($session)
	If $result = "ok" Then
		WorkerSend($version & "|" & $urls & "|1|1||" & StringFormat(lang("Update", "UpdateGot", "已成功获取 %s 更新信息"), $Channel) & "|" & $digest)
	Else
		WorkerSend("||1||1|" & $error)
	EndIf
EndFunc   ;==>get_latest_chrome_ver
Func ResetTimer()
	ConsoleWrite(@LF)
EndFunc
#EndRegion

#Region DownloadChrome
; Each row contains the next byte to write, the exclusive end, and a request.
; Only publish positions after flushing their bytes. Never infer progress from
; file length: a later range can extend the file past missing earlier ranges.
Func SaveDownloadOffsets($path, $file, $identity, $total, ByRef $parts)
	If Not FileFlush($file) Then Return False
	Local $record = $identity & "|" & $total
	For $i = 0 To UBound($parts) - 1
		$record &= "|" & $parts[$i][0]
	Next
	Local $tmp = $path & ".tmp", $out = FileOpen($tmp, $FO_OVERWRITE)
	If $out = -1 Then Return False
	Local $ok = FileWrite($out, $record)
	FileClose($out)
	Return $ok And _WinAPI_MoveFileEx($tmp, $path, $MOVE_FILE_REPLACE_EXISTING)
EndFunc

Func LoadDownloadOffsets($path, $identity, $total, ByRef $parts)
	Local $length = FileGetSize($path)
	If @error Or $length > $total Then Return False
	Local $fields = StringSplit(FileRead($path & ".resume", 1024), "|", 2)
	Local $count = UBound($fields) - 2
	If $count < 1 Or $count > 10 Or $count > $total Or $fields[0] <> $identity Or $fields[1] <> String($total) Then Return False
	Local $saved[$count][3]
	For $i = 0 To $count - 1
		Local $start = Int($total * $i / $count), $end = Int($total * ($i + 1) / $count)
		If Not StringRegExp($fields[$i + 2], "^\d{1,15}$") Then Return False
		Local $pos = Number($fields[$i + 2])
		If $pos < $start Or $pos > $end Or ($pos > $start And $pos > $length) Then Return False
		$saved[$i][0] = $pos
		$saved[$i][1] = $end
	Next
	$parts = $saved
	Return True
EndFunc

; A synchronous WinHTTP receive may block indefinitely. Tell the parent when
; this is intentional so its watchdog still catches stalls outside a receive.
Func OpenDownloadRange($connection, $page, $flags, $range, ByRef $error)
	Local $request = _WinHttpOpenRequest($connection, "GET", $page, Default, Default, Default, $flags)
	If Not $request Then
		$error = "WinHttpOpenRequest " & _WinAPI_GetLastError()
		Return 0
	EndIf
	If Not _WinHttpAddRequestHeaders($request, "Range: bytes=" & $range) Or Not _WinHttpSendRequest($request) Then
		$error = "WinHttpSendRequest " & _WinAPI_GetLastError()
	Else
		ConsoleWrite("+" & @LF)
		Local $ok = _WinHttpReceiveResponse($request), $code = _WinAPI_GetLastError()
		ConsoleWrite("-" & @LF)
		If $ok Then
			Local $status = _WinHttpQueryHeaders($request, $WINHTTP_QUERY_STATUS_CODE)
			If $status = 200 Or $status = 206 Then Return SetExtended(Number($status), $request)
			$error = "HTTP " & $status
		Else
			$error = "WinHttpReceiveResponse " & $code
		EndIf
	EndIf
	_WinHttpCloseHandle($request)
	Return 0
EndFunc

Func DownloadRangeTotal($request, $range)
	Local $header = _WinHttpQueryHeaders($request)
	Local $match = StringRegExp($header, '(?im)^Content-Range:\s*bytes\s+(\d+-\d+)/(\d{1,15})\s*$', 1)
	If @error Or $match[0] <> $range Then Return 0
	Return Number($match[1])
EndFunc

Func download_chrome($urls, $path, $threads, $identity, $proxy)
	Local $session
	If StringLeft($proxy, 5) = "HTTP:" Then
		$session = _WinHttpOpen($UserAgent, $WINHTTP_ACCESS_TYPE_NAMED_PROXY, StringTrimLeft($proxy, 5), "localhost")
	Else
		$session = _WinHttpOpen($UserAgent)
	EndIf
	; No receive deadline, including response headers. Connect/send are bounded.
	If Not $session Or Not _WinHttpSetTimeouts($session, 15000, 15000, 15000, 0) Then
		WorkerSend("||1||1|WinHttpSetTimeouts " & _WinAPI_GetLastError())
		Return
	EndIf
	_WinHttpSetOption($session, $WINHTTP_OPTION_RECEIVE_RESPONSE_TIMEOUT, 0)
	_WinHttpSetOption($session, $WINHTTP_OPTION_MAX_CONNS_PER_SERVER, 10)
	Local $list = StringSplit(StringStripWS($urls, 7), " ", 2)
	Local $connection = 0, $probe = 0, $status, $url, $flags, $error = "", $total = 0
	For $address In $list
		If Not WinExists($workerParent) Then Exit
		$url = _WinHttpCrackUrl($address, 0)
		If @error Then ContinueLoop
		$flags = $WINHTTP_FLAG_ESCAPE_DISABLE
		If $url[0] = "https" Then $flags = BitOR($flags, $WINHTTP_FLAG_SECURE)
		WorkerSend("|||||" & lang("Update", "Connecting", "尝试连接") & " " & $url[2])
		$connection = _WinHttpConnect($session, $url[2], $url[3])
		If Not $connection Then
			$error = "WinHttpConnect " & _WinAPI_GetLastError()
			ContinueLoop
		EndIf
		$probe = OpenDownloadRange($connection, $url[6] & $url[7], $flags, "0-0", $error)
		$status = @extended
		If $probe Then
			If $status = 206 Then
				$total = DownloadRangeTotal($probe, "0-0")
			Else
				$total = Number(_WinHttpQueryHeaders($probe, $WINHTTP_QUERY_CONTENT_LENGTH))
			EndIf
			If $total > 0 Then ExitLoop
			$error = "HTTP " & $status & " (Content-Range / Content-Length)"
			_WinHttpCloseHandle($probe)
		EndIf
		_WinHttpCloseHandle($connection)
	Next
	If Not $total Then
		WorkerSend("||1||10|" & lang("Update", "ConnectServerFailed", "连接更新服务器失败") & " " & $error)
		_WinHttpCloseHandle($session)
		Return
	EndIf

	Local $ranged = ($status = 206)
	If $ranged Then _WinHttpCloseHandle($probe)
	Local $count = Int($threads)
	If $count < 1 Or $count > 10 Or $count > $total Or Not $ranged Then $count = 1
	Local $parts[$count][3], $resume = $ranged And LoadDownloadOffsets($path, $identity, $total, $parts)
	Local $state = $path & ".resume"
	If Not $resume Then
		If FileExists($state) And Not FileDelete($state) Then
			WorkerSend("||1||2|" & lang("Update", "SaveFileFailed", "保存已下载的文件出错"))
			Return
		EndIf
		For $i = 0 To $count - 1
			$parts[$i][0] = Int($total * $i / $count)
			$parts[$i][1] = Int($total * ($i + 1) / $count)
		Next
	EndIf
	If Not $ranged Then $parts[0][2] = $probe ; HTTP 200: one fresh stream, never append it to a range
	Local $file = FileOpen($path, BitOR($FO_BINARY, ($resume ? $FO_APPEND : $FO_OVERWRITE)))
	Local $result = 2, $size = 0
	If $file <> -1 Then
		$result = ReceiveChromeParts($connection, $url[6] & $url[7], $flags, $parts, $state, $file, $identity, $total, $ranged, $size, $error)
		If $ranged And $result = 10 And Not SaveDownloadOffsets($state, $file, $identity, $total, $parts) Then $result = 2
		FileClose($file)
	EndIf
	For $i = 0 To UBound($parts) - 1
		If $parts[$i][2] Then _WinHttpCloseHandle($parts[$i][2])
	Next
	_WinHttpCloseHandle($connection)
	_WinHttpCloseHandle($session)
	Local $prefix = $size & "|" & $total & "|1|"
	Switch $result
		Case 0
			If FileGetSize($path) <> $total Then
				WorkerSend($prefix & "|3|" & lang("Update", "InstallerSizeError", "已下载的 Chrome 安装包大小不正确"))
				Return
			EndIf
			WorkerSend($prefix & "1||" & lang("Update", "ChromeDownloadFinished", "Google Chrome 下载完成"))
		Case 2
			WorkerSend($prefix & "|2|" & lang("Update", "SaveFileFailed", "保存已下载的文件出错"))
		Case Else
			WorkerSend($prefix & "|10|" & lang("Update", "TransferInterrupted", "下载连接中断") & " " & $error)
	EndSwitch
EndFunc

Func ReceiveChromeParts($connection, $page, $flags, ByRef $parts, $state, $file, $identity, $total, $ranged, ByRef $size, ByRef $error)
	$size = $total
	For $i = 0 To UBound($parts) - 1
		$size -= $parts[$i][1] - $parts[$i][0]
	Next
	Local $label = lang("Update", "DownloadingChrome", "下载 Chrome")
	If $size Then WorkerSend($size & "|" & $total & "||||" & lang("Update", "RestoringDownload", "尝试恢复下载") & StringFormat(" %.1f%%", $size * 100 / $total))
	For $i = 0 To UBound($parts) - 1
		If Not $ranged Or $parts[$i][0] = $parts[$i][1] Then ContinueLoop
		Local $range = $parts[$i][0] & "-" & ($parts[$i][1] - 1)
		$parts[$i][2] = OpenDownloadRange($connection, $page, $flags, $range, $error)
		Local $status = @extended
		If Not $parts[$i][2] Then Return 10
		If $status <> 206 Or DownloadRangeTotal($parts[$i][2], $range) <> $total Then
			$error = "HTTP " & $status & " (Content-Range " & $range & ")"
			Return 10
		EndIf
	Next

	Local $start = TimerInit(), $last = $start, $saved = $start, $base = $size, $flushed = $size
	While $size < $total
		For $i = 0 To UBound($parts) - 1
			If Not WinExists($workerParent) Then Return 10
			Local $remaining = $parts[$i][1] - $parts[$i][0]
			If $remaining = 0 Then ContinueLoop
			ConsoleWrite("+" & @LF)
			Local $data = _WinHttpReadData($parts[$i][2], 2, ($remaining < 65536 ? $remaining : 65536))
			Local $failure = @error, $received = @extended, $code = _WinAPI_GetLastError()
			ConsoleWrite("-" & @LF)
			If $failure Or Not $received Then
				$error = ($failure = -1 ? "EOF" : "WinHttpReadData " & $code) & " @" & $parts[$i][0]
				Return 10
			EndIf
			If Not FileSetPos($file, $parts[$i][0], 0) Or Not FileWrite($file, $data) Then Return 2
			$parts[$i][0] += $received
			$size += $received
			If $ranged And (TimerDiff($saved) >= 1000 Or $size - $flushed >= 4194304 Or $received = $remaining) Then
				If Not SaveDownloadOffsets($state, $file, $identity, $total, $parts) Then Return 2
				$saved = TimerInit()
				$flushed = $size
			EndIf
			If TimerDiff($last) >= 250 Then
				Local $speed = ($size - $base) * 1000 / TimerDiff($start) / 1048576
				WorkerSend($size & "|" & $total & "||||" & $label & StringFormat(" %.1f%% - %.1fMB / %.1fMB - %.1fMB/s", _
						$size * 100 / $total, $size / 1048576, $total / 1048576, $speed))
				$last = TimerInit()
			EndIf
		Next
	WEnd
	Return 0
EndFunc
#EndRegion

Func HttpParseUrl($url)
	Local $host, $page, $Port, $aResults[3]
	Local $match = StringRegExp($url, '(?i)^https?://([^/]+)(/?.*)', 1)
	If @error Then Return SetError(1, 0, $aResults)
	$aResults[0] = $match[0] ; host
	$aResults[1] = $match[1] ; page
	If $aResults[1] = "" Then $aResults[1] = "/"
	If StringLeft($url, 5) = "https" Then
		$aResults[2] = 443
	Else
		$aResults[2] = 80
	EndIf
	Return SetError(0, 0, $aResults)
EndFunc   ;==>HttpParseUrl
