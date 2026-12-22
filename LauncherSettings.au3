#include-once
#include <File.au3>
#include <WinAPIFiles.au3>
; Mouse events
Const $AU3_LCLICK = 0x0400 + 0x1A02
Const $AU3_LDCLICK = 0x0400 + 0x1A04
Const $AU3_LDROP = 0x0400 + 0x1A06
Const $AU3_RCLICK = 0x0400 + 0x1B02
Const $AU3_RDCLICK = 0x0400 + 0x1B04
Const $AU3_RDROP = 0x0400 + 0x1B06
Const $AU3_MCLICK = 0x0400 + 0x1C02
Const $AU3_MDCLICK = 0x0400 + 0x1C04
Const $AU3_MDROP = 0x0400 + 0x1C06
Const $AU3_XCLICK = 0x0400 + 0x1D02
Const $AU3_XDCLICK = 0x0400 + 0x1D04
Const $AU3_XDROP = 0x0400 + 0x1D06
Const $AU3_WHEELUP = 0x0400 + 0x1F02
Const $AU3_WHEELDOWN = 0x0400 + 0x1F04


Global $CheckDefaultBrowser
Global $ChromePath, $UserDataDir, $Params
Global $CacheDir, $CacheSize
Global Const $ChromeSource = "Google"
Global $LastCheckUpdate, $UpdateInterval, $Channel, $TargetVersion, $x86 = 0
Global $AppUpdate, $AppUpdateLastCheck
Global $RunInBackground, $ExApp, $ExAppAutoExit, $ExApp2
Global $Bosskey, $BosskeyM, $Hide2Tray
Global $KeepLastTab
Global $MouseClick2CloseTab ; LDClick|RClick + MClick
Global $Mouse2SwitchTab
Global $DownloadThreads

Func LoadLauncherSettings($inifile)
	$ChromePath = IniRead($inifile, "Settings", "ChromePath", ".\Chrome\chrome.exe")
	$UserDataDir = IniRead($inifile, "Settings", "UserDataDir", ".\User Data")
	$CacheDir = IniRead($inifile, "Settings", "CacheDir", "")
	$CacheSize = IniRead($inifile, "Settings", "CacheSize", 0) * 1
	$Channel = IniRead($inifile, "Settings", "Channel", "Stable")
	$TargetVersion = StringStripWS(IniRead($inifile, "Settings", "TargetVersion", ""), 3)
	$x86 = IniRead($inifile, "Settings", "x86", 0) * 1
	$LastCheckUpdate = IniRead($inifile, "Settings", "LastCheckUpdate", "2016/05/01 00:00:00")
	$UpdateInterval = IniRead($inifile, "Settings", "UpdateInterval", 24) * 1
	$ProxyType = IniRead($inifile, "Settings", "ProxyType", "SYSTEM")
	$ProxySever = IniRead($inifile, "Settings", "UpdateProxy", "")
	$ProxyPort = IniRead($inifile, "Settings", "UpdatePort", "")
	$DownloadThreads = IniRead($inifile, "Settings", "DownloadThreads", 3) * 1
	$Params = IniRead($inifile, "Settings", "Params", "")
	$RunInBackground = IniRead($inifile, "Settings", "RunInBackground", 1) * 1
	$AppUpdate = IniRead($inifile, "Settings", "AppUpdate", 1) * 1
	$AppUpdateLastCheck = IniRead($inifile, "Settings", "AppUpdateLastCheck", "2016/05/01 00:00:00")
	$CheckDefaultBrowser = IniRead($inifile, "Settings", "CheckDefaultBrowser", 1) * 1
	$ExApp = IniRead($inifile, "Settings", "ExApp", "")
	$ExAppAutoExit = IniRead($inifile, "Settings", "ExAppAutoExit", 1) * 1
	$ExApp2 = IniRead($inifile, "Settings", "ExApp2", "")
	$Bosskey = IniRead($inifile, "Settings", "Bosskey", "!x")
	$BosskeyM = IniRead($inifile, "Settings", "BosskeyM", $AU3_RDCLICK)
	$Hide2Tray = IniRead($inifile, "Settings", "Hide2Tray", 1) * 1
	$MouseClick2CloseTab = IniRead($inifile, "Settings", "MouseClick2CloseTab", $AU3_LDCLICK)
	$Mouse2SwitchTab = IniRead($inifile, "Settings", "Mouse2SwitchTab", $AU3_WHEELDOWN & "|" & $AU3_WHEELUP)
	$KeepLastTab = IniRead($inifile, "Settings", "KeepLastTab", 0) * 1
	If $DownloadThreads < 1 Or $DownloadThreads > 10 Then $DownloadThreads = 3
	If Not FileExists($inifile) Then Return SaveLauncherSettings($inifile, True)
	If $AppVersion <> IniRead($inifile, "Settings", "AppVersion", "") Then Return IniWrite($inifile, "Settings", "AppVersion", $AppVersion)
	Return True
EndFunc

Func QuotedAppSetting($commands)
	If StringRegExp($commands, '^".*"$') Then Return '"' & $commands & '"'
	Return $commands
EndFunc

; Preserve unrecognized settings, update timestamps and other sections. Publish
; the entire edit only after all writes succeeded in the same directory.
Func SaveLauncherSettings($file, $initial = False)
	Local $tmp = _TempFile(StringLeft($file, StringInStr($file, "\", 0, -1)), "~settings-")
	Local $ok
	If $initial Then
		Local $handle = FileOpen($tmp, $FO_OVERWRITE + $FO_UTF16_LE)
		If $handle = -1 Then Return False
		FileWrite($handle, "[Settings]" & @CRLF)
		$ok = FileClose($handle)
	Else
		$ok = FileCopy($file, $tmp)
	EndIf
	If $ok Then $ok = WriteLauncherSettings($tmp, $initial)
	If $ok Then $ok = _WinAPI_MoveFileEx($tmp, $file, $initial ? 0 : $MOVE_FILE_REPLACE_EXISTING)
	If Not $ok Then FileDelete($tmp)
	Return $ok
EndFunc

Func WriteLauncherSettings($file, $initial)
	If Not IniWrite($file, "Settings", "AppVersion", $AppVersion) Then Return False
	If Not IniWrite($file, "Settings", "Language", $Language) Then Return False
	If Not IniWrite($file, "Settings", "ChromePath", $ChromePath) Then Return False
	If Not IniWrite($file, "Settings", "UserDataDir", $UserDataDir) Then Return False
	If Not IniWrite($file, "Settings", "CacheDir", $CacheDir) Then Return False
	If Not IniWrite($file, "Settings", "CacheSize", $CacheSize) Then Return False
	If Not IniWrite($file, "Settings", "Channel", $Channel) Then Return False
	If Not IniWrite($file, "Settings", "x86", $x86) Then Return False
	If Not IniWrite($file, "Settings", "ChromeSource", $ChromeSource) Then Return False
	If $initial And Not IniWrite($file, "Settings", "LastCheckUpdate", $LastCheckUpdate) Then Return False
	If Not IniWrite($file, "Settings", "UpdateInterval", $UpdateInterval) Then Return False
	If Not IniWrite($file, "Settings", "ProxyType", $ProxyType) Then Return False
	If Not IniWrite($file, "Settings", "UpdateProxy", $ProxySever) Then Return False
	If Not IniWrite($file, "Settings", "UpdatePort", $ProxyPort) Then Return False
	If Not IniWrite($file, "Settings", "DownloadThreads", $DownloadThreads) Then Return False
	If Not IniWrite($file, "Settings", "Params", $Params) Then Return False
	If Not IniWrite($file, "Settings", "RunInBackground", $RunInBackground) Then Return False
	If Not IniWrite($file, "Settings", "AppUpdate", $AppUpdate) Then Return False
	If $initial And Not IniWrite($file, "Settings", "AppUpdateLastCheck", $AppUpdateLastCheck) Then Return False
	If $initial And Not IniWrite($file, "Settings", "CheckDefaultBrowser", $CheckDefaultBrowser) Then Return False
	If Not IniWrite($file, "Settings", "ExApp", QuotedAppSetting($ExApp)) Then Return False
	If Not IniWrite($file, "Settings", "ExAppAutoExit", $ExAppAutoExit) Then Return False
	If Not IniWrite($file, "Settings", "ExApp2", QuotedAppSetting($ExApp2)) Then Return False
	If Not IniWrite($file, "Settings", "Bosskey", $Bosskey) Then Return False
	If Not IniWrite($file, "Settings", "BosskeyM", $BosskeyM) Then Return False
	If Not IniWrite($file, "Settings", "Hide2Tray", $Hide2Tray) Then Return False
	If Not IniWrite($file, "Settings", "MouseClick2CloseTab", $MouseClick2CloseTab) Then Return False
	If Not IniWrite($file, "Settings", "Mouse2SwitchTab", $Mouse2SwitchTab) Then Return False
	If Not IniWrite($file, "Settings", "KeepLastTab", $KeepLastTab) Then Return False
	If Not IniWrite($file, "Settings", "TargetVersion", $TargetVersion) Then Return False
	Return True
EndFunc
