# Talic 应用更新

[下载版](https://github.com/lineknit/talic/releases/latest)使用 GitHub Releases 检查更新。只有显式指定 `--notarize` 才会把安装包交给 Apple 公证。打包脚本不会创建 Git 标签或发布到 GitHub。

## 面板交互

打开历史时异步检查。欢迎页、设置、放大预览中均没有更新入口。未发现更新、检查失败或清单无效时，主面板也不为图标留空。

| 位置和外观 | 操作 |
| --- | --- |
| 面板右上方的向下箭头 | 悬停显示版本和大小。点击开始下载 |
| 带停止方块的进度环 | 悬停可读百分比。点击取消，收起面板则继续下载 |
| 回转箭头 | 更新已校验并保存。点击后才重启并更新，可离线完成 |
| 已发现更新但操作未完成 | 悬停查看原因，点击重试 |

没有弹出式提醒。若下载在两次按下鼠标之间就完成，双击中的第二下会被忽略，避免直接触发重启。

## 数据来源

- 默认开发构建只检查应用旁边的 `Updates/latest.json`，打开历史时最多每分钟查一次。开发缓存放在旁边的 `.talic-cache`。没有本地包时保持安静。
- 下载版使用 [latest.json](https://github.com/lineknit/talic/releases/latest/download/latest.json) 和打包时固定的更新公钥。自定义开发构建可以用 `TALIC_UPDATE_FEED` 和 `TALIC_UPDATE_PUBLIC_KEY` 指定相应的 HTTPS 清单地址及 Base64 公钥。配置后每次运行期间只在打开历史时按需检查，自动检查间隔至少六小时。重试由用户触发。
- 网络传输使用独立的临时会话。只请求清单和同目录下的压缩包。通用发布包以版本号命名，例如 `Talic-0.2.0.zip`。无版本的通用开发包和单架构测试包沿用旧命名规则。README 的[下载入口](https://github.com/lineknit/talic/releases/download/v0.2.0/Talic-0.2.0.dmg)指向同一版本的 DMG。请求不附带历史、查询内容、来源应用列表或账号凭据。服务端仍会看到正常网络连接信息。
- `CFBundleVersion` 是递增的内部构建号。开发构建没有设置 `CFBundleShortVersionString`。0.1.0 的构建号是 1，0.1.1 的构建号是 2，0.2.0 的构建号是 3。

## 校验和替换

1. 用 [CryptoKit 的验签接口](https://developer.apple.com/documentation/cryptokit/curve25519/signing/publickey)核验 Ed25519 签名。被签名的内容是以排序键编码的清单，包含应用标识、架构、构建号、可选版本号、长度和 ZIP 的 SHA-256。清单上限 16 KiB，压缩包上限 32 MiB。拒绝构建号相同或更低的包。
2. 收到完整内容后先核对长度与摘要，再解压到本次专用目录。用 [macOS 代码签名校验](https://developer.apple.com/documentation/security/secstaticcodecheckvalidity(_:_:_:)) 检查应用，并核对可执行文件、架构、系统要求、标识、构建号和更新公钥。只有通过的包才写入待安装缓存。
3. 点击重启后，安装进程重新读取并校验缓存，在目标所在卷准备新应用。安装位置由自身应用包决定。主进程等收到准备完成的确认后才结束记录和退出，退出时等待历史队列提交。
4. 父进程退出后，等待 AppKit 刷新实例列表，最多两秒。确认没有实例在使用目标应用且文件标识未变，再通过同卷原子交换保留原应用副本，并用系统启动接口打开新应用。若新应用未能启动或刚启动就退出，安装进程会尝试恢复原包并重新打开。若新进程仍在启动或安装位置被另一操作改动，会保留副本，不强行结束其他进程。回滚作用于应用包，不能撤销数据库更改。

## 本机验证

`make test` 通过本地 URLProtocol 提供固定网络响应，验证缺网、错误清单、截断、取消、重试、缓存改动、按需显示和实际进度环绘制。它不连接公开服务器。

`make test-update` 在临时目录创建不同应用标识、独立测试密钥和两份签名样本。实测进程退出、应用替换、重新启动、离线恢复、缓存损坏、应用签名损坏、系统不兼容和启动失败回滚。测试结束时清理这些副本，不启动正式数据目录中的任何组件。

`scripts/update-tool/main.swift` 只提供本地密钥生成、更新配置校验和本地签名。默认构建的临时开发私钥位于被 Git 排除的 `.build/development.key`，不进入应用包。清理该文件会使新生成的开发公钥发生变化。开发密钥仅用于本机验证，不能作为对外发布的信任凭据。

## 下载版

使用 Swift 6 和 macOS 15 或更新的 SDK 编译 arm64 和 x86_64，最低运行系统为 macOS 13。默认使用 `xcrun --show-sdk-path`，可用 `TALIC_SDKROOT` 指定。产物放在 `.build/release/<版本号>/`，已有目录不会被覆盖。

### 签名和公证

开发包继续使用 `talic.signingIdentity`。在发布机器上用 `security find-identity -v -p codesigning` 找到 **Developer ID Application** 的指纹。公证使用 [App Store Connect 团队密钥](https://developer.apple.com/documentation/appstoreconnectapi/creating-api-keys-for-app-store-connect-api)。到「用户和访问 → 集成」获取 Issuer ID、密钥 ID 和对应的 `.p8` 文件。私钥只能下载一次，请放在仓库外妥善保管。

```sh
git config --local talic.releaseIdentity "<证书指纹>"
git config --local talic.notaryProfile Talic-Notary
xcrun notarytool store-credentials Talic-Notary \
  --key "<私钥文件路径>" --key-id "<密钥 ID>" --issuer "<Issuer ID>"
```

`notarytool` 验证密钥后将它存入登录钥匙串。Git 本地配置只保存证书指纹和钥匙串配置名。环境变量 `TALIC_RELEASE_IDENTITY` 和 `TALIC_NOTARY_PROFILE` 分别优先于对应的 Git 配置。

运行 `scripts/package-release.sh --notarize <版本号> <构建号>`。脚本为应用启用强化运行时，给应用和 DMG 签名并加上安全时间戳，只提交包含应用的 DMG。Apple [同时为磁盘映像和其中的应用签发票据](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow/)。通过公证后，脚本分别为 DMG 和更新用的应用附上票据，通过 Gatekeeper 检查后再生成 ZIP 和签名清单，并解压 ZIP 复查票据。

如果收到公证编号后断网或中断，运行 `scripts/package-release.sh --resume <公证工作目录>`。用脚本退出时打印的目录即可。它会接着查询原来的申请，沿用同一份应用和 DMG，不会再次上传。

省略 `--notarize` 可在本机试打包，不向 Apple 提交公证。这种包仅供本机验证。应用内更新仍需要原来的更新私钥。

### 更新文件

- 更新清单使用独立的 Ed25519 密钥。发布私钥留在签名机器上，文件权限为 0600。用 `TALIC_RELEASE_UPDATE_KEY` 指定密钥路径。备份私钥时使用加密存储。公钥记录在 `resources/UpdatePublicKey.txt`，不一致时打包会停止。已发布的客户端只接受原公钥签署的清单。
- 打包机通过 `DMGBUILD` 指定 dmgbuild 可执行文件，也可使用 PATH 中的 dmgbuild 或 uvx。当前验证版本为 dmgbuild 2.0.0。该依赖只用于制作 DMG。脚本先给通用应用签名，从这同一份应用生成手动安装用的 `Talic-<版本号>.dmg` 和更新用的 `Talic-<版本号>.zip`。挂载磁盘映像后核对文件、签名和 Applications 链接，把各个包和 `latest.json` 的摘要写进 `Talic-<版本号>-sha256.txt`。
- 首次发布的 0.1.0 只在发现更高构建号时请求固定的 `Talic.zip`。后续构建还会生成指向同一份 ZIP 的 `Talic.zip` 硬链接，发布时一并上传，供 0.1.0 用户升级。更新清单始终使用 `latest.json`，发布页的显示名用 `Talic-<版本号>-latest.json`。
- 发布时同步更新两份 README 和发布说明的链接，统一使用 `releases/download/v<版本号>/Talic-<版本号>.dmg`。下载按钮的文案不显示版本。
- 校验器以较早的构建号执行更新器的验签、解包与应用检查。它同时核对当前版本不会重复更新。可用 `.build/VerifyRelease <下载目录> <版本号> <构建号> https://github.com/lineknit/talic/releases/latest/download/latest.json` 复核下载结果。
- 从 0.1.1 起，发布标签对应完整源码。0.1.0 的标签保留了当时的说明文档和配图。自行分发构建时，请同时更换更新地址、签名密钥和公钥。
