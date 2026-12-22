#include "LauncherUpdate.au3"
#include "PortableProfile.au3"
#include "Nutstore.au3"
#include "ChromeChannels.au3"
#include "BrowserProcesses.au3"
#include "LauncherProfiles.au3"
#include "Downgrade.au3"
#include "SimpleMultiThreading.au3"
Global $AppVersion = "1.0", $Language = "Auto", $ProxyType, $ProxySever, $ProxyPort
#include "LauncherSettings.au3"

If $CmdLine[0] = 3 And $CmdLine[1] = "--mychrome-worker" Then
	$workerParent = HWnd($CmdLine[2])
	Local $request = WorkerRequest()
	If @error Or $CmdLine[3] <> "test" Then Exit 1
	WorkerSend($request[0] & "|" & $request[1] & "|1||10|" & $request[3] & "|" & $request[4])
	Local $timer = TimerInit()
	While TimerDiff($timer) < 5000
		If ConsoleRead() = "R" Then
			WorkerSend("1|1|1|1||done")
			Exit
		EndIf
		Sleep(10)
	WEnd
	Exit 1
EndIf

Global $root = ""
If $CmdLine[0] = 1 And $CmdLine[1] = "-online" Then
	TestOfficialDigests()
	Exit
EndIf
$root = _TempFile(@TempDir, "MyChrome-test-")
Assert(DirCreate($root), "create temporary directory")
TestBrowserProcesses()
TestWorker()
TestManagement()
TestDowngrade()
TestRelease()
TestChromeInstaller()
TestBrowser()
TestChromeChannels()
TestProfile()
TestNutstore()
Assert(DirRemove($root, 1), "clean temporary directory")
ConsoleWrite("PASS: launcher integrity, browser rollback/retry, Chrome channels, profile isolation, Nutstore configuration backup, external apps, mouse compatibility, worker pipes, management and downgrade protection" & @CRLF)

Func Assert($ok, $label)
	If $ok Then Return
	ConsoleWrite("FAIL: " & $label & " (" & $root & ")" & @CRLF)
	Exit 1
EndFunc

; Optional live check. Fetch only metadata, without downloading either installer.
Func TestOfficialDigests()
	Local $session = _WinHttpOpen("MyChrome")
	Assert($session, "open WinHTTP session")
	_WinHttpSetTimeouts($session, 5000, 5000, 10000, 10000)
	Local $arch = @AutoItX64 ? "x64" : "x86"
	Local $id, $status, $version, $urls, $digest
	Local $body
	For $i = 0 To 1
		Local $base = ChromiumSnapshotBase($arch, $i = 1)
		Local $parts = StringRegExp($base, '^https://([^/]+)(/.*)$', 1)
		$body = ReadChromeUpdate($session, $parts[0], $parts[1] & "LAST_CHANGE", "", $status)
		If ParseChromiumSnapshot($body, $arch, $i = 1, $version, $urls) <> "ok" Then ContinueLoop
		$digest = ReadChromiumDigest($session, $base & $version & "/mini_installer.exe")
		If StringLen($digest) = 32 Then ExitLoop
	Next
	Assert(StringLen($digest) = 32, "official snapshot MD5, revision HTTP " & $status)
	ConsoleWrite("PASS: Chromium " & $arch & " " & $version & " MD5" & @CRLF)
	Local $request = ChromeUpdateRequest("Stable", $arch, $id)
	$body = ReadChromeUpdate($session, "update.googleapis.com", "/service/update2", $request, $status)
	Local $result = ParseChromeUpdate($body, $id, $version, $urls, $digest)
	If $result <> "ok" Then
		$body = ReadChromeUpdate($session, "tools.google.com", "/service/update2", $request, $status)
		$result = ParseChromeUpdate($body, $id, $version, $urls, $digest)
	EndIf
	_WinHttpCloseHandle($session)
	Assert($result = "ok" And StringLen($digest) = 64, "Stable SHA-256 HTTP " & $status & " " & $result)
	ConsoleWrite("PASS: Stable " & $arch & " " & $version & " SHA-256" & @CRLF)
EndFunc

Func TestWorker()
	Local $parent = GUICreate("Worker test"), $text = ChrW(0x4E91) & ' C:\folder $1 "%"'
	Assert(WorkerStart($parent, "test", "158", "a b", "", $text, ""), "start worker")
	Local $timer = TimerInit(), $info
	Do
		Sleep(25)
		$info = WorkerPoll()
	Until $info[2] Or TimerDiff($timer) > 6000
	Assert(UBound($info) = 7 And $info[4] = "10" And $info[5] == $text And $info[6] = "", "Unicode IPC and empty arguments")
	$info = WorkerPoll()
	Assert(@extended, "active worker is responsive")
	Assert(WorkerResume(), "resume worker")
	Do
		Sleep(25)
		$info = WorkerPoll()
	Until $info[2] Or TimerDiff($timer) > 6000
	Assert($info[3] And $info[5] = "done", "read final worker status")
	WorkerStop()
	Assert(WorkerStart($parent, "test", "next", "", "", "", ""), "start next worker")
	Local $pid = $iThreadPid
	WorkerStop()
	Assert(Not ProcessExists($pid) And Not $iThreadPid And Not $workerProcess, "cancel only current worker")
	GUIDelete($parent)
EndFunc

Func TestDowngrade()
	Assert(OverridesProfileDirectory('--other "--user-data-dir=C:\Other User"') And OverridesProfileDirectory('/USER-DATA-DIR=test'), "reject conflicting profile arguments")
	Assert(Not OverridesProfileDirectory('--new-window https://example.com/--user-data-dir=one') And Not OverridesProfileDirectory('-- --user-data-dir=test'), "allow normal arguments and literal values")
	Local $base = $root & "\Portable", $ini = $base & ".ini", $source = $root & "\Original"
	Local $history = AutomaticBackupRoot($base, ""), $version = "159.0.5.1"
	Assert(Not IsMajorDowngrade("", $version) And Not IsMajorDowngrade("invalid", $version), "no previous launch")
	Assert(Not IsMajorDowngrade($version, "160.0.1.1") And Not IsMajorDowngrade($version, "159.0.1.0"), "upgrade and patch rollback")
	Assert(IsMajorDowngrade($version, "99.0.1.2"), "numeric major rollback")
	Assert(DowngradeMode($ini) = $DowngradeAsk And SetDowngradeMode($ini, $DowngradeBackup), "default prompt")
	Assert(DowngradeMode($ini) = $DowngradeBackup And DowngradeMode(ProfileConfig($base, "Work")) = $DowngradeAsk, "per-config choice")
	Assert(AutomaticBackupRoot($base, "Work") <> $history, "separate backup histories")
	DirCreate($source & "\Default\Extensions\sample")
	DirCreate($source & "\Default\Local Extension Settings\sample")
	FileWrite($source & "\Local State", "{}")
	FileWrite($source & "\EnvId", "test-user")
	FileWrite($source & "\Last Version", $version)
	FileWrite($source & "\Default\Bookmarks", "bookmark")
	FileWrite($source & "\Default\Extensions\sample\manifest.json", "{}")
	FileWrite($source & "\Default\Local Extension Settings\sample\settings", "option")
	Assert(LastProfileVersion($source) = $version, "read existing Chrome Last Version")
	Assert(RecordProfileVersion($source, "158.0.1.0", $version, FileGetTime($source & "\Last Version", 0, 1)), "save launched version")
	Assert(LastProfileVersion($source) = "158.0.1.0", "no second downgrade when native record stays unchanged")
	FileDelete($source & "\Last Version")
	FileWrite($source & "\Last Version", "160.0.1.1")
	Assert(LastProfileVersion($source) = "160.0.1.1", "external browser launch overrides record")
	Local $copy = PrepareIndependentProfile($source, 158)
	Assert($copy <> "" And $copy <> $source And FileRead($copy & "\Default\Bookmarks") = "bookmark", "copy bookmarks")
	Assert(FileExists($copy & "\Default\Extensions\sample\manifest.json") And FileRead($copy & "\Default\Local Extension Settings\sample\settings") = "option", "copy extension files and configuration")
	FileWrite($copy & "\Default\Bookmarks", "+local")
	Assert(PrepareIndependentProfile($source, 158) = $copy And FileRead($copy & "\Default\Bookmarks") = "bookmark+local" And FileRead($source & "\Default\Bookmarks") = "bookmark", "reuse isolated copy")
	DirCreate(IndependentProfilePath($source, 157))
	Assert(PrepareIndependentProfile($source, 157) = "", "unrelated existing folder remains untouched")
	Assert(SaveAutomaticBackup($base, $source & "\Backups", $source, $version) = "", "reject nested backup")
	Local $manual = CopyUserSnapshot($source, $root, "MyChrome-Backup"), $first, $saved
	DirCreate($history & "\Chrome-20000101-000000-000-100.0.0.0\User Data")
	FileWrite($history & "\Chrome-20000101-000000-000-100.0.0.0\User Data\Local State", "{}")
	For $i = 1 To 4
		$saved = SaveAutomaticBackup($base, $history, $source, $version)
		Assert($saved <> "" And FileRead($saved & "\User Data\Default\Bookmarks") = "bookmark", "publish automatic backup " & $i)
		If $i = 1 Then $first = $saved
		Sleep(30)
	Next
	Local $backups = AutomaticBackups($history)
	Assert($backups[0] = 3 And $history & "\" & $backups[1] = $saved And Not FileExists($first), "only newest three automatic backups")
	Assert(FileExists($manual & "\Local State") And FileExists($history & "\Chrome-20000101-000000-000-100.0.0.0\User Data\Local State"), "preserve manual and unmarked copies")
	Assert(Not RemoveAutomaticBackup($base, $history, "..", False), "invalid backup name")
	IniWrite($ini, "Settings", "UserDataDir", $saved & "\User Data")
	Assert(Not RemoveAutomaticBackup($base, $history, $backups[1], False), "never prune referenced data")
	Local $restored = CopyUserSnapshot($saved & "\User Data", $root, "MyChrome-Restore")
	Assert($restored <> "" And FileRead($restored & "\Default\Bookmarks") = "bookmark" And FileExists($restored & "\Default\Extensions\sample\manifest.json"), "restore to new directory")
EndFunc

Func TestManagement()
	Local $base = $root & "\Launcher", $ini = $base & ".ini"
	Assert(LoadLauncherSettings($ini) And ValidCloudConfig($ini), "create default settings")
	$ExApp = '"C:\Apps with spaces\test.exe"'
	IniWrite($ini, "Custom", "Key", "keep")
	Assert(SaveLauncherSettings($ini) And LoadLauncherSettings($ini), "save and reload settings")
	Assert(IniRead($ini, "Custom", "Key", "") = "keep" And $ExApp = '"C:\Apps with spaces\test.exe"', "preserve extensions and quoted commands")
	Local $name = ChrW(0x4E91) & " Test", $config = ProfileConfig($base, $name)
	Assert(Not CreateLauncherProfile($base, $ini, "..\escape") And Not ValidProfileName("CON"), "reject unsafe names")
	Assert(CreateLauncherProfile($base, $ini, $name) And Not CreateLauncherProfile($base, $ini, $name), "create once")
	Assert(ActivateProfile($base, $name) And ActiveProfile($base) = $name And ProfileNames($base) = "|" & $name, "select named profile")
	Assert(IniRead($config, "Settings", "UserDataDir", "") <> IniRead($ini, "Settings", "UserDataDir", ""), "isolated data")
	Assert(Not ActivateProfile($base, "missing") And ActivateProfile($base, "") And ActiveProfile($base) = "", "return to default")
	Local $dir = $root & "\app", $version = FileGetVersion(@AutoItExe), $slot = "Stable-x86-" & $version
	Local $path = $dir & "\Versions\" & $slot
	DirCreate($path)
	FileCopy(@AutoItExe, $path & "\chrome.exe")
	FileCopy(@AutoItExe, $path & "\chrome.dll")
	Assert(InstalledVersion($dir, "chrome.exe", $slot) = $version And Not InstalledVersion($dir, "chrome.exe", ".."), "list only version folders")
	IniWrite($config, "Settings", "ChromePath", $dir & "\chrome.exe")
	IniWrite($config, "Settings", "TargetVersion", $version)
	IniWrite($config, "Settings", "x86", 1)
	Assert(VersionReferenced($base, $path) And Not RecycleVersion($base, $dir, "chrome.exe", $slot, ""), "protect inactive profile version")
	IniWrite($config, "Settings", "TargetVersion", "")
	Assert(Not VersionReferenced($base, $path) And Not RecycleVersion($base, $dir, "chrome.exe", $slot, $path & "\chrome.exe"), "protect pending selection")
	Assert(CanRemoveVersion($base, $path, "chrome.exe", ""), "unused version can be removed")
	DirCreate($path & "\archived")
	FileWrite($path & "\archived\Local State", "{}")
	Assert(Not CanRemoveVersion($base, $path, "chrome.exe", ""), "protect nested user data")
	Local $source = $root & "\fixture"
	DirCreate($source)
	FileWrite($source & "\Local State", "{}")
	FileWrite($source & "\Bookmarks", "before")
	Assert(CopyUserSnapshot($source, $source, "backup") = "", "no nested backup")
	Local $copy = CopyUserSnapshot($source, $root, "backup")
	FileWrite($source & "\Bookmarks", "+after")
	Local $restored = CopyUserSnapshot($copy, $root, "restored")
	Assert($copy <> "" And $restored <> "" And FileRead($restored & "\Bookmarks") = "before" And FileRead($source & "\Bookmarks") = "before+after", "non-destructive data restore")
	Local $invalid = $root & "\bad.ini", $candidate = $root & "\remote.ini"
	FileWrite($invalid, "<html>error</html>")
	Assert(RestoreCloudConfig($ini, $invalid) = "" And ValidCloudConfig($ini), "reject invalid cloud response")
	FileCopy($config, $candidate)
	Local $backup = RestoreCloudConfig($ini, $candidate)
	Assert($backup <> "" And FileExists($backup) And Not FileExists($candidate), "publish restored settings and preserve original")
	Assert(IniRead($backup, "Settings", "ChromePath", "") <> IniRead($ini, "Settings", "ChromePath", ""), "previous settings recoverable")
EndFunc

Func TestBrowserProcesses()
	Local $window = GUICreate("MyChrome mouse test")
	Assert(BrowserMouseThread($window, @AutoItPID) <> 0, "matching window and launcher architecture")
	Assert(Not BrowserMouseThread($window, @AutoItPID + 1), "different browser PID rejected")
	Assert(Not BrowserMouseThread(0, @AutoItPID), "no desktop-wide mouse hook")
	Local $hook = @ScriptDir & (@AutoItX64 ? "\hook64.dll" : "\hook.dll")
	Local $library = _WinAPI_LoadLibrary($hook)
	Assert($library, "load matching hook DLL")
	Local $proc = _WinAPI_GetProcAddress($library, "MouseProc")
	Assert($proc, "find mouse callback")
	Local $thread = BrowserMouseThread($window, @AutoItPID)
	Assert($thread <> 0, "private test thread")
	Local $handle = _WinAPI_SetWindowsHookEx($WH_MOUSE, $proc, $library, $thread)
	Assert($handle And _WinAPI_UnhookWindowsHookEx($handle), "install and remove hook on test thread")
	_WinAPI_FreeLibrary($library)
	GUIDelete($window)

	; The fixture needs an interpreter, never start a copy of the compiled test suite.
	If @Compiled Then Return
	Local $name = "MyChrome-test-" & @AutoItPID & ".exe", $file = $root & "\" & $name
	Local $script = $root & "\test app.au3", $args = '"' & $script & '"'
	Local $title = "MyChrome test window " & @AutoItPID
	Assert(FileWrite($script, '#NoTrayIcon' & @CRLF & 'GUICreate("' & $title & '")' & @CRLF & "Sleep(15000)"), "external program fixture")
	Assert(FileCopy(@AutoItExe, $file), "external program copy")
	Local $first = _WinAPI_CreateJobObject(), $second = _WinAPI_CreateJobObject()
	Assert($first And $second, "private external app jobs")
	Assert(StartExternalApp($file, $args, $first), "track newly launched app")
	Local $pid = ProcessWait($name, 3)
	$window = WinWait($title, "", 5)
	Assert($pid And $window And BrowserMouseThread($window, $pid), "matching test app running")
	Assert(Not StartExternalApp($file, $args, $second), "skip existing instance")
	Assert(_WinAPI_TerminateJobObject($second) And ProcessExists($pid), "existing app survives another launcher exit")
	Assert(_WinAPI_TerminateJobObject($first) And ProcessWaitClose($pid, 3), "close owned app")
	; Exercise the opposite bitness when both AutoIt interpreters are installed.
	Local $other = StringRegExpReplace(@AutoItExe, '[^\\]+$', '') & (@AutoItX64 ? "AutoIt3.exe" : "AutoIt3_x64.exe")
	If @OSArch <> "X86" And FileExists($other) Then
		$file = $root & "\other-" & $name
		Assert(FileCopy($other, $file) And StartExternalApp($file, $args, $first), "start opposite architecture")
		$window = WinWait($title, "", 5)
		Assert($window, "opposite architecture window")
		$pid = WinGetProcess($window)
		$thread = BrowserMouseThread($window, $pid)
		Assert(@error = 1 And Not $thread, "cross-bitness mouse hook skipped")
		Assert(_WinAPI_TerminateJobObject($first) And ProcessWaitClose($pid, 3), "close other architecture")
	EndIf
	_WinAPI_CloseHandle($second)
	_WinAPI_CloseHandle($first)
EndFunc

Func TestChromeChannels()
	Local $id, $request = ChromeUpdateRequest("Dev", "x64", $id)
	Assert(StringRegExp($request, '<os platform="win" version="\d+\.\d+\.\d+\.\d+" sp="" arch="x64"'), "full Windows version")
	Assert(StringInStr($request, 'ap="x64-dev-statsdef_1"'), "Dev x64")
	Local $chromeId = $id, $version, $urls
	Assert(StringInStr(ChromeUpdateRequest("Beta", "x86", $id), 'ap="1.1-beta"'), "Beta x86")
	Assert(StringInStr(ChromeUpdateRequest("Stable", "x86", $id), 'ap=""'), "Stable x86")
	Local $canaryId, $canary = ChromeUpdateRequest("Canary", "x64", $canaryId)
	Assert(StringInStr($canary, 'ap="x64-canary"') And $canaryId <> $chromeId, "Canary app")
	Assert(ChromeUpdateRequest("unknown", "x64", $id) = "", "reject an unknown channel")
	Assert(Not StringInStr($request, "targetversionprefix"), "existing settings follow the channel")
	Local $pinned = ChromeUpdateRequest("Stable", "x64", $id, "158")
	Assert(StringInStr($pinned, 'targetversionprefix="158." rollback_allowed="true"'), "major version request")
	Assert(StringInStr(ChromeUpdateRequest("Beta", "x86", $id, "158.0.8127.18"), 'targetversionprefix="158.0.8127.18"'), "exact version request")
	Assert(ChromeUpdateRequest("Dev", "x64", $id, "158.0") = "", "incomplete version rejected")
	Assert(ChromeUpdateRequest("Stable", "x64", $id, '158"') = "", "invalid version rejected")
	Local $base = ".\Chrome\portable.exe", $slot = ChromeVersionPath($base, "Stable", 1, "158")
	Assert($slot = ".\Chrome\Versions\Stable-x86-158\portable.exe", "side by side executable")
	Assert(ChromeVersionPath($base, "Stable", 1, "") = $base, "return to configured path")
	Assert(ChromeVersionPath($base, "Dev", 1, "..\old") = "", "invalid version cannot choose a directory")
	Assert(ChromeVersionPath($base, "Chromium", 1, "158") = "", "snapshots have no Chrome milestone")
	Assert(Not ChromeVersionMatches("158.0.8127.108", "158.0.8127.10"), "full version must match exactly")
	Assert(Not ChromeVersionMatches("158.0.8127.108", "15"), "major must match exactly")

	Local $sha256, $expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
	Local $app = '<response><app status="ok" appid="' & $chromeId & '">'
	Local $xml = $app & '<updatecheck status="ok"><urls><url codebase="http://dl.google.com/a/"/>' & _
			'<url codebase="https://dl.google.com/b/"/></urls>' & @LF & '<manifest other="1" version="160.0.1.2">' & _
			'<actions><action name="ignore.exe"/></actions>' & @LF & '<packages><package name="chrome_installer.exe" hash_sha256="' & $expected & '"/>' & _
			'</packages></manifest></updatecheck></app></response>'
	Assert(ParseChromeUpdate($xml, $chromeId, $version, $urls, $sha256) = "ok", "multiline Omaha XML")
	Assert($sha256 = $expected, "digest from the selected package")
	Local $missing = StringReplace($xml, ' hash_sha256="' & $expected & '"', '')
	Assert(ParseChromeUpdate($missing, $chromeId, $version, $urls, $sha256) = "nohash" And $urls = "", "reject missing Chrome checksum")
	Assert(ParseChromeUpdate(StringReplace($xml, $expected, "bad"), $chromeId, $version, $urls, $sha256) = "nohash" And $urls = "", "reject malformed Chrome checksum")
	Assert(ParseChromeUpdate($xml, $chromeId, $version, $urls, $sha256) = "ok", "retry with verified metadata")
	Assert($version = "160.0.1.2" And $urls == "https://dl.google.com/b/chrome_installer.exe", "HTTPS installer only")
	Assert(ParseChromeUpdate($xml, $chromeId, $version, $urls, $sha256, "160") = "ok", "patch of requested milestone")
	Assert(ParseChromeUpdate($xml, $chromeId, $version, $urls, $sha256, "160.0.1.2") = "ok", "exact requested patch")
	Assert(ParseChromeUpdate($xml, $chromeId, $version, $urls, $sha256, "158") = "noupdate", "ignore newer version returned by server")
	Assert($version = "" And $urls = "" And $sha256 = "", "no fallback to latest for a pinned version")
	Assert(ParseChromeUpdate($app & '<updatecheck status="noupdate"/></app></response>', $chromeId, $version, $urls, $sha256) = "noupdate", "no compatible installer")
	Assert($version = "" And $urls = "" And $sha256 = "", "no stale link after a channel change")
	Assert(ParseChromeUpdate($xml, $canaryId, $version, $urls, $sha256) = "", "ignore another app")
	Assert(ParseChromeUpdate(StringReplace($xml, "https:", "http:"), $chromeId, $version, $urls, $sha256) = "", "no secure URL")
	Assert(ParseChromeUpdate("<response>", $chromeId, $version, $urls, $sha256) = "", "truncated response")

	Local $header = "x-goog-hash: crc32c=NsT4Mw==, md5=kAFQmDzST7DWlj99KOF/cg==" & @CRLF
	Assert(ChromiumSnapshotDigest($header) = "900150983cd24fb0d6963f7d28e17f72", "combined Google Cloud checksum header")
	Assert(ChromiumSnapshotDigest("X-Goog-Hash: md5=kAFQmDzST7DWlj99KOF/cg==") = "900150983cd24fb0d6963f7d28e17f72", "separate MD5 header")
	Assert(ChromiumSnapshotDigest("x-goog-hash: crc32c=NsT4Mw==") = "", "missing snapshot MD5")
	Assert(ChromiumSnapshotDigest("x-goog-hash: md5=bad") = "", "invalid snapshot MD5")
	Assert(ParseChromiumSnapshot("123" & @CRLF, "x64", False, $version, $urls) = "ok", "trim snapshot revision")
	Assert($version = "123" And StringInStr($urls, "/Win_x64/123/mini_installer.exe"), "Chromium x64")
	ParseChromiumSnapshot("456", "x86", True, $version, $urls)
	Assert(StringInStr($urls, "/Win/456/mini_installer.exe") And Not StringInStr($urls, "/Win_x64/"), "Chromium x86")
	Assert(ParseChromiumSnapshot("45x", "x86", False, $version, $urls) = "", "invalid revision")
EndFunc

Func TestNutstore()
	Local $folder = ChrW(0x4E91) & "\My Files #100%/"
	Assert(NutstoreConfigPath($folder, "Custom+.ini") == "/dav/%E4%BA%91/My%20Files%20%23100%25/Custom%2B.ini", "WebDAV UTF-8 path and custom launcher name")
	Assert(NutstoreConfigPath("/backups/", "MyChrome.ini") == "/dav/backups/MyChrome.ini", "cloud folder separators")
	Assert(NutstoreConfigPath("backups/../other", "MyChrome.ini") = "", "reject relative traversal in the cloud folder")
	Assert(NutstoreConfigPath("https://other.example/path", "MyChrome.ini") = "", "expect a folder instead of a URL")
	Local $emptyFile = $root & "\empty.ini", $handle = FileOpen($emptyFile, $FO_OVERWRITE)
	FileClose($handle)
	Assert(NutstorePutFile(0, $emptyFile, "", "") = $NutstoreFileError, "empty configuration does not replace a backup")
	Assert(NutstorePutFile(0, $root & "\missing.ini", "", "") = $NutstoreFileError, "missing configuration")
EndFunc

Func TestRelease()
	Local $file = $root & "\package", $hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
	FileWrite($file, "abc")
	Assert(VerifyReleaseArchive($file, $hash), "valid SHA-256")
	FileWrite($file, "x")
	Assert(Not VerifyReleaseArchive($file, $hash), "altered archive")
	Assert(Not VerifyReleaseArchive($file, ""), "missing digest")
	Local $manifest = ChrW(0xFEFF) & "latest=3.8.2" & @CRLF & "sha256=" & $hash & @LF
	Assert(ReleaseField($manifest, "latest") = "3.8.2", "BOM and CRLF")
	Assert(ReleaseField($manifest, "sha256") = $hash, "LF and digest")
	Assert(ReleaseField($manifest & "sha256=x", "sha256") = "", "duplicate digest")
	Assert(ReleaseArchiveURL("../3.8.2", "") = "", "invalid version")
	Assert(StringRight(ReleaseArchiveURL("3.8.2", "_x64"), 10) = "8.2_x64.7z", "architecture")
	Local $release = FileRead(@ScriptDir & "\Update.txt")
	Local $version = ReleaseField($release, "latest"), $suffix = @AutoItX64 ? "_x64" : ""
	Local $archive = @ScriptDir & "\release\MyChrome_v" & $version & $suffix & ".7z"
	Local $trusted = ReleaseField($release, "sha256" & $suffix)
	Local $unpack = $root & "\unpack", $launcher = $root & "\launcher.exe"
	DirCreate($unpack)
	FileWrite($launcher, "previous launcher")
	Assert(Not InstallLauncherArchive($archive, $hash, $launcher, $unpack) And FileRead($launcher) = "previous launcher", "reject before replacement")
	Assert(InstallLauncherArchive($archive, $trusted, $launcher, $unpack), "extract and install trusted archive")
	Assert(FileRead($launcher & ".bak") = "previous launcher" And FileGetVersion($launcher) = $version & ".0", "installed executable and backup")
EndFunc

Func TestChromeInstaller()
	Local $dir = $root & "\installer", $bin = $dir & "\Chrome-bin", $installer = $dir & "\chrome_installer.exe"
	Local $version = FileGetVersion(@AutoItExe), $target = "Beta-x64-" & $version
	DirCreate($bin & "\" & $version)
	FileCopy(@AutoItExe, $bin & "\chrome.exe")
	FileCopy(@AutoItExe, $bin & "\" & $version & "\chrome.dll")
	Local $pack = '"' & @ScriptDir & '\7zr.exe" a -t7z -mx=0 '
	Assert(RunWait($pack & 'chrome.7z Chrome-bin', $dir, @SW_HIDE) = 0, "pack direct Chrome-bin")
	FileCopy($dir & "\chrome.7z", $installer)
	Assert(Not CachedChromeInstaller($dir, $target, ""), "incomplete downloads cannot be reused")
	Local $expected = Hex(_Crypt_HashFile($installer, $CALG_SHA_256))
	Local $snapshot = "Chromium-x64-123", $md5 = Hex(_Crypt_HashFile($installer, $CALG_MD5))
	Assert(Not RememberChromeInstaller($dir, $target, ""), "missing official digest cannot publish cache")
	Assert(Not RememberChromeInstaller($dir, $target, $md5), "Chrome requires SHA-256")
	Assert(Not RememberChromeInstaller($dir, $snapshot, $expected), "snapshot requires official MD5")
	Assert(RememberChromeInstaller($dir, $snapshot, $md5) And CachedChromeInstaller($dir, $snapshot, $md5), "verify snapshot on download and retry")
	Assert(Not CachedChromeInstaller($dir, $snapshot, "900150983cd24fb0d6963f7d28e17f72"), "different official snapshot checksum")
	Assert(Not RememberChromeInstaller($dir, $target, "bad"), "reject unexpected installer digest")
	Assert(RememberChromeInstaller($dir, $target, $expected), "record completed installer")
	Assert(CachedChromeInstaller($dir, $target, $expected), "reuse on retry")
	Assert(Not CachedChromeInstaller($dir, $target, ""), "retry requires official checksum")
	Assert(Not CachedChromeInstaller($dir, "Beta-x86-" & $version, $expected), "ignore different architecture")
	Assert(Not CachedChromeInstaller($dir, $target, "bad"), "ignore changed manifest digest")
	Local $scratch = $dir & "\direct"
	DirCreate($scratch)
	Assert(UnpackChromeInstaller($installer, $scratch), "Chrome direct layout")
	Assert(StageChromeLayout($scratch & "\Chrome-bin", $version, $scratch & "\payload", $dir), "stage direct layout")
	FileWrite($installer, "changed")
	Assert(Not CachedChromeInstaller($dir, $target, $expected), "reject altered cache")
	Local $nested = $dir & "\mini_installer.exe"
	Assert(RunWait($pack & 'mini_installer.exe chrome.7z', $dir, @SW_HIDE) = 0, "pack nested layout")
	$scratch = $dir & "\nested"
	DirCreate($scratch)
	Assert(UnpackChromeInstaller($nested, $scratch), "Chromium nested layout")
	Assert(StageChromeLayout($scratch & "\Chrome-bin", $version, $scratch & "\payload", $dir), "stage nested layout")
EndFunc

Func TestBrowser()
	Local $dir = $root & "\Chrome", $stage = $dir & "\~updated", $exe = "portable.exe"
	DirCreate($stage & "\locales")
	DirCreate($dir & "\locales")
	FileWrite($dir & "\" & $exe, "old exe")
	FileWrite($dir & "\chrome.dll", "old dll")
	FileWrite($dir & "\locales\custom", "keep")
	FileWrite($dir & "\00-existing", "old")
	FileWrite($stage & "\00-existing", "new")
	FileWrite($stage & "\01-added", "new")
	FileWrite($stage & "\locales\en", "English")
	FileCopy(@AutoItExe, $stage & "\chrome.exe")
	FileCopy(@AutoItExe, $stage & "\chrome.dll")
	Local $version = FileGetVersion(@AutoItExe)
	Assert(ChromePayloadVersion($stage) = $version, "valid staged components")
	Local $handle = _WinAPI_CreateFile($dir & "\chrome.dll", 2, 2, 0) ; OPEN_EXISTING, deny sharing
	Assert($handle, "exclusive lock")
	Local $result = ApplyChromeFiles($dir, $exe), $error = @error
	Assert(Not $result And $error = 1, "locked file must fail")
	_WinAPI_CloseHandle($handle)
	Assert(FileRead($dir & "\00-existing") = "old" And Not FileExists($dir & "\01-added"), "rollback modified and added files")
	Assert(FileRead($dir & "\" & $exe) = "old exe" And FileRead($dir & "\chrome.dll") = "old dll", "old browser retained")
	Assert(ChromePayloadVersion($stage) = $version, "retry stage retained")
	Assert(ApplyChromeFiles($dir, $exe) = $version, "retry completes")
	Assert(ChromePayloadVersion($dir, $exe) = $version And Not FileExists($dir & "\chrome.exe"), "custom executable path")
	Assert(FileRead($dir & "\locales\custom") = "keep" And FileRead($dir & "\locales\en") = "English", "nested installation")
	Assert(Not FileExists($stage) And Not FileExists($dir & "\~mychrome-rollback"), "commit cleanup")

	; An interrupted transaction may have published a replacement before it could roll back.
	Local $entry = $dir & "\~mychrome-rollback\entries\00-existing"
	DirCreate($entry)
	DirCreate($stage)
	FileMove($dir & "\00-existing", $entry & "\old")
	FileWrite($dir & "\00-existing", "partial")
	Assert(RecoverChromeFiles($dir) And FileRead($dir & "\00-existing") = "new", "recover interrupted application")
	$result = ApplyChromeFiles($dir, $exe)
	Assert(@error = 1 And Not $result And FileExists($stage), "invalid stage retained")
EndFunc

Func TestProfile()
	Local $dir = $root & "\User Data", $machine = "M1", $owner = "M1-U1", $other = "M2-U2"
	DirCreate($dir)
	Assert(SelectProfile($dir, $machine, $owner) = $dir, "bind new profile")
	FileWrite($dir & "\Local State", '{"variations_seed":"abc","other":"untouched"}')
	FileWrite($dir & "\Bookmarks", "bookmarks")
	Local $copy = SelectProfile($dir, "M2", $other), $choice = @extended
	Assert($choice = 1 And Not FileExists($copy), "selecting or declining does not create a copy")
	Assert(CopyProfileForEnvironment($dir, $copy, $other), "create separate profile")
	Assert(FileRead($copy & "\Local State") = FileRead($dir & "\Local State"), "preserve Local State")
	Assert(FileRead($dir & "\EnvId") = $owner And FileRead($copy & "\EnvId") = $other, "independent markers")
	FileWrite($copy & "\Bookmarks", "+local")
	Assert(SelectProfile($dir, "M2", $other) = $copy And FileRead($copy & "\Bookmarks") = "bookmarks+local", "reuse copy")
	Assert(SelectProfile($dir, $machine, $owner) = $dir And FileRead($dir & "\Bookmarks") = "bookmarks", "return to source")
	Assert(WriteProfileMarker($dir, $machine), "legacy fixture")
	SelectProfile($dir, $machine, $owner)
	Assert(@extended = 2 And FileRead($dir & "\EnvId") = $machine, "unknown legacy account requires a decision")
	Local $unknown = $root & "\unmarked"
	DirCreate($unknown)
	FileWrite($unknown & "\Local State", "{}")
	$copy = SelectProfile($unknown & "\", $machine, $owner)
	Assert(@extended = 1 And $copy = $unknown & ".MyChrome-" & $owner, "trailing separator and unmarked existing profile")
	DirCreate($copy)
	FileWrite($copy & "\unrelated", "keep")
	SelectProfile($unknown, $machine, $owner)
	Assert(@error And FileRead($copy & "\unrelated") = "keep", "existing unrelated directory is preserved")
	Assert(ProfileEnvironment($machine) <> "", "current Windows token identifies profile environment")
EndFunc
