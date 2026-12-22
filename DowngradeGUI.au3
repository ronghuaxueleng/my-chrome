#include-once
#include "Downgrade.au3"

Func DowngradeOptions()
	Local $options[4] = [lang("Downgrade", "Ask", "每次询问（默认备份）"), _
			lang("Downgrade", "Shared", "备份当前数据后继续共用"), _
			lang("Downgrade", "Separate", "创建或使用此主版本的独立副本"), _
			lang("Downgrade", "Direct", "直接使用原数据，不备份（有风险）")]
	Return $options
EndFunc

Func AskDowngrade($previous, $version, $source, ByRef $remember)
	Local $oldMode = Opt("GUIOnEventMode", 0), $options = DowngradeOptions()
	Local $dialog = GUICreate(lang("Downgrade", "Title", "Chrome 降级保护"), 515, 335, -1, -1, BitOR($WS_CAPTION, $WS_SYSMENU))
	GUICtrlCreateLabel("Chrome  " & $previous & "   →   " & $version, 20, 17, 475, 26)
	GUICtrlSetFont(-1, 11, 600)
	GUICtrlCreateLabel($source, 20, 48, 475, 35, $SS_NOPREFIX)
	GUICtrlCreateLabel(lang("Downgrade", "Warning", "旧版可能无法读取新版数据或运行部分扩展。独立副本创建后与原目录分别保存修改。"), 20, 88, 475, 43)
	Local $radios[4]
	For $i = 1 To 3
		$radios[$i] = GUICtrlCreateRadio($options[$i], 20, 104 + $i * 30, 475, 25)
	Next
	GUICtrlSetState($radios[1], $GUI_CHECKED)
	Local $save = GUICtrlCreateCheckbox(lang("Downgrade", "Remember", "记住此配置的选择，可在“管理”中修改"), 20, 240, 475, 24)
	Local $go = GUICtrlCreateButton(lang("Downgrade", "Launch", "继续启动"), 255, 286, 115, 30)
	Local $cancel = GUICtrlCreateButton(lang("GUI", "Cancel", "取消"), 383, 286, 112, 30)
	Local $choice = 0
	GUISetState(@SW_SHOW, $dialog)
	While True
		Switch GUIGetMsg()
			Case $cancel, $GUI_EVENT_CLOSE
				ExitLoop
			Case $go
				For $i = 1 To 3
					If GUICtrlRead($radios[$i]) = $GUI_CHECKED Then $choice = $i
				Next
				$remember = GUICtrlRead($save) = $GUI_CHECKED
				ExitLoop
		EndSwitch
	WEnd
	GUIDelete($dialog)
	Opt("GUIOnEventMode", $oldMode)
	Return $choice
EndFunc

; Called under the launch and source-directory mutexes, after applying any pending update.
Func PrepareDowngrade(ByRef $source, $version)
	Local $previous = LastProfileVersion($source)
	If Not IsMajorDowngrade($previous, $version) Then Return True
	Local $major = BrowserMajor($version), $mode = DowngradeMode($inifile), $remember = False
	Local $copy = ExistingIndependentProfile($source, $major)
	If $copy <> "" And BrowserForProfile($copy, $ChromePath) Then
		$source = $copy
		Return True
	EndIf
	If ProfileInUse($source) Then
		MsgBox(48, "MyChrome", lang("Update", "ProfileInUse", "请先退出正在使用此数据目录的 Chrome。"))
		Return False
	EndIf
	If $mode = $DowngradeAsk Then $mode = AskDowngrade($previous, $version, $source, $remember)
	If Not $mode Then Return False
	Local $ok = False
	Switch $mode
		Case $DowngradeBackup
			SplashTextOn("MyChrome", lang("Downgrade", "Saving", "正在备份降级前的用户数据…"), 380, 60)
			$ok = SaveAutomaticBackup($baseConfig, AutomaticBackupRoot($baseConfig, $activeProfile), $source, $previous) <> ""
			SplashOff()
		Case $DowngradeSeparate
			SplashTextOn("MyChrome", lang("GUI", "CopyingUserData", "正在准备独立副本…"), 380, 60)
			$copy = PrepareIndependentProfile($source, $major)
			SplashOff()
			If $copy <> "" Then
				$source = $copy
				$ok = True
			EndIf
		Case $DowngradeDirect
			$ok = True
	EndSwitch
	If Not $ok Then
		MsgBox(16, "MyChrome", lang("Downgrade", "Failed", "无法完成降级保护，已停止启动。请关闭 Chrome 并检查目录权限和剩余空间。") & @CRLF & $source)
		Return False
	EndIf
	If $remember And Not SetDowngradeMode($inifile, $mode) Then MsgBox(48, "MyChrome", lang("GUI", "SaveSettingsFailed", "无法保存设置，请检查目录权限。"))
	Return True
EndFunc

Func LoadBackupChoices($root, $combo, $restore, $remove)
	Local $names = AutomaticBackups($root)
	_GUICtrlComboBox_ResetContent($combo)
	For $i = 1 To $names[0]
		Local $stamp = StringRegExpReplace($names[$i], '^Chrome-(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(\d{2}).*$', '$1-$2-$3  $4:$5:$6')
		Local $size = DirGetSize($root & "\" & $names[$i] & "\User Data")
		Local $display = @error ? "?" : StringFormat("%.2f MB", $size / 1048576)
		GUICtrlSetData($combo, $stamp & "     Chrome " & BackupVersion($root, $names[$i]) & "     " & $display)
	Next
	If Not $names[0] Then GUICtrlSetData($combo, lang("Downgrade", "Empty", "暂无自动备份"))
	_GUICtrlComboBox_SetCurSel($combo, 0)
	GUICtrlSetState($restore, $names[0] ? $GUI_ENABLE : $GUI_DISABLE)
	GUICtrlSetState($remove, $names[0] ? $GUI_ENABLE : $GUI_DISABLE)
	Return $names
EndFunc

Func GUI_DowngradeManager()
	If $IsUpdating Then Return
	Local $root = AutomaticBackupRoot($baseConfig, $activeProfile)
	Local $options = DowngradeOptions(), $oldMode = Opt("GUIOnEventMode", 0)
	GUISetState(@SW_DISABLE, $hSettings)
	Local $dialog = GUICreate(lang("Downgrade", "Title", "Chrome 降级保护"), 535, 330, -1, -1, BitOR($WS_CAPTION, $WS_SYSMENU), -1, $hSettings)
	GUICtrlCreateLabel(lang("Downgrade", "Policy", "跨主版本降级时"), 18, 18, 490, 20)
	Local $policy = GUICtrlCreateCombo("", 18, 42, 374, 28, $CBS_DROPDOWNLIST)
	For $i = 0 To 3
		GUICtrlSetData($policy, $options[$i])
	Next
	_GUICtrlComboBox_SetCurSel($policy, DowngradeMode($inifile))
	Local $save = GUICtrlCreateButton(lang("GUI", "Apply", "应用"), 402, 40, 112, 26)
	GUICtrlCreateLabel(lang("Downgrade", "History", "当前配置的自动备份（保留最近 3 份）"), 18, 95, 490, 22)
	Local $combo = GUICtrlCreateCombo("", 18, 120, 496, 28, $CBS_DROPDOWNLIST)
	GUICtrlCreateLabel($root, 18, 156, 496, 43, $SS_NOPREFIX)
	GUICtrlCreateLabel(lang("Downgrade", "RestoreTip", "恢复会创建新目录。回到设置后点击“应用”保存路径，原数据保留。"), 18, 205, 496, 42)
	Local $restore = GUICtrlCreateButton(lang("Manage", "Restore", "恢复到新目录"), 18, 270, 196, 30)
	Local $remove = GUICtrlCreateButton(lang("Downgrade", "Delete", "删除备份"), 226, 270, 140, 30)
	Local $close = GUICtrlCreateButton(lang("Downgrade", "Close", "关闭"), 378, 270, 136, 30)
	Local $names = LoadBackupChoices($root, $combo, $restore, $remove), $selected = ""
	GUISetState(@SW_SHOW, $dialog)
	While True
		Local $event = GUIGetMsg()
		Switch $event
			Case $close, $GUI_EVENT_CLOSE
				ExitLoop
			Case $save
				If SetDowngradeMode($inifile, _GUICtrlComboBox_GetCurSel($policy)) Then
					ExitLoop
				EndIf
				MsgBox(48, "MyChrome", lang("GUI", "SaveSettingsFailed", "无法保存设置，请检查目录权限。"), 0, $dialog)
			Case $restore, $remove
				Local $index = _GUICtrlComboBox_GetCurSel($combo) + 1
				If $index < 1 Or $index > $names[0] Then ContinueLoop
				Local $name = $names[$index]
				If $event = $restore Then
					If BackupVersion($root, $name) Then $selected = $root & "\" & $name & "\User Data"
					ExitLoop
				EndIf
				If MsgBox(292, "MyChrome", lang("Downgrade", "ConfirmDelete", "删除此自动备份？") & @CRLF & $root & "\" & $name, 0, $dialog) <> 6 Then ContinueLoop
				If Not RemoveAutomaticBackup($baseConfig, $root, $name) Then MsgBox(48, "MyChrome", lang("Downgrade", "DeleteFailed", "无法移除备份，请检查目录权限和占用情况。"), 0, $dialog)
				$names = LoadBackupChoices($root, $combo, $restore, $remove)
		EndSwitch
	WEnd
	GUISetState(@SW_ENABLE, $hSettings)
	GUIDelete($dialog)
	GUISwitch($hSettings)
	Opt("GUIOnEventMode", $oldMode)
	If $selected <> "" Then GUI_CopyUserData(True, $selected)
EndFunc
