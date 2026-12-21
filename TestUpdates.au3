#include "LauncherUpdate.au3"
#include "PortableProfile.au3"
#include "Nutstore.au3"
#include "ChromeChannels.au3"

Global $root = _TempFile(@TempDir, "MyChrome-test-")
Assert(DirCreate($root), "create temporary directory")
TestRelease()
TestChromeInstaller()
TestBrowser()
TestChromeChannels()
TestProfile()
TestNutstore()
Assert(DirRemove($root, 1), "clean temporary directory")
ConsoleWrite("PASS: launcher integrity, browser rollback/retry, Chrome channels, profile isolation, Nutstore configuration backup" & @CRLF)

Func Assert($ok, $label)
	If $ok Then Return
	ConsoleWrite("FAIL: " & $label & " (" & $root & ")" & @CRLF)
	Exit 1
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
	Assert(Not RememberChromeInstaller($dir, $target, "bad"), "reject unexpected installer digest")
	Assert(RememberChromeInstaller($dir, $target, $expected), "record completed installer")
	Assert(CachedChromeInstaller($dir, $target, $expected), "reuse on retry")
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
