# OpenBean Private (iPhone)

[English](#english) | [中文说明](#中文说明)

---

## English

OpenBean Private is an independent, local-first iPhone fork of [imraywang/openbean](https://github.com/imraywang/openbean) (started from upstream commit `e75ec6ad892033388384e199fefda9be662174bf`). The privacy changes live directly in `App/`, `Sources/`, and `Tests/`, with `App/project.yml` as the single iPhone-only XcodeGen spec. The build fetches and verifies pinned offline speech models into `App/Models/` and produces an unsigned `OpenBean-Private.ipa`.

### What changes from upstream

- Uses independent bundle identifiers (`dev.openbean.privacy.ios`, `dev.openbean.privacy.ios.live-activity`, `dev.openbean.privacy.ios.process`) and the display name **OpenBean Private**.
- Bundles read-only offline models inside the app (`Models/sensevoice/model.int8.onnx`, `Models/sensevoice/tokens.txt`, `Models/vad/silero_vad.onnx`, `Models/speaker/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx`) with pinned revisions and SHA-256 checksums.
- Keeps Bluetooth LE foreground and background sync, audio playback, and background processing.
- Removes Wi-Fi hotspot entitlements, local network permission (`NSLocalNetworkUsageDescription`), and App Transport Security exceptions (`NSAppTransportSecurity`).
- Removes Cloud ASR, webhooks, background uploads, and runtime model downloads. The only network code left in the app is the manual text request described below.
- Keeps recordings by default. Upstream's Heart mode deletes synced files from the recorder and removes local audio after 7 days; here both are opt-in.
- Stores the recorder binding key in this iPhone's Keychain instead of a JSON file, and turns off the on-disk activity log.

### Repository layout

- `App/`, `Sources/`, `Tests/` — OpenBean Private source code and `App/project.yml` (the iPhone-only XcodeGen spec).
- `Privacy/pins.env` — pinned versions, URLs, and SHA-256 checksums for XcodeGen, `sherpa-onnx`, ONNX Runtime, and bundled offline models (plus `UPSTREAM_COMMIT` as a record of the starting upstream version).
- `Privacy/fetch-deps.sh` — downloads (or restores from `--cache-dir`) and SHA-256-verifies XcodeGen, static xcframeworks under `Vendor/`, and offline models under `App/Models/`.
- `Privacy/generate-project.sh` — verifies `App/Mobile/Resources/InfoPlist.xcstrings`, runs XcodeGen in `App/`, and asserts the generated `Info.plist` files and `project.pbxproj`.
- `Privacy/run-unit-tests.sh` & `Privacy/UnitTestPackage.swift` — runs `OpenBeanKit` and `OpenBeanLibrary` unit tests without needing the macOS `sherpa-onnx` library.
- `Privacy/CloudTests.swift` — standalone tests for `App/Mobile/ManualCloud.swift`.
- `Privacy/verify-ipa.sh` — inspects the built `OpenBean-Private.ipa` (executables, plists, localizations, unsigned/no-Wi-Fi checks, and bundled model SHA-256s).
- `Privacy/check-strings.py` — lists strings the compiled app shows without a Chinese translation.
- `Privacy/ui-shots.sh` — captures simulator UI screenshots across screen sizes (`375x667`, `402x874`, `440x956`), light and dark appearances, Chinese/English samples, and `accessibility-large` Dynamic Type using demo data (use `--list` to inspect the full scene plan without booting simulators, or `--batch <all|preview|402x874-rest|375x667|440x956>` to run or list a single-size batch; the Lock Screen Live Activity is not capturable via `simctl io screenshot`).
- `Privacy/verify-ui-shots-plan.py` — offline check verifying that the four CI screenshot batches are single-size, pairwise disjoint, cover the full `--list` plan row-for-row, and reject invalid CLI arguments.

### Local-first processing and optional manual HTTPS AI

- **Speech transcription runs on your iPhone.** SenseVoice-Small int8, Silero VAD, and 3D-Speaker CAM++ run offline from the bundled `Models/` directory. Live Captions uses Apple on-device Speech Recognition only when you open it.
- **Summaries and diary default to on-device processing.** On supported iPhones, Apple on-device Foundation Models generates summaries and daily entries locally.
- **Optional manual text-only HTTPS Chat Completions.** Open a transcribed recording and choose **Organize with My AI** to send its text to an OpenAI-compatible endpoint you enter, using its full URL (for example `https://api.example.com/v1/chat/completions`). You can edit or redact the text first, and every request needs your confirmation. It sends only that text, your instructions, and the model name. It never sends audio and never runs automatically.
- **No automatic uploads.** Recordings, transcripts, and notes are never uploaded in the background.

### Build in GitHub Actions

This workflow works in a private repository or a public fork without secrets, Apple IDs, or signing certificates.

1. Fork this repository on GitHub and keep `privacy-ios` as the default branch. GitHub only shows **Run workflow** for workflows on the default branch.
2. Open the **Actions** tab, enable workflows if GitHub asks, and select **Build OpenBean Private for iPhone**.
3. Select **Run workflow** to trigger a `workflow_dispatch` build on `macos-26` (inputs: `ipa` defaults to `true`, `screens` defaults to `false` for simulator UI screenshots).
4. Download the `OpenBean-Private` artifact (`OpenBean-Private.ipa`), and if `screens` was enabled, the four screenshot batch artifacts: `OpenBean-Private-UI-Shots-preview` (uploaded first for fast design review on `402x874`), `OpenBean-Private-UI-Shots-402x874-rest`, `OpenBean-Private-UI-Shots-375x667`, and `OpenBean-Private-UI-Shots-440x956`.
5. Sign and install `OpenBean-Private.ipa` on your iPhone with your own signing tool, such as Xcode, AltStore, SideStore, or Sideloadly.

The workflow builds directly from this repository: it always runs `Privacy/CloudTests.swift` and the `OpenBeanKit` and `OpenBeanLibrary` unit tests, caches pinned downloads keyed on `Privacy/pins.env` while re-verifying SHA-256 checksums for XcodeGen, `sherpa-onnx`, ONNX Runtime, and every model file on every run, generates and checks the Xcode project with `Privacy/generate-project.sh`, builds and verifies the unsigned IPA with `Privacy/verify-ipa.sh` (when `ipa` is true), and optionally builds once for the iOS Simulator, runs `Privacy/check-strings.py`, serially captures and uploads the four single-size screenshot batches via `Privacy/ui-shots.sh --batch ...` (uploading any produced PNGs even if a batch fails or times out), and fails the job if the Chinese string check or any batch is incomplete (when `screens` is true).

### Build locally on macOS

Requirements include macOS 26 with Xcode 26, `curl`, `unzip`, and `python3`. Run these commands from the root of this repository.

```bash
swiftc App/Mobile/ManualCloud.swift Privacy/CloudTests.swift -o /tmp/cloud-tests && /tmp/cloud-tests
bash Privacy/run-unit-tests.sh

bash Privacy/fetch-deps.sh --xcodegen-dir /tmp/xcodegen
bash Privacy/generate-project.sh /tmp/xcodegen/xcodegen/bin/xcodegen

xcodebuild -project App/OpenBean.xcodeproj -scheme OpenBeanMobile \
	-configuration Release -destination 'generic/platform=iOS' \
	-derivedDataPath /tmp/openbean-build \
	CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build

mkdir -p /tmp/openbean-pkg/Payload
ditto /tmp/openbean-build/Build/Products/Release-iphoneos/OpenBean.app /tmp/openbean-pkg/Payload/OpenBean.app
(cd /tmp/openbean-pkg && zip -qry "$OLDPWD/OpenBean-Private.ipa" Payload)
bash Privacy/verify-ipa.sh OpenBean-Private.ipa
```

To build for the iOS Simulator and capture demo UI screenshots:

```bash
xcodebuild -project App/OpenBean.xcodeproj -scheme OpenBeanMobile \
	-configuration Release -destination 'generic/platform=iOS Simulator' \
	-derivedDataPath /tmp/openbean-sim-build \
	ARCHS="$(uname -m)" CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=YES \
	CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM="" build

bash Privacy/ui-shots.sh /tmp/openbean-sim-build/Build/Products/Release-iphonesimulator/OpenBean.app /tmp/openbean-shots
```

### Backups and API key caveats

- **Local data and backups.** The app's data folder (recordings, transcripts, summaries, and voiceprints) is excluded from iCloud and computer backups. If you delete the app or lose the iPhone, that data is gone, so export anything you want to keep. App preferences, including the endpoint URL and model name, can still be part of a backup.
- **Re-signing changes container identity.** Sideloading with a different Apple Developer Team or bundle identifier creates a separate app container and Keychain access group. Local recordings and saved settings will not transfer automatically across different signing identities.
- **Optional API key handling.** If you enter an API key for manual HTTPS Chat Completions, iOS stores it in this device's Keychain, bound to the exact URL you entered. Use a strong device passcode, scope the key to the lowest permissions needed, and revoke it from your provider dashboard if your device is lost.

### Limitations

- Not yet tested on a physical iPhone and recorder. The build, automated tests, and IPA contents are verified; Bluetooth sync and on-device transcription in this variant are not. Keep the recorder's originals until you have checked your own setup.
- Requires an iPhone running iOS 26 or later. This variant does not include the macOS app, iPad layout, or MCP server.
- Syncs over Bluetooth LE only. Long recordings transfer slower than Wi-Fi (roughly twice real time).
- Distributed as an unsigned IPA. Free Apple Developer accounts require re-signing every 7 days.
- The recorder accepts one Bluetooth connection at a time. Quit OpenBean on Mac before connecting from iPhone.
- The IPA is about 200 MB (about 320 MB unpacked) because offline speech, VAD, and speaker models are bundled inside the app.
- On-device summaries require an iPhone with Apple Foundation Models available. Without it, summaries require manual export or an explicitly confirmed HTTPS Chat Completions request.
- Interoperability with the soundcore Work (D3200) recorder relies on an unofficial protocol. Vendor firmware updates may break compatibility.

### Credits and license

- Upstream project: [imraywang/openbean](https://github.com/imraywang/openbean) (Apache-2.0, Copyright 2026 The openbean authors).
- Adaptive BLE jitter buffer design in upstream `OpenBeanKit` is adapted from [forrestchang/beanmic](https://github.com/forrestchang/beanmic) (Apache-2.0).
- Pinned third-party dependencies fetched at build time: [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) (Apache-2.0), ONNX Runtime via [csukuangfj/onnxruntime-libs](https://github.com/csukuangfj/onnxruntime-libs) (MIT), [SenseVoice-Small](https://github.com/FunAudioLLM/SenseVoice) ([FunASR model license](https://github.com/modelscope/FunASR?tab=readme-ov-file#license)), [Silero VAD](https://github.com/snakers4/silero-vad) (MIT), 3D-Speaker CAM++ via [csukuangfj/speaker-embedding-models](https://huggingface.co/csukuangfj/speaker-embedding-models) (Apache-2.0), and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (MIT).
- Disclaimer: This project is independent and is not affiliated with, endorsed by, or sponsored by Anker Innovations. "soundcore" and "Anker" are trademarks of their respective owners and are used only to identify compatible hardware.

---

## 中文说明

OpenBean Private 是基于开源项目 [imraywang/openbean](https://github.com/imraywang/openbean)（起始自上游提交 `e75ec6ad892033388384e199fefda9be662174bf`）构建的独立本地优先 iPhone 分支。隐私改动直接维护在本仓库的 `App/`、`Sources/` 和 `Tests/` 中，仅使用 `App/project.yml` 作为 iPhone 专用 XcodeGen 配置；构建时将经校验的离线语音模型只读打包到 `App/Models/` 目录，并输出未签名的 `OpenBean-Private.ipa`。

### 相对上游的主要改动

- 使用独立标识符（`dev.openbean.privacy.ios`、`dev.openbean.privacy.ios.live-activity`、`dev.openbean.privacy.ios.process`）与本地化应用名 **OpenBean Private**。
- 将离线语音与声纹模型直接只读打包进应用（`Models/sensevoice/model.int8.onnx`、`Models/sensevoice/tokens.txt`、`Models/vad/silero_vad.onnx`、`Models/speaker/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx`），所有版本与 SHA-256 摘要均在下载使用前校验。
- 保留前台与后台蓝牙同步、音频播放和后台处理能力。
- 移除 Wi-Fi 热点权限（entitlements）、局域网访问权限（`NSLocalNetworkUsageDescription`）以及 ATS 例外配置（`NSAppTransportSecurity`）。
- 移除云端 ASR、Webhook、后台上传以及运行时下载模型。应用里仅剩的联网代码就是下文的手动文本请求。
- 默认保留录音。上游的心力模式会在同步后删除录音豆上的文件，并在 7 天后删除手机音频；本版本两项都需要你主动开启。
- 录音豆绑定密钥改存本机钥匙串，不再写入 JSON 文件；同时停用磁盘上的活动日志。

### 目录结构

- `App/`、`Sources/`、`Tests/`：OpenBean Private 源码与 iPhone 专用 `App/project.yml`。
- `Privacy/pins.env`：XcodeGen、`sherpa-onnx`、ONNX Runtime 和离线模型的锁定版本、下载地址与 SHA-256 摘要（`UPSTREAM_COMMIT` 仅作起始上游版本记录）。
- `Privacy/fetch-deps.sh`：下载（或从 `--cache-dir` 恢复）并校验 XcodeGen、`Vendor/` 下的静态 xcframework 以及 `App/Models/` 下的离线模型。
- `Privacy/generate-project.sh`：校验 `App/Mobile/Resources/InfoPlist.xcstrings`，在 `App/` 中运行 XcodeGen，并检查生成的 `Info.plist` 和 `project.pbxproj`。
- `Privacy/run-unit-tests.sh` 与 `Privacy/UnitTestPackage.swift`：在不依赖 macOS 版 `sherpa-onnx` 的情况下运行 `OpenBeanKit` 与 `OpenBeanLibrary` 单元测试。
- `Privacy/CloudTests.swift`：`App/Mobile/ManualCloud.swift` 的独立测试。
- `Privacy/verify-ipa.sh`：校验生成的 `OpenBean-Private.ipa`（可执行文件、plist、本地化、未签名与无 Wi-Fi 权限检查以及内置模型 SHA-256）。
- `Privacy/check-strings.py`：列出编译后的应用里还没有中文翻译的界面文字。
- `Privacy/ui-shots.sh`：使用演示数据在 iOS 模拟器上批量截取多尺寸（`375x667`、`402x874`、`440x956`）、浅深色、中英文示例和无障碍大字号界面截图（可用 `--list` 预览完整截图清单而不启动模拟器，也可用 `--batch <all|preview|402x874-rest|375x667|440x956>` 筛选单尺寸批次；锁屏实时活动无法通过 `simctl io screenshot` 截取）。
- `Privacy/verify-ui-shots-plan.py`：离线计划校验脚本，检查四个 CI 截图批次各自单一尺寸、彼此无交集、并集逐项等于完整 `--list`，并校验非法参数报错退出。

### 本地优先与可选手动 HTTPS 大模型

- **语音转写完全在 iPhone 本地完成。** SenseVoice-Small int8、Silero VAD 和 3D-Speaker CAM++ 直接从应用内置的 `Models/` 目录离线运行。实时字幕仅在你主动打开时调用 Apple 设备端语音识别。
- **摘要与日记默认使用本地能力。** 在支持的 iPhone 上默认调用 Apple 设备端 Foundation Models 在本地生成摘要和日记。
- **可选手动纯文本 HTTPS Chat Completions。** 打开一条已转写的录音，选择 **用我的 AI 整理**，即可把文字发到你填写的 OpenAI 兼容接口。地址要填完整，例如 `https://api.example.com/v1/chat/completions`。发送前可以删改文字，每次都要你确认。请求只包含这段文字、整理指令和模型名，不会上传音频，也不会自动触发。
- **无自动上传。** 录音、转写和笔记不会在后台自动发送到任何服务器。

### 使用 GitHub Actions 构建

工作流在私有仓库和公开 Fork 中均可直接运行，不需要任何密钥、Apple 账号或签名证书。

1. Fork 本仓库，并保持 `privacy-ios` 为默认分支。GitHub 只为默认分支上的工作流显示 **Run workflow**。
2. 进入仓库的 **Actions** 页面，如有提示请先启用工作流，再选择 **Build OpenBean Private for iPhone**。
3. 点击 **Run workflow** 手动触发 `macos-26` 构建（参数：`ipa` 默认为 `true`，`screens` 默认为 `false`，开启后会截取模拟器界面图）。
4. 构建完成后下载产物 `OpenBean-Private`（内含 `OpenBean-Private.ipa`）；如开启了 `screens`，按批次下载四份截图产物：`OpenBean-Private-UI-Shots-preview`（标准 `402x874` 关键预览图，最先上传供设计审核）、`OpenBean-Private-UI-Shots-402x874-rest`、`OpenBean-Private-UI-Shots-375x667` 和 `OpenBean-Private-UI-Shots-440x956`。
5. 使用你自己的签名工具（如 Xcode、AltStore、SideStore 或 Sideloadly）签名并安装到 iPhone。

工作流直接从本仓库源码构建：始终运行 `Privacy/CloudTests.swift` 及 `OpenBeanKit`、`OpenBeanLibrary` 单元测试；按 `Privacy/pins.env` 哈希缓存依赖下载，但在每次恢复后仍会重新校验 XcodeGen、`sherpa-onnx`、ONNX Runtime 和所有内置模型的 SHA-256；通过 `Privacy/generate-project.sh` 生成并检查 Xcode 工程；开启 `ipa` 时编译未签名 IPA 并由 `Privacy/verify-ipa.sh` 校验成品；开启 `screens` 时仅编译一次模拟器包，先执行 `Privacy/check-strings.py` 简中检查，再通过 `Privacy/ui-shots.sh --batch ...` 按单尺寸串行分四批截屏并逐批上传（即使某批失败或超时仍会上传已产出的 PNG 并继续后续批次），最后统一核验简中检查与全部批次，如有缺漏则准确标记任务失败。

### 在本地 macOS 构建

需要 macOS 26、Xcode 26、`curl`、`unzip` 和 `python3`。在本仓库根目录执行以下命令：

```bash
swiftc App/Mobile/ManualCloud.swift Privacy/CloudTests.swift -o /tmp/cloud-tests && /tmp/cloud-tests
bash Privacy/run-unit-tests.sh

bash Privacy/fetch-deps.sh --xcodegen-dir /tmp/xcodegen
bash Privacy/generate-project.sh /tmp/xcodegen/xcodegen/bin/xcodegen

xcodebuild -project App/OpenBean.xcodeproj -scheme OpenBeanMobile \
	-configuration Release -destination 'generic/platform=iOS' \
	-derivedDataPath /tmp/openbean-build \
	CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build

mkdir -p /tmp/openbean-pkg/Payload
ditto /tmp/openbean-build/Build/Products/Release-iphoneos/OpenBean.app /tmp/openbean-pkg/Payload/OpenBean.app
(cd /tmp/openbean-pkg && zip -qry "$OLDPWD/OpenBean-Private.ipa" Payload)
bash Privacy/verify-ipa.sh OpenBean-Private.ipa
```

如需本地编译模拟器版本并截取演示界面图：

```bash
xcodebuild -project App/OpenBean.xcodeproj -scheme OpenBeanMobile \
	-configuration Release -destination 'generic/platform=iOS Simulator' \
	-derivedDataPath /tmp/openbean-sim-build \
	ARCHS="$(uname -m)" CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=YES \
	CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM="" build

bash Privacy/ui-shots.sh /tmp/openbean-sim-build/Build/Products/Release-iphonesimulator/OpenBean.app /tmp/openbean-shots
```

### 备份与 API Key 注意事项

- **本地数据与备份。** 应用的数据目录（录音、转写、摘要和声纹）不进入 iCloud 和电脑备份。卸载应用或丢失手机后，这些数据无法找回，请先导出需要保留的内容。应用偏好设置（包括接口地址和模型名）仍可能进入备份。
- **更换签名身份会隔离数据。** 使用不同的 Apple 开发者团队或 Bundle ID 重新签名时，系统会分配新的应用容器与钥匙串分组，原有录音和设置不会自动迁移。
- **可选 API Key 安全。** 如果填写了用于手动 HTTPS Chat Completions 的 API Key，iOS 会将其保存在本机钥匙串中，并与你填写的完整地址绑定。请启用强设备密码，仅授予最小权限，设备遗失时及时在服务商后台吊销密钥。

### 已知限制

- 尚未在真实的 iPhone 和录音豆上测试。编译、自动化测试和 IPA 内容已验证，但本版本的蓝牙同步和端侧转写还没有。确认自己的设备工作正常之前，请保留录音豆里的原件。
- 仅支持运行 iOS 26 及以上的 iPhone，不含 macOS 版、iPad 布局或 MCP 服务。
- 仅支持低功耗蓝牙（BLE）同步，不含 Wi-Fi 快传，长录音同步速度较慢（约为录音时长的两倍速）。
- 构建产物为未签名 IPA，使用免费 Apple 账号自签名通常每 7 天需要续签。
- 录音豆同一时间只接受一个蓝牙连接，在 iPhone 使用前请先退出 Mac 版 OpenBean。
- 因内置离线语音、VAD 和声纹模型，IPA 体积约 200 MB（解包后约 320 MB）。
- 本地摘要依赖 iPhone 可用的 Apple Foundation Models；不可用时需手动导出或使用经确认的 HTTPS Chat Completions。
- 与 soundcore Work（D3200）的通信基于非官方协议，厂商固件更新可能导致兼容性失效。

### 致谢与许可

- 上游项目：[imraywang/openbean](https://github.com/imraywang/openbean)（Apache-2.0，Copyright 2026 The openbean authors）。
- 上游 `OpenBeanKit` 中的自适应蓝牙抖动缓冲设计借鉴自 [forrestchang/beanmic](https://github.com/forrestchang/beanmic)（Apache-2.0）。
- 构建时校验并引入的第三方组件：[sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx)（Apache-2.0）、ONNX Runtime 静态库 [csukuangfj/onnxruntime-libs](https://github.com/csukuangfj/onnxruntime-libs)（MIT）、[SenseVoice-Small](https://github.com/FunAudioLLM/SenseVoice)（[FunASR 模型许可](https://github.com/modelscope/FunASR?tab=readme-ov-file#license)）、[Silero VAD](https://github.com/snakers4/silero-vad)（MIT）、3D-Speaker CAM++（[csukuangfj/speaker-embedding-models](https://huggingface.co/csukuangfj/speaker-embedding-models)，Apache-2.0）以及 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（MIT）。
- 免责声明：本项目为独立开源变体，与 Anker Innovations 无关，未获其认可或赞助。「soundcore」与「Anker」为其各自所有者的商标，此处仅用于说明兼容硬件。
