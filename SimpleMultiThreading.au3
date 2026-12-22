#include-once
#include <AutoItConstants.au3>
#include <WinAPIProc.au3>

; A private pair of pipes per worker. Only the worker writes progress and
; only the launcher sends requests. Encode UTF-8 so the console code page
; cannot alter URLs, localized text or Windows paths.
Global $iThreadPid = 0, $workerProcess = 0, $workerPending = "", $workerStatus = "|||||", $workerLast
Global $workerParent = 0, $workerReceiving = False

Func WorkerSend($message)
	ConsoleWrite(Hex(StringToBinary($message, 4)) & @LF)
EndFunc

Func WorkerRequest()
	Local $line = "", $start = TimerInit()
	While TimerDiff($start) < 10000 And WinExists($workerParent)
		$line &= ConsoleRead()
		If @error Then ExitLoop
		If StringRight($line, 1) = @LF Then
			Local $fields = StringSplit(BinaryToString(Binary("0x" & StringStripWS($line, 3)), 4), "|", 2)
			If UBound($fields) = 5 Then Return $fields
			ExitLoop
		EndIf
		Sleep(10)
	WEnd
	Return SetError(1, 0, 0)
EndFunc

Func WorkerStart($window, $task, $a, $b, $c, $d, $e = "")
	WorkerStop()
	Local $command = '"' & @AutoItExe & '"'
	If Not @Compiled Then $command &= ' "' & @ScriptFullPath & '"'
	$workerPending = ""
	$workerReceiving = False
	$workerStatus = "|||||"
	$workerLast = TimerInit()
	$iThreadPid = Run($command & " --mychrome-worker " & $window & " " & $task, @ScriptDir, @SW_HIDE, BitOR($STDIN_CHILD, $STDOUT_CHILD))
	If Not $iThreadPid Then Return False
	$workerProcess = _WinAPI_OpenProcess(BitOR(0x00100000, 0x0001), False, $iThreadPid) ; SYNCHRONIZE | PROCESS_TERMINATE
	Local $request = Hex(StringToBinary($a & "|" & $b & "|" & $c & "|" & $d & "|" & $e, 4)) & @LF
	If Not $workerProcess Or StdinWrite($iThreadPid, $request) <> StringLen($request) Then
		WorkerStop()
		Return False
	EndIf
	Return True
EndFunc

Func WorkerResume()
	$workerStatus = "|||||"
	$workerLast = TimerInit()
	Return StdinWrite($iThreadPid, "R") = 1
EndFunc

Func WorkerPoll($deadline = 30000)
	Local $running = $workerProcess And _WinAPI_WaitForSingleObject($workerProcess, 0) = 258
	If $iThreadPid Then
		$workerPending &= StdoutRead($iThreadPid)
		Local $end = StringInStr($workerPending, @LF)
		While $end
			Local $line = StringStripWS(StringLeft($workerPending, $end - 1), 3)
			$workerPending = StringTrimLeft($workerPending, $end)
			$workerLast = TimerInit()
			If $line = "+" Or $line = "-" Then
				$workerReceiving = ($line = "+")
			ElseIf $line <> "" Then
				Local $message = BinaryToString(Binary("0x" & $line), 4)
				If StringInStr($message, "|", 0, 5) Then $workerStatus = $message
			EndIf
			$end = StringInStr($workerPending, @LF)
		WEnd
	EndIf
	Local $alive = $running And ($workerReceiving Or TimerDiff($workerLast) <= $deadline)
	Return SetError(($running ? 0 : 1), $alive, StringSplit($workerStatus, "|", 2))
EndFunc

Func WorkerStop()
	If $workerProcess Then
		If _WinAPI_WaitForSingleObject($workerProcess, 0) = 258 Then
			_WinAPI_TerminateProcess($workerProcess)
			_WinAPI_WaitForSingleObject($workerProcess, 3000)
		EndIf
		_WinAPI_CloseHandle($workerProcess)
		$workerProcess = 0
	EndIf
	If $iThreadPid Then StdioClose($iThreadPid)
	$iThreadPid = 0
EndFunc
