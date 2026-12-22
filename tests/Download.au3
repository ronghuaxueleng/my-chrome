#NoTrayIcon
#include <File.au3>
#include <String.au3>
#include "..\SimpleMultiThreading.au3"
#include "..\UpdateFiles.au3"

If $CmdLine[0] < 1 Then Exit 1
Global $long = ($CmdLine[0] = 2 And $CmdLine[2] = "-long")
Global $temp = _TempFile(@TempDir, "MyChrome-transfer-")
Global $file = $temp & "\chrome_installer.exe", $exe = $temp & "\MyChrome.exe"
Global $parent = GUICreate("MyChrome download integration")
Global $bytes = _StringRepeat("A", 8192) & _StringRepeat("B", 8192) & _StringRepeat("C", 8192)
Global $port, $listener, $identity = "Stable-x64-101.0.0.1:" & Hex(_Crypt_HashData($bytes, $CALG_SHA_256))
CheckTransfer(FileCopy($CmdLine[1], $exe, 8), "copy launcher")
IniWrite($temp & "\MyChrome.ini", "Settings", "Language", "zh-CN")
TCPStartup()
Opt("TCPTimeout", 30)
For $i = 1 To 10
	$port = Random(35000, 59000, 1)
	$listener = TCPListen("127.0.0.1", $port)
	If $listener <> -1 Then ExitLoop
Next
CheckTransfer($listener <> -1, "start loopback server")
Local $reply = Transfer("interrupt")
CheckTransfer($reply[4] = 10 And $reply[0] = 16384 And FileExists($file & ".resume"), "save partial ranges " & $reply[5])
$reply = Transfer("resume")
CheckTransfer($reply[3] And FileRead($file) == $bytes, "resume in a new process " & $reply[5])
CheckTransfer(RememberChromeInstaller($temp, "Stable-x64-101.0.0.1", StringSplit($identity, ":", 2)[1]), "verify reconstructed installer")
$identity &= "b"
$reply = Transfer("wrong")
CheckTransfer($reply[4] = 10 And StringInStr($reply[5], "Content-Range"), "reject wrong range and ignore old identity")
$reply = Transfer("full")
CheckTransfer($reply[3] And FileRead($file) == $bytes And Not FileExists($file & ".resume"), "200 fallback replaces file")
Transfer("cancel")
TCPCloseSocket($listener)
TCPShutdown()
CheckTransfer(DirRemove($temp, 1), "remove transfer files")
ConsoleWrite("PASS: interrupted ranges, restart, identity, HTTP 200, delayed receive and cancellation" & @CRLF)

Func Transfer($mode)
	Local $url = "http://127.0.0.1:" & $port & "/download"
	$iThreadPid = Run('"' & $exe & '" --mychrome-worker ' & $parent & " download", $temp, @SW_HIDE, BitOR($STDIN_CHILD, $STDOUT_CHILD))
	$workerProcess = _WinAPI_OpenProcess(0x00100001, False, $iThreadPid)
	$workerPending = ""
	$workerStatus = "|||||"
	$workerReceiving = False
	$workerLast = TimerInit()
	Local $request = Hex(StringToBinary($url & "|" & $file & "|3|" & $identity & "|", 4)) & @LF
	CheckTransfer($workerProcess And StdinWrite($iThreadPid, $request) = StringLen($request), "start download")
	Local $timer = TimerInit(), $reply, $attempt = 0
	Do
		Local $socket = TCPAccept($listener)
		If $socket <> -1 Then
			Local $query = ""
			Do
				$query &= TCPRecv($socket, 4096)
			Until StringInStr($query, @CRLF & @CRLF) Or TimerDiff($timer) > 14000
			Local $range = StringRegExp($query, '(?i)Range: bytes=(\d+)-(\d+)', 1)
			CheckTransfer(IsArray($range), "range header " & $query)
			Local $start = Number($range[0]), $last = Number($range[1])
			$attempt += 1
			If $mode = "resume" And $attempt > 1 Then CheckTransfer($start = 16384 And $last = 24575, "only missing range " & $query)
			Local $header = "HTTP/1.1 206 Partial Content" & @CRLF & "Content-Range: bytes " & $start & "-" & $last & "/24576"
			If $mode = "full" Or $mode = "cancel" Then
				$header = "HTTP/1.1 200 OK"
				$start = 0
				$last = 24575
			ElseIf $mode = "wrong" And $attempt > 1 Then
				$header = StringReplace($header, "bytes 0-", "bytes 1-")
			EndIf
			Local $length = $last - $start + 1
			$header &= @CRLF & "Content-Length: " & $length & @CRLF & "Connection: close" & @CRLF & @CRLF
			TCPSend($socket, $header)
			If $mode = "cancel" Or $mode = "full" Then
				Sleep(350)
				$reply = WorkerPoll()
				Sleep(200)
				$reply = WorkerPoll(100)
				CheckTransfer(@extended And $workerReceiving, "receive exempt from watchdog")
				If $mode = "cancel" Then
					Local $pid = $iThreadPid
					WorkerStop()
					TCPCloseSocket($socket)
					CheckTransfer(Not ProcessExists($pid), "cancel waiting worker")
					Return
				EndIf
				Local $wait = TimerInit()
				Do
					Sleep(100)
					$reply = WorkerPoll(120000)
					CheckTransfer(@extended And Not $reply[2], "still waiting for data " & $reply[5])
				Until TimerDiff($wait) >= ($long ? 122000 : 5100)
			EndIf
			If $mode <> "interrupt" Or $start <> 16384 Then TCPSend($socket, StringMid($bytes, $start + 1, $length))
			TCPCloseSocket($socket)
		EndIf
		Sleep(10)
		$reply = WorkerPoll()
		If Not @extended And Not $reply[2] Then CheckTransfer(False, "worker stopped " & $mode & " " & $reply[5])
	Until $reply[2] Or TimerDiff($timer) > ($long ? 140000 : 15000)
	WorkerStop()
	CheckTransfer($reply[2], "timeout " & $mode & " " & $reply[5])
	Return $reply
EndFunc

Func CheckTransfer($ok, $label)
	If $ok Then Return
	WorkerStop()
	ConsoleWrite("FAIL: " & $label & " (" & $temp & ")" & @CRLF)
	Exit 1
EndFunc
