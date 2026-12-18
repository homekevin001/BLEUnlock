# BLEUnlock Awake

[下载 macOS 版](https://github.com/homekevin001/BLEUnlock/releases/latest) · [上游项目](https://github.com/ts1/BLEUnlock) · [原版选项说明](https://github.com/ts1/BLEUnlock#options)

BLEUnlock Awake 是基于 [BLEUnlock 1.12.2](https://github.com/ts1/BLEUnlock/releases/tag/1.12.2) 的 macOS 菜单栏应用。正常状态下通过蓝牙距离控制锁屏和解锁。单击图标切换到药片模式，开盖常亮，合盖继续工作。使用电池或接上电源时都能开启。

**从 1.14.0 起，应用和电源服务需要配套安装。** 如果只需要开盖常亮，可继续使用不含系统服务的 [1.13.1](https://github.com/homekevin001/BLEUnlock/releases/tag/v1.13.1)。

| 操作 | 结果 |
| --- | --- |
| 单击蓝牙图标 | 暂停距离监测、自动锁屏和自动解锁。系统确认防睡后显示药片图标 |
| 开盖且未锁屏 | 阻止显示器因闲置熄灭，不模拟用户活动 |
| 合盖 | 接电和电池都请求保持运行，在仍启用且未镜像的内屏上显示纯黑画面，开盖撤除。应用不主动触发显示器睡眠或锁屏 |
| 手动锁屏或启动屏保 | 尊重锁屏，后台仍可运行。重新开盖并手动解锁后继续常亮 |
| 再单击 | 结束防睡，检查设置是否恢复。重新监测原设备，等待新信号 |
| 右键或 Control 单击 | 打开原有设置菜单 |

**不要在包内或通风受阻的地方运行。** 按 [Apple 的通风要求](https://support.apple.com/zh-cn/102336) 在平稳、通风良好的表面使用。**药片亮起时，合盖后可能直接回到已解锁的桌面。** 离开电脑前请按 Control-Command-Q 手动锁屏。开关没有固定倒计时。电量不高于 20%、系统报告严重或危急热状态、切换用户、系统实际睡眠、退出或失联都会触发恢复。恢复电源设置不保证立即入睡，也无法保证网络或具体任务持续可用。

## 合盖提醒

药片开启且桌面未锁定时，每次合盖提醒一次。1.15.1 收到合盖事件后立即开始，系统报告标志灯已熄灭就发起首闪。支持的 Mac 会让 Apple 标志灯闪三次，每次亮起时内置触控板振一下。随后标志灯保持点亮，亮度由 macOS 调节。开盖、锁屏或结束药片会停止提醒并交还系统控制。没有新增开关或后台服务。

提醒仅在 Apple 芯片、macOS 27 上尝试。应用分别检查独立标志灯和内置触控板。只有系统允许标志灯自动调光时才请求闪烁。只有一种硬件受支持时只用这一种，两者都不支持时保留原有防睡和内屏纯黑功能。普通屏幕亮度调节不代表有标志灯。

本功能通过非公开的 CoreBrightness 和 MultitouchSupport 接口实现。参考 [LogoLight 的合盖调光说明](https://github.com/Ark0N/LogoLight/blob/cb3dadc337aab4537ec2cee4d2560c08b8ed422e/docs/corebrightnessd.md#the-lid)，点亮时临时切换亮度服务收到的合盖信号，立即向键盘和显示器传回真实状态。键盘背光或外屏色温可能短暂变化。进入常亮后，提醒计时器停止，不再轮询或补亮。系统升级可能影响兼容性，强制退出后可开盖让系统重新接管。灯灭不能作为电脑已经休眠的依据。

## 安装和升级

从[正式版页面](https://github.com/homekevin001/BLEUnlock/releases/latest)下载应用 ZIP、Power 服务 PKG 和 SHA256SUMS.txt，或按下文自行构建。应用和服务通过签名哈希配对，请使用同一次构建的文件。以下为上一版 1.14.0 的回退包，不含合盖提醒。

- [应用 ZIP](https://github.com/homekevin001/BLEUnlock/releases/download/v1.14.0/BLEUnlock-Awake-1.14.0.zip)
- [Power 服务 PKG](https://github.com/homekevin001/BLEUnlock/releases/download/v1.14.0/BLEUnlock-Awake-Power-1.14.0.pkg)
- [SHA-256 校验文件](https://github.com/homekevin001/BLEUnlock/releases/download/v1.14.0/SHA256SUMS.txt)

1. 在三个文件所在的目录执行 `shasum -a 256 -c SHA256SUMS.txt`，确认两个包均通过。应用为本地临时签名，PKG 没有开发者证书签名，两者均未经 Apple 公证。macOS 可能拦截下载的文件。也可按下文从源码构建。
2. 结束旧版药片会话，确认恢复睡眠后退出旧版。关闭其他全局防睡功能。
3. 先安装 Power PKG，在 macOS 安装器中完成管理员认证。应用不接收管理员密码。再解压 ZIP，将应用放入“应用程序”文件夹，替换旧版后启动。升级保留设置和钥匙串路径，系统可能要求重新授权。
4. 单击蓝牙图标，确认出现药片。再次单击恢复蓝牙监测。想使用苹果菜单中的“睡眠”时，请先结束药片。重启后不会自动开启药片。
5. 如果升级后靠近只能亮屏，请在“隐私与安全性 → 辅助功能”移除旧条目，重新添加“应用程序”中的 BLEUnlock Awake 并开启。已保存的密码可能需要在系统钥匙串弹窗中重新授权。

### 卸载电源服务或退回旧版

结束药片，确认 `pmset -g` 中的 `SleepDisabled` 已恢复，再退出应用。下载或从源码目录打开[卸载脚本](https://github.com/homekevin001/BLEUnlock/blob/v1.14.0/uninstall-power-service.sh)，检查内容后在脚本所在目录执行 `sudo /bin/sh ./uninstall-power-service.sh`。脚本只移除配套服务和启动项，有未恢复的标记时会拒绝卸载。随后可移除应用或换回 1.13.1。

### 设计和验证

普通的 [显示器防息屏请求](https://github.com/apple-oss-distributions/IOKitUser/blob/323ead896d04424f87184d8f6ff0cce811aab106/pwr_mgt.subproj/IOPMLib.h#L295-L314) 不能覆盖合盖。系统服务调用 `pmset -a disablesleep`，这是 [不区分电源的全机偏好](https://github.com/apple-oss-distributions/PowerManagement/blob/d415e45501842834a280930c3eed9186544a67f0/pmset/pmset.m#L5105-L5109)。此开关会持久化，且不属于有稳定兼容承诺的公开应用接口。若启用前已有其他工具关闭睡眠，本应用拒绝接管。运行时不要再开启其他同类工具，多个程序对同一布尔值的写入无法区分归属。

服务只接受前台用户启动的配对应用。在写入前先记录恢复标记，核对内核和 macOS 偏好服务中的状态，恢复后才删除标记。读取与 [pmset 相同的系统偏好](https://github.com/apple-oss-distributions/IOKitUser/blob/323ead896d04424f87184d8f6ff0cce811aab106/pwr_mgt.subproj/IOPMEnergyPrefs.c#L1604-L1618)，避免把延迟写入的 plist 文件当作实时状态。正常使用只在开始和结束写入。防睡失败时，原因显示在菜单和图标提示中，不会弹窗阻塞下一次单击。客户端每 25 秒确认存活，服务在会话或恢复期间每 10 秒检查保护条件，超过 90 秒未续期就尝试恢复。服务异常退出由 launchd 重启，开机也会检查上次遗留的标记。若服务被系统禁用或电源设置无法写入，仍可能需要手动恢复。

合盖时的纯黑画面只用于减少内屏发光。显示会话仍在运行，面板没有被要求断电。OLED 屏可通过纯黑画面熄灭对应像素，其他屏幕可能仍有背光。屏幕共享或远程桌面如果采集这块屏幕，也可能看到黑画面。外接屏、镜像屏和锁屏界面不加遮盖。开盖、结束会话或锁屏时会移除黑色窗口。

应用不写亮度、屏保或密码等待时间，也不会在药片模式下替用户解锁。系统自行锁屏或手动锁屏后仍需正常解锁。

在一台使用 PROLED XDR 内屏的 MacBook Pro 上，1.14.0 的最终候选版已分别完成电池和接电合盖测试，均未连接外接屏。合盖期间边缝无可见光，后台采样连续，开盖直接回到桌面。此结果仅覆盖测试机和当时的配置。其他屏幕、外接显示器和系统策略可能影响结果。

## 蓝牙设置

1. 退出原版并关闭其开机启动，避免两个应用同时管理锁屏。解压后把 `BLEUnlock Awake.app` 放入“应用程序”文件夹，打开后允许使用蓝牙。
2. 右键点图标检查设备和信号。首次启动会读取原版的设备选择、延迟、距离等偏好。两版独立保存设置，不复制钥匙串内容、事件脚本或系统权限。若无法检测设备，请重新选择。
3. 需要自动解锁时，在“系统设置 → 隐私与安全性 → 辅助功能”中允许新版，并在菜单中选择“设置自动解锁密码…”。只在本机应用窗口输入 Mac 登录密码。只用常亮或自动锁屏可以跳过密码设置。
4. 通过“开机启动”设置登录后是否运行。需要切回原版时，先在新版关闭开机启动并退出，再启动原版。

### 安全和兼容性

- 蓝牙信号强度只反映设备的大致距离，可能受遮挡、干扰等影响，无法验证使用者身份。设备留在电脑旁时，其他人也可能获得访问权限。敏感场合请停用自动解锁并手动锁屏。
- 自动解锁沿用上游的钥匙串和辅助功能机制。部分系统版本可能限制锁屏登录窗口的自动输入。系统启动、FileVault 解密等场景仍需本人登录。
- 常亮会增加耗电，手动锁屏、系统屏保和其他安全策略优先。
- 支持 macOS 13 及以上，通用包包含 Apple Silicon 和 Intel。发布包采用本地 ad hoc 签名，未经 Apple 公证，下载的应用可能被 Gatekeeper 拦截。建议在本机构建并核对源码。系统更新或签名变化后可能需要重新授权。没有后台自动下载更新的功能。

## 构建与测试

在安装了 Swift 5.7 或更新版、macOS 13 或更新版 SDK 和 Python 3.9+ 的 Mac 上，从仓库根目录运行以下命令。发布包使用 Apple Command Line Tools 构建。

```sh
./build.py test
./build.py package
cd build
shasum -a 256 -c BLEUnlock-Awake-*.zip.sha256 BLEUnlock-Awake-Power-*.pkg.sha256
```

在有图形桌面的 Mac 上还可从仓库根目录运行 `./build.py smoke`。它验证菜单、真实亮屏请求、XPC 身份校验和连接断开恢复。全机设置使用内存模拟，测试不会安装服务、锁屏、扫描蓝牙或读取密码。

本机长期使用可在钥匙串中保留一张自己的代码签名证书，每次使用 `./build.py package --sign-local <证书的40位十六进制指纹>`。默认构建仍使用临时签名。固定签名版的[应用身份](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)由应用标识和签名证书共同确定，首次切换可能需要重新授权。证书和私钥无需上传。服务仍然只接受与本次构建配对的应用，升级时请同时更换配套服务。不要混用本机签名版与临时签名版。

构建脚本从源码编译可执行文件。图标、资源目录和两个界面文件取自校验过的原版资源。本机没有可复用的资源时会下载固定版本的上游发布包，核验整个 ZIP 和每个所用资源的 SHA-256 后再使用。包内不包含上游可执行文件或旧的启动助手。

## English

Version 1.15.0 adds a reminder on compatible Apple silicon laptops running macOS 27. Closing the lid during an active, unlocked session flashes the Apple logo three times with synchronized trackpad taps, then leaves the logo lit under automatic brightness. Each channel degrades independently. The reminder uses private APIs, may briefly affect keyboard lighting or external display color, and stops on reopening, locking or ending the session. A dark logo does not prove the computer is asleep.

BLEUnlock Awake 1.14.0 adds a closed-lid session. Use it on a hard, well-ventilated surface. Never run the Mac in a bag. Download the matching ZIP, Power PKG and SHA256SUMS.txt from [the release](https://github.com/homekevin001/BLEUnlock/releases/tag/v1.14.0). Verify both files, end the previous session and quit the old app. Install the Power package before replacing and opening the app. Click once to pause Bluetooth and keep working on AC or battery. The tablet appears only after the system confirms the request. The display stays awake while open and unlocked. While closed, a black window covers the active, non-mirrored built-in screen. The display session stays awake. Remote viewers capturing that display may also see black. Reopening the lid, locking or ending the session removes the window. The desktop may remain unlocked. Lock manually before leaving the Mac. Click again to restore normal sleep and proximity monitoring.

This uses a global, persistent macOS setting. A narrowly scoped launch daemon checks the paired client, battery and thermal state, restores on disconnect, and checks for unfinished cleanup at boot. Stop the session before using manual sleep or uninstalling. The app is ad hoc signed and the installer is unsigned. Neither is notarized. Version 1.13.1 remains available for users who only need to keep the display awake with the lid open.

## License and credits

[MIT](LICENSE) · Original work © 2019–2022 Takeshi Sone and [contributors](https://github.com/ts1/BLEUnlock#credits). The menu icons are based on Material Design icons by Google LLC under [Apache 2.0](LICENSE-APACHE). See [NOTICE](NOTICE).
