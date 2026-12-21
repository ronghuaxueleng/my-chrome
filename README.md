## 简介

MyChrome 是Google Chrome的便携版引导器，
1. 自定义Chrome浏览器程序文件、数据文件夹、缓存文件夹的位置等。
2. 制作Chrome便携版，可设为默认浏览器。
3. 便携版浏览器可自动更新，支持Stable / Beta / Dev / Canary / Chromium，可设置代{过}{滤}理服务器，支持多线程下载。
4. 支持浏览器启动/退出时运行外部程序。

![https://github.com/cnjackchen/my-chrome/blob/master/MyChrome_v3.7.gif](https://github.com/cnjackchen/my-chrome/blob/master/MyChrome_v3.7.gif)

## License

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

## 最近更新
 **v3.8.4**

 修复 Stable、Beta、Dev、Canary 查询更新失败的问题。Chromium 按系统位数和“只下载 32 位浏览器”选项选择快照。旧配置中的新浪下载源自动改用 Google 官方源。

 **v3.8.3**

 可在设置的“坚果云”选项卡中手动备份启动器配置。

 **v3.8.2**

 启动器通过 HTTPS 读取本仓库的发布清单，校验压缩包的 SHA-256 后再安装。浏览器更新失败时会恢复旧文件，保留待更新包供下次重试。升级 3.8.1 时，请先退出 MyChrome，手动解压新版并替换原目录中的 MyChrome.exe。

 **2017.03.12 v3.8.1**
修正 Stable/Beta/Dev/Canary 分支的更新问题

[更新历史](https://github.com/cnjackchen/my-chrome/wiki/History)

## 下载
[32 位启动器](release/MyChrome_v3.8.4.7z) · [64 位启动器](release/MyChrome_v3.8.4_x64.7z)
 
32位系统只能用32位的MyChrome/Chrome；64位系统可用任意选择使用32/64位的MyChrome/Chrome。

## 多语言
简体中文，繁体中文，英语。如果您要翻译其他语言:
 1. 选择英语或繁体中文。
 2. 在`lang`文件夹中找到语言文件 `en-US.ini`或 `zh-TW.ini`。
 3. 翻译`lang.ini`。

## 使用说明
 1. 下载并解压`MyChrome_vXX.7z`到任意位置。
 2. 运行 `MyChrome.exe` 显示设置界面，如有必要修改设置。
 3. 点击 `确定`... 就这么简单!
 4. 以后如果要调用设置界面，双击`MyChrome.vbs`。

### 将启动器配置备份到坚果云

1. 登录坚果云网页版，在“账户信息 → 安全选项 → 第三方应用管理”中为 MyChrome 生成应用密码。[坚果云官方说明](https://help.jianguoyun.com/?p=2064)
2. 双击启动器目录中的 MyChrome.vbs 打开设置。若刚修改过配置，先点“应用”，再切换到“坚果云”。
3. 填写坚果云账号、应用密码和已有的云端文件夹，点击“上传到坚果云”。默认备份到“我的坚果云/MyChrome.ini”，再次上传会覆盖同名文件。应用密码仅用于当前设置窗口，上传成功后会清空。

备份内容是启动器同目录的 INI 文件。若改过启动器的文件名，配置和云端备份也会使用相应的名称。

### 更换电脑或 Windows 账户

首次在新环境打开已有配置时，先关闭正在使用原目录的 Chrome，再按提示建立当前账户的副本。副本默认位于原目录旁，原数据位于盘符或共享根目录时存入本机的 MyChrome 配置目录。此后在同一环境会重复使用该副本。两个目录各自保存后续改动，第一次复制需要额外磁盘空间。旧版配置只记录了电脑，同一台电脑升级时，确认仍是原 Windows 账户即可继续沿用原目录。

书签和历史记录随副本带过去。曾开启密码同步的用户可以在新环境登录同一 Google 账户恢复密码。仅保存在本机的密码可在原电脑通过 Chrome 密码管理器导出，再在新电脑导入，完成后请删除明文 CSV。网站 Cookie 受 Windows 和 Chrome 的加密保护，访问网站时可能需要重新登录。

## 问题反馈
 1. [Issues](https://github.com/cnjackchen/my-chrome/issues)
 2. [卡饭论坛的帖子](http://bbs.kafan.cn/thread-1725205-1-1.html)
