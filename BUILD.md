# 在 Windows 上构建 MyChrome

需要 64 位 Windows、Windows PowerShell 5.1 或更高版本、安装了两种架构解释器和 Aut2Exe 的 AutoIt 3。已在 AutoIt 3.3.18.0 验证。仓库附带 `7zr.exe`、图标、语言文件和两个位数的鼠标钩子 DLL。构建脚本复用这些 DLL。钩子源代码和 Pelles C 工程位于 `MouseHook`。

在项目根目录执行以下命令。若安装在默认 Program Files (x86) 目录或 `D:\autoit3`，可以省略 `-AutoItDir`。

```powershell
.\Build.ps1 -AutoItDir D:\autoit3
```

加上 `-Online` 会额外请求 Google 的 Stable 更新清单和 Chromium 快照元数据，验证官方摘要可用，不下载浏览器安装包。默认构建只做离线测试。可用 `-OutputDirectory` 指定一个尚不存在的输出目录。

## 自动化步骤

1. Au3Check 检查入口、测试和测试用浏览器源文件。
2. Aut2Exe 分别编译 x86 和 x64，校验 PE 架构与文件版本。
3. `tests\Download.au3` 通过本机回环地址模拟下载中断、重启续传、错误的字节范围、服务器返回完整文件、延迟接收及取消。单独运行时，在启动器路径后追加 `-long`，可以测试停发文件内容 122 秒后继续下载。
4. `tests\Lifecycle.au3` 在临时目录中用编译好的启动器和测试程序验证子进程响应、启动参数、结束、独立配置切换、指定版本与取消指定版本。跨主版本降级测试覆盖默认选项、取消、记住选择、备份失败时停止启动、三种启动方式及同版本再次启动。测试配置关闭默认浏览器注册、自动更新和鼠标增强。
5. `TestUpdates.au3` 覆盖更新包校验、文件回滚、渠道解析、数据迁移、配置恢复、版本清理保护、管道通信、外部进程和鼠标钩子。降级保护测试还会验证版本判断、目录参数冲突、自动备份轮换、手动备份保留，以及独立副本中的书签和扩展文件。测试还会读取仓库根目录 `Update.txt` 及对应的已发布包，请保持二者匹配。
6. 仅将 `MyChrome.exe` 放入各自的 7z 包，测试压缩包并计算 SHA-256。两个架构都通过后生成候选 `Update.txt`。失败时脚本会返回错误，输出可能不完整。

## 发布

默认输出位置为 `dist\<时间戳>`。`x86` 和 `x64` 子目录中的 `BrowserFixture.exe` 只用于测试。可分发的文件位于输出目录的 `release` 子目录。

准备正式版本时，先同步 `MyChrome.au3` 的 AppVersion、编译指令、语言文件中的 Version 和 `ReleaseNotes.txt` 的三语说明。重新构建，检查候选清单中的版本、下载地址和摘要。当前开发版沿用 3.8.7 的版本号，请勿用开发包替换已发布的同名包。

正式发布时，将两个新版本压缩包及其对应的清单作为同一批变更加入仓库，更新 README 下载链接和版本记录。构建脚本只生成本地候选文件，不改写仓库的 `release` 和 `Update.txt`，也不会推送或上传。

## 代码入口

- `MyChrome.au3` 负责主窗口、启动顺序和浏览器更新协调。
- `LauncherSettings.au3` 和 `LauncherProfiles.au3` 负责 INI、配置切换、版本清理与数据副本。`ManagementGUI.au3` 负责管理页。
- `Downgrade.au3` 负责版本记录、降级判断、独立副本和自动备份轮换。`DowngradeGUI.au3` 负责启动前提示与降级保护管理窗口。
- `BrowserProcesses.au3` 管理进程、窗口及路径。`SimpleMultiThreading.au3` 使用子进程标准输入输出管道。`ChromeDownload.au3` 负责查询和分段下载。
- `ChromeChannels.au3` 解析官方更新信息，`UpdateFiles.au3` 管理安装和回滚，`Nutstore.au3` 负责 WebDAV 传输与本机凭据。
