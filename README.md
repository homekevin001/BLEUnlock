# BLEUnlock Awake

[下载 macOS 版](https://github.com/homekevin001/BLEUnlock/releases/latest) · [上游项目](https://github.com/ts1/BLEUnlock) · [原版选项说明](https://github.com/ts1/BLEUnlock#options)

BLEUnlock Awake 是基于 [BLEUnlock 1.12.2](https://github.com/ts1/BLEUnlock/releases/tag/1.12.2) 的独立分支，保留原有菜单栏图标和蓝牙距离判断。需要临时常亮时，点一下图标就行。

| 操作 | 结果 |
| --- | --- |
| 左键单击 | 图标切换为带竖槽的圆形药片，暂停蓝牙监测、自动锁屏、靠近唤醒和自动解锁，保持屏幕常亮 |
| 再单击 | 结束常亮，重新监测原设备。收到新的近距离信号后才允许自动解锁 |
| 右键或按住 Control 单击 | 打开设备、距离、锁定延迟、登录启动等原有选项，菜单里也可以切换常亮 |

**圆形药片图标表示离开时不会自动锁屏。** 常亮没有倒计时。手动锁屏、显示器或系统睡眠、切换用户、进入屏保和退出应用都会结束这次常亮。重新启动默认监测。常亮期间仍可手动锁屏，合盖和系统强制执行的安全策略仍然有效。

## 首次使用

1. 退出原版并关闭其开机启动，避免两个应用同时管理锁屏。解压后把 `BLEUnlock Awake.app` 放入“应用程序”文件夹，打开后允许使用蓝牙。
2. 右键点图标检查设备和信号。首次启动会读取原版的设备选择、延迟、距离等偏好。两版独立保存设置，不复制钥匙串内容、事件脚本或系统权限。若无法检测设备，请重新选择。
3. 需要自动解锁时，在“系统设置 → 隐私与安全性 → 辅助功能”中允许新版，并在菜单中选择“设置自动解锁密码…”。只在本机应用窗口输入 Mac 登录密码。只用常亮或自动锁屏可以跳过密码设置。
4. 通过“开机启动”设置登录后是否运行。需要切回原版时，先在新版关闭开机启动并退出，再启动原版。

### 安全和兼容性

- 蓝牙信号强度只反映设备的大致距离，可能受遮挡、干扰等影响，无法验证使用者身份。设备留在电脑旁时，其他人也可能获得访问权限。敏感场合请停用自动解锁并手动锁屏。
- 自动解锁沿用上游的钥匙串和辅助功能机制。部分系统版本可能限制锁屏登录窗口的自动输入。系统启动、FileVault 解密等场景仍需本人登录。
- 常亮通过 IOKit 临时请求阻止空闲息屏和睡眠，在会话中定期更新用户活动。无需运行其他常亮工具，不更改系统电源偏好。长时间使用会增加耗电。
- 支持 macOS 13 及以上，通用包包含 Apple Silicon 和 Intel。发布包采用本地 ad hoc 签名，未经 Apple 公证，下载的应用可能被 Gatekeeper 拦截。建议在本机构建并核对源码。系统更新或签名变化后可能需要重新授权。没有后台自动下载更新的功能。

## 构建与测试

在安装了 Swift 5.7 或更新版、macOS 13 或更新版 SDK 和 Python 3.9+ 的 Mac 上，从仓库根目录运行以下命令。发布包使用 Apple Command Line Tools 构建。

```sh
./build.py test
./build.py package
cd build
shasum -a 256 -c BLEUnlock-Awake-*.zip.sha256
```

在有图形桌面的 Mac 上还可从仓库根目录运行 `./build.py smoke`。它使用独立的测试进程验证菜单、真实的电源请求、续期和释放，不启动蓝牙扫描，不读取密码，也不会真的锁屏。

构建脚本从源码编译可执行文件。图标、资源目录和两个界面文件取自校验过的原版资源。没有安装原版时会下载固定版本的上游发布包，核验整个 ZIP 和每个所用资源的 SHA-256 后再使用。包内不包含上游可执行文件或旧的启动助手。

## English

An independent fork of BLEUnlock for macOS. Click the menu bar icon to pause proximity actions and keep the display awake indefinitely. A round tablet with a vertical groove replaces the Bluetooth icon. Click again to end the session and resume monitoring. Right-click or Control-click for settings. Locking the screen or sleeping ends the session.

Quit the original app before running this version. Grant Bluetooth access and check your device selection. Automatic unlocking is optional and requires Accessibility access and a new Keychain entry entered locally in the app. Proximity alone cannot establish identity. While the tablet icon is visible, walking away will **not** lock the Mac. The universal download is ad hoc signed and has not been notarized. To build locally with Command Line Tools, run `./build.py test` followed by `./build.py package`.

## License and credits

[MIT](LICENSE) · Original work © 2019–2022 Takeshi Sone and [contributors](https://github.com/ts1/BLEUnlock#credits). The menu icons are based on Material Design icons by Google LLC under [Apache 2.0](LICENSE-APACHE). See [NOTICE](NOTICE).
