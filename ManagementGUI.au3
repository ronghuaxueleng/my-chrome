#include-once
Global $hProfileChoice, $hVersionChoice, $hNutstoreRestore

Func CreateManagementTab()
	GUICtrlCreateTabItem(lang("Manage", "Tab", "管理"))
	GUICtrlCreateGroup(lang("Manage", "Profiles", "浏览器配置"), 15, 75, 470, 115)
	$hProfileChoice = GUICtrlCreateCombo("", 28, 102, 210, 26, $CBS_DROPDOWNLIST)
	Local $default = "(" & $AppName & ".ini)"
	GUICtrlSetData(-1, $default & ProfileNames($baseConfig), $activeProfile = "" ? $default : $activeProfile)
	GUICtrlCreateButton(lang("Manage", "New", "新建"), 248, 100, 100, 26)
	GUICtrlSetOnEvent(-1, "GUI_NewProfile")
	GUICtrlCreateButton(lang("Manage", "Switch", "切换"), 358, 100, 110, 26)
	GUICtrlSetOnEvent(-1, "GUI_SwitchProfile")
	GUICtrlCreateLabel(lang("Manage", "ProfileTip", "新配置复制已保存的设置，使用独立的数据目录。切换前请先应用修改。"), 28, 138, 436, 43)
	GUICtrlCreateGroup(lang("Manage", "Versions", "已安装的指定版本"), 15, 198, 470, 114)
	$hVersionChoice = GUICtrlCreateCombo("", 28, 225, 325, 26, $CBS_DROPDOWNLIST)
	GUICtrlCreateButton(lang("Manage", "Clean", "移除"), 362, 223, 106, 26)
	GUICtrlSetOnEvent(-1, "GUI_CleanVersion")
	GUICtrlCreateLabel(lang("Manage", "VersionTip", "选择版本后可将程序目录移到回收站。使用中或配置已选用的版本会保留。"), 28, 260, 436, 42)
	GUICtrlCreateGroup(lang("Manage", "Data", "本机用户数据"), 15, 321, 470, 128)
	GUICtrlCreateButton(lang("Manage", "Backup", "备份用户数据"), 28, 348, 138, 28)
	GUICtrlSetOnEvent(-1, "GUI_BackupData")
	GUICtrlCreateButton(lang("Manage", "Restore", "恢复到新目录"), 173, 348, 157, 28)
	GUICtrlSetOnEvent(-1, "GUI_RestoreData")
	GUICtrlCreateButton(lang("Downgrade", "Button", "降级保护"), 337, 348, 131, 28)
	GUICtrlSetOnEvent(-1, "GUI_DowngradeManager")
	GUICtrlCreateLabel(lang("Manage", "DataTip", "先关闭 Chrome。备份包含敏感数据，请妥善保管。恢复后点“应用”保存新路径，原目录保留。"), 28, 387, 436, 54)
EndFunc

Func ReloadSettings()
	StopChromeVersionCheck()
	Local $command = '"' & @AutoItExe & '"'
	If Not @Compiled Then $command &= ' "' & @ScriptFullPath & '"'
	If Not Run($command & " -set", @ScriptDir) Then MsgBox(48, "MyChrome", lang("Manage", "Reopen", "请手动重新打开设置。"))
	Exit
EndFunc

Func GUI_NewProfile()
	If $IsUpdating Then Return
	Local $prompt = lang("Manage", "Name", "新配置名称（1 至 40 个字，可用字母、数字、中文、空格、下划线和短横线）")
	Local $name = StringStripWS(InputBox("MyChrome", $prompt, "", "", 380, 165, Default, Default, 0, $hSettings), 3)
	If $name = "" Then Return
	If Not CreateLauncherProfile($baseConfig, $inifile, $name) Then
		MsgBox(48, "MyChrome", lang("Manage", "CreateFailed", "新建失败。请检查名称、同名目录和写入权限。"), 0, $hSettings)
		Return
	EndIf
	GUICtrlSetData($hProfileChoice, $name, $name)
	GUI_SwitchProfile()
EndFunc

Func GUI_SwitchProfile()
	If $IsUpdating Then Return
	Local $name = GUICtrlRead($hProfileChoice)
	If StringLeft($name, 1) = "(" Then $name = ""
	If $name = $activeProfile Then Return
	If MsgBox(292, "MyChrome", lang("Manage", "SwitchConfirm", "切换配置并重新打开设置？未应用的修改会丢失。") & @CRLF & ProfileConfig($baseConfig, $name), 0, $hSettings) <> 6 Then Return
	If ActivateProfile($baseConfig, $name) Then ReloadSettings()
	MsgBox(48, "MyChrome", lang("GUI", "SaveSettingsFailed", "无法读取或保存配置，请检查目录权限。"), 0, $hSettings)
EndFunc

Func RefreshInstalledVersions()
	If Not $hVersionChoice Then Return
	Local $dir, $exe
	SplitPath(FullPath(GUICtrlRead($hChromePath)), $dir, $exe)
	Local $items = _FileListToArray($dir & "\Versions", "*", $FLTA_FOLDERS)
	_GUICtrlComboBox_ResetContent($hVersionChoice)
	If Not IsArray($items) Then Return
	For $i = 1 To $items[0]
		Local $version = InstalledVersion($dir, $exe, $items[$i])
		If $version <> "" Then GUICtrlSetData($hVersionChoice, $items[$i] & "   (" & $version & ")")
	Next
	_GUICtrlComboBox_SetCurSel($hVersionChoice, 0)
EndFunc

Func GUI_CleanVersion()
	If $IsUpdating Then Return
	Local $slot = StringRegExpReplace(GUICtrlRead($hVersionChoice), " .*", ""), $dir, $exe
	SplitPath(FullPath(GUICtrlRead($hChromePath)), $dir, $exe)
	If Not InstalledVersion($dir, $exe, $slot) Then Return
	Local $path = $dir & "\Versions\" & $slot
	If MsgBox(292, "MyChrome", lang("Manage", "CleanConfirm", "将此版本的整个程序目录移到回收站？") & @CRLF & $path, 0, $hSettings) <> 6 Then Return
	If PathInside(FullPath(GUICtrlRead($hUserDataDir)), $path) Or PathInside(FullPath(GUICtrlRead($hCacheDir)), $path) Or _
			Not RecycleVersion($baseConfig, $dir, $exe, $slot, GUI_ChromePath()) Then
		MsgBox(48, "MyChrome", lang("Manage", "CleanFailed", "无法移除。请确认版本未被选用、正在运行或更新，且目录中没有用户数据。"), 0, $hSettings)
	EndIf
	GUI_LoadVersionChoices()
EndFunc

Func GUI_BackupData()
	GUI_CopyUserData(False)
EndFunc

Func GUI_RestoreData()
	GUI_CopyUserData(True)
EndFunc

Func GUI_CopyUserData($restore, $snapshot = "")
	If $IsUpdating Then Return
	Local $source = FullPath(GUICtrlRead($hUserDataDir))
	If $snapshot <> "" Then
		$source = $snapshot
	ElseIf $restore Then
		$source = FileSelectFolder(lang("Manage", "ChooseBackup", "选择含 Local State 的备份目录"), "", 0, "", $hSettings)
		If @error Or $source = "" Then Return
	ElseIf FileExists($source & "\Local State") Then
		Local $environment = ProfileEnvironment($EnvID)
		If Not $environment Then Return
		$source = SelectProfile($source, $EnvID, $environment)
		If @error Or @extended Then $source = ""
	EndIf
	Local $parent = FileSelectFolder(lang("Manage", "ChooseParent", "选择存放新副本的文件夹"), "", 1, "", $hSettings)
	If @error Or $parent = "" Then Return
	SplashTextOn("MyChrome", lang("GUI", "CopyingUserData", "正在复制 Chrome 用户数据文件..."), 320, 55)
	Local $dest = CopyUserSnapshot($source, $parent, $restore ? "MyChrome-Restore" : "MyChrome-Backup")
	SplashOff()
	If $dest = "" Then
		MsgBox(48, "MyChrome", lang("Manage", "CopyFailed", "复制失败。请关闭浏览器，检查源数据和空间，目标不能在源目录中。"), 0, $hSettings)
		Return
	EndIf
	If $restore Then
		GUICtrlSetData($hUserDataDir, RelativePath($dest))
		GUICtrlSetState($hCopyData, $GUI_UNCHECKED)
	EndIf
	MsgBox(64, "MyChrome", lang("Manage", "SavedAs", "已保存到") & @CRLF & $dest, 0, $hSettings)
EndFunc
