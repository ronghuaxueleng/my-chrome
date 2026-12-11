#include "LauncherUpdate.au3"
#include "PortableProfile.au3"
#include "Nutstore.au3"

Global $root = _TempFile(@TempDir, "MyChrome-test-")
Assert(DirCreate($root), "create temporary directory")
TestRelease()
TestBrowser()
TestProfile()
TestNutstore()
Assert(DirRemove($root, 1), "clean temporary directory")
ConsoleWrite("PASS: launcher integrity, browser rollback/retry, profile isolation, Nutstore configuration backup" & @CRLF)

Func Assert($ok, $label)
	If $ok Then Return
	ConsoleWrite("FAIL: " & $label & " (" & $root & ")" & @CRLF)
	Exit 1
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
	Local $archive = @ScriptDir & "\release\MyChrome_v3.8.1.7z"
	Local $trusted = "50C8D88EC46A7F690526FDEA8C17A14277224B9044E2014AF0B50924FAFF83B1"
	Local $unpack = $root & "\unpack", $launcher = $root & "\launcher.exe"
	DirCreate($unpack)
	FileWrite($launcher, "previous launcher")
	Assert(Not InstallLauncherArchive($archive, $hash, $launcher, $unpack) And FileRead($launcher) = "previous launcher", "reject before replacement")
	Assert(InstallLauncherArchive($archive, $trusted, $launcher, $unpack), "extract and install trusted archive")
	Assert(FileRead($launcher & ".bak") = "previous launcher" And FileGetVersion($launcher) = "3.8.1.0", "installed executable and backup")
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
