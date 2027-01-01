# Developing Talic

[English](#english) · [中文](#中文) · [README](../README.md)

## English

Install Xcode or the Xcode Command Line Tools with the macOS 14 SDK or later. To build with in-image translation, use Swift 6 and the macOS 15 SDK or later.

```sh
git clone https://github.com/lineknit/talic.git
cd talic
make
```

Quit any installed copy before opening `.build/development/Talic.app`. Both builds use the same local history and preferences.

Talic runs on macOS 13 or later. Builds made with the macOS 14 SDK use the system Translate popover for images. The build scripts use `swiftc`, `iconutil` and `codesign`. They leave the app in the build directory. The [release build](updates.md) produces a disk image for manual installation and a ZIP for the updater.

When a local toolchain is present in `.build/CommandLineTools`, `make` and the release script use it unless you set `DEVELOPER_DIR`. This affects only the build. To run scripts directly with this toolchain, set `DEVELOPER_DIR="$PWD/.build/CommandLineTools"` for that command.

### Signing local builds

macOS ties Accessibility access to the app’s [code identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). With ad hoc signing, changing the executable can invalidate an earlier grant even if System Settings still shows the switch as on.

If you have a signing identity, use the same one for each build. You can set it for just this checkout.

```sh
security find-identity -v -p codesigning
git config --local talic.signingIdentity "<certificate fingerprint>"
make
```

`TALIC_SIGN_IDENTITY` overrides this setting for a single build. Without either setting, the build uses ad hoc signing. The build never creates a certificate or changes system trust settings. Keep signing keys out of Git. A local development signature does not provide Apple notarization.

If Quick Paste stops working after a change of signing identity, remove the old Talic entry from **System Settings → Privacy & Security → Accessibility**, add the copy you’re using and allow it. Check **Talic → Settings → General** for **Allowed**.

### Finding your way around

- [App.swift](../src/app/App.swift) owns the menu bar item, shortcut and window lifecycle.
- [Pasteboard.swift](../src/clipboard/Pasteboard.swift) reads and writes the clipboard. [Actions.swift](../src/panel/Actions.swift) coordinates pasting into the original app.
- [History.swift](../src/clipboard/History.swift) handles SQLite and retention. [SearchText.swift](../src/clipboard/SearchText.swift) builds the search index.
- [BrowserView.swift](../src/panel/BrowserView.swift), [HistoryList.swift](../src/panel/HistoryList.swift) and [Preview.swift](../src/panel/Preview.swift) draw the panel.
- [Screenshots.swift](../src/screenshots/Screenshots.swift) manages capture, cancellation and export. [ShotSource.swift](../src/screenshots/ShotSource.swift) uses ScreenCaptureKit for capture and Vision for text and QR codes. [ShotStrip.swift](../src/screenshots/ShotStrip.swift) tracks the page as you scroll up or down and adds new content at either end.
- [ShotCanvas.swift](../src/screenshots/ShotCanvas.swift) handles selection and markup. [ShotImage.swift](../src/screenshots/ShotImage.swift) renders at the original pixel size. [ShotExtras.swift](../src/screenshots/ShotExtras.swift) handles pinned images and the system Translate command.
- [English](../resources/en.lproj) and [Simplified Chinese](../resources/zh-Hans.lproj) use the same keys. Keep format placeholders in the same order.

Press ⌘' (Command + apostrophe) to include the clipboard panel, open menus or a translation in a screenshot. Click the camera to hide the panel and capture what's behind it. Change the shortcut in **Settings → Screenshots** or press Delete while recording a shortcut to disable it.

Click the highlighted window or drag to select an area. Space moves the toolbar. Before you select anything, press C to copy the color under the pointer as HEX or ⇧C for RGB.

Choose **T** on the toolbar or press X. Drag a box and start typing. Drag a handle to resize the box or its border to move it. Pick a font size from the toolbar or press ⌘− or ⌘+ while typing. ⇧Return adds a line and Return finishes editing. With **T** selected, click existing text to edit it again.

Use the eyedropper (I) to pick a color for the next annotation. With the eyedropper active, C and ⇧C copy the color without closing the screenshot.

After a scrolling capture, scroll or drag to read the image. Pinch or press ⌘+ and ⌘− to zoom. ⌘0 switches between the whole image and your previous view. ⌘1 restores actual size. Zooming leaves the selection and export size unchanged.

Double-click the selection or press Return to copy. Hover over a markup tool to see its shortcut. Press M to pixelate, then M again to move the selection. T reads text, G translates, P pins, and ⌘S saves a PNG. Existing images can be edited from history without Screen Recording access. On macOS 15 or later, G places translated text directly in the selection. Space switches between the original and translated images. Return, ⌘S and P use the image on screen. The two-sheet icon copies only the translated text.

[ImageText.swift](../src/translation/ImageText.swift) groups OCR lines. [TranslationEngine.swift](../src/translation/TranslationEngine.swift) uses Apple’s on-device [TranslationSession](https://developer.apple.com/documentation/translation/translationsession) to translate the groups. [ImageTypesetter.swift](../src/translation/ImageTypesetter.swift) fits the results to the original image. The system may prompt to download languages on first use. Translation from a text history entry and translation on macOS 13 or 14 use the standard macOS Translate popover.

### Pasting multiple clips

Command-click a text clip or right-click it and choose **Select Multiple**. Click more clips in the order you want to paste them. Click a numbered clip again to remove it. You can keep searching while you select.

Press Return to paste or ⌘C to copy. Talic joins the text with line breaks by default. Choose **Space** or **Comma** in the selection bar to change the separator. The preview shows the combined text. Press Esc to cancel.

### Screen recording

Choose **Record** from the capture toolbar, or press V before adding annotations to keep the current selection. Pick an area, a window, or the entire screen. System audio and the microphone start off. Click **Record** or press Return, then use the floating controls to pause, resume, or stop. The capture shortcut also stops a recording.

[ScreenRecorder.swift](../src/recording/ScreenRecorder.swift) closes the screen stream and microphone while paused. [RecordingWriter.swift](../src/recording/RecordingWriter.swift) writes H.264 at up to 30 fps and [RecordingAudio.swift](../src/recording/RecordingAudio.swift) combines selected sources into one AAC track. Stopping opens a Save dialog for the MP4. The clipboard stays unchanged.

### Translate a selection

Press the clipboard shortcut (⌘; by default) with text selected to translate it. Without a selection, the shortcut opens history. The menu bar icon always opens history. Choosing the clipboard icon in the translation panel lets you paste over a selection.

[SelectedText.swift](../src/translation/SelectedText.swift) queries the focused application’s Accessibility selection on demand. It never sends ⌘C. When there’s no permission, the app is excluded, or the read takes more than 150 ms, Talic opens history. [SelectionTranslation.swift](../src/translation/SelectionTranslation.swift) places the result near the selection or pointer without taking keyboard focus. Press the shortcut again to dismiss it. Only the copy button writes the translation to the clipboard.

### Checks

| Command | What it exercises |
| --- | --- |
| `make test` | History, search, shortcuts, UI and permissions with isolated data |
| `make verify` | Both languages, screenshots, benchmarks, app signing, archive integrity and six update scenarios |
| `make test-paste` | Read a selection from a temporary app, check focus, then paste. It briefly takes focus and uses a separate clipboard. The authorized part is skipped if the test host lacks Accessibility access |
| `make test-recording` | Requires screen access for the test host. Records only a synthetic window with audio off, pauses, resumes, decodes the MP4 and checks its frames |
| `make scroll` | Continuous scrolling with up to 10,000 synthetic clips |
| `make capacity` | Search with nearly 512 MiB of text |
| `make idle` | Background CPU and memory use over about 53 seconds |

To review English screenshots without changing your Mac’s language, run `./scripts/check.sh -AppleLanguages '(en)' --screens`. Look in `.build/checks/images-en/`. For Chinese, use `'(zh-Hans)'` and `.build/checks/images/`.

## 中文

安装带有 macOS 14 或更高版本 SDK 的 Xcode 或 Xcode 命令行工具。要启用图内翻译，请使用 Swift 6 和 macOS 15 或更高版本的 SDK。

```sh
git clone https://github.com/lineknit/talic.git
cd talic
make
```

打开 `.build/development/Talic.app` 前先退出已安装的 Talic。两份应用共用本机历史和设置。

Talic 支持 macOS 13 及以上系统。用 macOS 14 SDK 编译时，图片翻译回退到系统文字翻译浮窗。构建脚本只负责本地编译、打包和签名。日常开发不需要 dmgbuild。[下载版](updates.md)提供手动安装用的 DMG，应用内更新使用 ZIP。

本仓库可把命令行工具单独放在 `.build/CommandLineTools`。`make` 和发布脚本会优先使用显式指定的 `DEVELOPER_DIR`，其次使用项目里的工具，最后使用系统默认工具。直接运行其他脚本时，在命令前加 `DEVELOPER_DIR="$PWD/.build/CommandLineTools"` 即可使用项目工具。

### 本机签名

macOS 会用应用的[代码签名身份](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)识别授权对象。使用临时签名时，重新编译可能导致上次的辅助功能授权失效，即使系统里的开关仍然开着。

如果已有开发证书，可以按上方命令把证书指纹写入本仓库的 Git 本地配置。单次构建也可以设置 `TALIC_SIGN_IDENTITY`，它的优先级更高。两者都未设置时使用临时签名。脚本不会创建证书或更改系统信任设置。开发签名仅用于本机，私钥不要提交进 Git。

换签名后无法直接粘贴时，在「系统设置 → 隐私与安全性 → 辅助功能」移除旧条目，重新添加正在使用的 Talic 并打开开关。回到 Talic 的「设置 → 通用」确认显示「已授权」。

### 改代码和测试

- 菜单栏和窗口入口在 [App.swift](../src/app/App.swift)。读取剪贴板和向原应用发送粘贴按键的逻辑在 [Pasteboard.swift](../src/clipboard/Pasteboard.swift) 和 [Actions.swift](../src/panel/Actions.swift)。
- 按住 ⌘ 点一条文字，或右键选「多选」。接着按粘贴顺序点选其他记录，可以边搜边选。再点一次取消选中。默认每条占一行，也可以改用空格或逗号分隔。按回车合并粘贴，⌘C 只复制，Esc 取消多选。
- 存储与清理见 [History.swift](../src/clipboard/History.swift)，拼音索引见 [SearchText.swift](../src/clipboard/SearchText.swift)。
- [Screenshots.swift](../src/screenshots/Screenshots.swift) 管理截图、取消和导出。[ShotSource.swift](../src/screenshots/ShotSource.swift) 用 ScreenCaptureKit 取帧，用 Vision 在本机识别文字和二维码。[ShotStrip.swift](../src/screenshots/ShotStrip.swift) 跟踪页面上下滚动的位置，只在长图两端补上新内容。
- [ShotCanvas.swift](../src/screenshots/ShotCanvas.swift) 处理框选和标注，[ShotImage.swift](../src/screenshots/ShotImage.swift) 按原图像素导出。[ShotExtras.swift](../src/screenshots/ShotExtras.swift) 包含贴图和系统翻译。
- 按 ⌘'（Command 加单引号）截图，打开的剪贴板面板、菜单和划词译文会留在画面里。点相机则先收起面板，方便截取后面的内容。在「设置 → 截图」可改键，录入时按 Delete 停用。
- 单击选中指针下的窗口，拖动框选区域。空格移动工具栏。选取前按 C 复制指针下的 HEX 色值，按 ⇧C 复制 RGB。
- 选中工具栏的 **T** 或按 X，拖出文本框，松手就能打字。拖控制点调整大小，拖边框移动位置。点工具栏里的数字选字号，输入时也可以按 ⌘− 或 ⌘+。⇧回车换行，回车确认。选中 **T** 时，点已有文字可以继续编辑。
- 点击滴管或按 I 取色，单击将颜色用于后续标注。取色时按 C 或 ⇧C 只复制色值，保留当前截图。
- 长截图完成后，滚动或拖动图片查看。双指捏合或按 ⌘+、⌘− 缩放。按 ⌘0 查看全图，再按一次回到刚才的位置。⌘1 恢复原始大小。缩放不改变选区和导出尺寸。
- 双击选区或按回车复制。将指针移到标注工具上可查看快捷键。按 M 启用马赛克，再按一次可移动选区。T 识别文字，G 翻译，P 贴图，⌘S 保存 PNG。右键处理历史图片无需屏幕录制权限。在 macOS 15 及以上系统，G 直接在选区内显示译文，空格切换原图与译图。回车、保存和贴图都使用当前所见的图片，双页图标可单独复制译文。
- [ImageText.swift](../src/translation/ImageText.swift) 识别文字位置并按段落分组。[TranslationEngine.swift](../src/translation/TranslationEngine.swift) 使用 Apple 的 [TranslationSession](https://developer.apple.com/documentation/translation/translationsession) 在设备上翻译，初次使用某种语言可能需要下载语言包。[ImageTypesetter.swift](../src/translation/ImageTypesetter.swift) 按原位置回填。文字历史记录的右键翻译和 macOS 13、14 上的翻译使用系统浮窗。
- 在截图工具栏点「录屏」，或在标注前按 V 沿用当前选区。支持选区、窗口和全屏。系统声音、麦克风默认关闭。点「开始录制」或按回车后，在控制条暂停、继续或停止。再按一次截图快捷键也可以停止。
- [ScreenRecorder.swift](../src/recording/ScreenRecorder.swift) 在暂停时关闭屏幕流和麦克风。[RecordingWriter.swift](../src/recording/RecordingWriter.swift) 写入最高 30 帧的 H.264 视频，[RecordingAudio.swift](../src/recording/RecordingAudio.swift) 将选中的音源合成一条 AAC 音轨。停止后选位置保存 MP4，不改动剪贴板。
- 界面文字放在[中文](../resources/zh-Hans.lproj)和[英文](../resources/en.lproj)资源目录。两份文件的键名和格式占位符顺序应当一致。
- 在其他应用选中文字后按剪贴板快捷键（默认 ⌘;）可划词翻译，再按一次收起。需要用历史内容替换选区时，点译文窗的剪贴板图标或菜单栏图标。
- [SelectedText.swift](../src/translation/SelectedText.swift) 只在按下快捷键时通过辅助功能读取选区，不发送 ⌘C。没有选区、权限不足、来源被忽略或 150 毫秒内没有结果时打开剪贴板。[SelectionTranslation.swift](../src/translation/SelectionTranslation.swift) 将译文放在选区或鼠标旁边，原应用保留焦点。只有点复制才写入译文。
- `make verify` 会检查两种语言、生成截图、验证签名和更新回滚。中文截图在 `.build/checks/images/`，英文截图在 `.build/checks/images-en/`。
- `make test-paste` 会短暂切换到专用接收程序，使用独立剪贴板验证划词、输入焦点和插入位置。测试宿主没有辅助功能权限时，会跳过需要授权的部分。
- `make test-recording` 需要测试宿主有屏幕录制权限，只录制测试用的纯色窗口，不收音。测试会在暂停时切换颜色，再解码视频检查画面和时长。
- 滚动、容量和空闲开销分别用 `make scroll`、`make capacity`、`make idle` 测量。更新与回滚测试见[更新机制](updates.md)。
