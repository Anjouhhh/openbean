# OpenBean Private (iPhone)

[English](#english) | [中文说明](#中文说明)

---

## English

OpenBean Private is an independent, local-first iPhone build of [imraywang/openbean](https://github.com/imraywang/openbean). The build applies the patches in `patches/` and `Privacy/` onto a temporary checkout of upstream commit `e75ec6ad892033388384e199fefda9be662174bf`, replaces `App/project.yml` with `Privacy/project.yml`, bundles verified offline speech models inside `Models/`, and produces an unsigned `OpenBean-Private.ipa`.

### What changes from upstream

- Uses independent bundle identifiers (`dev.openbean.privacy.ios`, `dev.openbean.privacy.ios.live-activity`, `dev.openbean.privacy.ios.process`) and the display name **OpenBean Private**.
- Bundles read-only offline models inside the app (`Models/sensevoice/model.int8.onnx`, `Models/sensevoice/tokens.txt`, `Models/vad/silero_vad.onnx`, `Models/speaker/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx`) with pinned revisions and SHA-256 checksums.
- Keeps Bluetooth LE foreground and background sync, audio playback, and background processing.
- Removes Wi-Fi hotspot entitlements, local network permission (`NSLocalNetworkUsageDescription`), and App Transport Security exceptions (`NSAppTransportSecurity`).
- Removes Cloud ASR, webhooks, background uploads, and runtime model downloads. The only network code left in the app is the manual text request described below.
- Keeps recordings by default. Upstream's Heart mode deletes synced files from the recorder and removes local audio after 7 days; here both are opt-in.
- Stores the recorder binding key in this iPhone's Keychain instead of a JSON file, and turns off the on-disk activity log.

### Local-first processing and optional manual HTTPS AI

- **Speech transcription runs on your iPhone.** SenseVoice-Small int8, Silero VAD, and 3D-Speaker CAM++ run offline from the bundled `Models/` directory. Live Captions uses Apple on-device Speech Recognition only when you open it.
- **Summaries and diary default to on-device processing.** On supported iPhones, Apple on-device Foundation Models generates summaries and daily entries locally.
- **Optional manual text-only HTTPS Chat Completions.** Open a transcribed recording and choose **Organize with My AI** to send its text to an OpenAI-compatible endpoint you enter, using its full URL (for example `https://api.example.com/v1/chat/completions`). You can edit or redact the text first, and every request needs your confirmation. It sends only that text, your instructions, and the model name. It never sends audio and never runs automatically.
- **No automatic uploads.** Recordings, transcripts, and notes are never uploaded in the background.

### Build in GitHub Actions

This workflow works in a private repository or a public fork without secrets, Apple IDs, or signing certificates.

1. Fork this repository on GitHub and keep `privacy-ios` as the default branch. GitHub only shows **Run workflow** for workflows on the default branch.
2. Open the **Actions** tab, enable workflows if GitHub asks, and select **Build OpenBean Private for iPhone**.
3. Select **Run workflow** to trigger a `workflow_dispatch` build on `macos-26`.
4. Download the `OpenBean-Private` artifact (`OpenBean-Private.ipa`).
5. Sign and install `OpenBean-Private.ipa` on your iPhone with your own signing tool, such as Xcode, AltStore, SideStore, or Sideloadly.

The workflow checks out pinned upstream `imraywang/openbean`, applies `patches/guard-ios27-fm-classify.patch` and `Privacy/{app,storage,cloud,tests}.patch`, runs `Privacy/CloudTests.swift` and upstream's OpenBeanKit and OpenBeanLibrary tests, verifies SHA-256 checksums for XcodeGen, `sherpa-onnx`, ONNX Runtime, and every model file before use, builds the unsigned IPA, and verifies the built IPA with `Privacy/verify-ipa.sh`.

### Build locally on macOS

Requirements include macOS 26 with Xcode 26, `git`, `curl`, `unzip`, and `python3`. Run these commands from the root of this repository.

```bash
git clone https://github.com/imraywang/openbean.git /tmp/openbean-upstream
git -C /tmp/openbean-upstream checkout e75ec6ad892033388384e199fefda9be662174bf

bash Privacy/prepare-project.sh --upstream /tmp/openbean-upstream
swiftc /tmp/openbean-upstream/App/Mobile/ManualCloud.swift Privacy/CloudTests.swift -o /tmp/cloud-tests && /tmp/cloud-tests
bash Privacy/run-unit-tests.sh /tmp/openbean-upstream /tmp/openbean-unit-tests

bash Privacy/fetch-deps.sh --root /tmp/openbean-upstream --xcodegen-dir /tmp/xcodegen
bash Privacy/prepare-project.sh --upstream /tmp/openbean-upstream --xcodegen /tmp/xcodegen/xcodegen/bin/xcodegen --generate-only

xcodebuild -project /tmp/openbean-upstream/App/OpenBean.xcodeproj -scheme OpenBeanMobile \
	-configuration Release -destination 'generic/platform=iOS' \
	-derivedDataPath /tmp/openbean-build \
	CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build

mkdir -p /tmp/openbean-pkg/Payload
ditto /tmp/openbean-build/Build/Products/Release-iphoneos/OpenBean.app /tmp/openbean-pkg/Payload/OpenBean.app
(cd /tmp/openbean-pkg && zip -qry "$OLDPWD/OpenBean-Private.ipa" Payload)
bash Privacy/verify-ipa.sh OpenBean-Private.ipa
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

OpenBean Private 是基于开源项目 [imraywang/openbean](https://github.com/imraywang/openbean) 构建的独立隐私 iPhone 版本。构建流程在锁定版本的上游临时副本（提交 `e75ec6ad892033388384e199fefda9be662174bf`）上应用 `patches/` 与 `Privacy/` 中的补丁，使用 `Privacy/project.yml` 替换 `App/project.yml`，将经校验的离线语音模型只读打包到 `Models/` 目录，并输出未签名的 `OpenBean-Private.ipa`。

### 相对上游的主要改动

- 使用独立标识符（`dev.openbean.privacy.ios`、`dev.openbean.privacy.ios.live-activity`、`dev.openbean.privacy.ios.process`）与本地化应用名 **OpenBean Private**。
- 将离线语音与声纹模型直接只读打包进应用（`Models/sensevoice/model.int8.onnx`、`Models/sensevoice/tokens.txt`、`Models/vad/silero_vad.onnx`、`Models/speaker/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx`），所有版本与 SHA-256 摘要均在下载使用前校验。
- 保留前台与后台蓝牙同步、音频播放和后台处理能力。
- 移除 Wi-Fi 热点权限（entitlements）、局域网访问权限（`NSLocalNetworkUsageDescription`）以及 ATS 例外配置（`NSAppTransportSecurity`）。
- 移除云端 ASR、Webhook、后台上传以及运行时下载模型。应用里仅剩的联网代码就是下文的手动文本请求。
- 默认保留录音。上游的心力模式会在同步后删除录音豆上的文件，并在 7 天后删除手机音频；本版本两项都需要你主动开启。
- 录音豆绑定密钥改存本机钥匙串，不再写入 JSON 文件；同时停用磁盘上的活动日志。

### 本地优先与可选手动 HTTPS 大模型

- **语音转写完全在 iPhone 本地完成。** SenseVoice-Small int8、Silero VAD 和 3D-Speaker CAM++ 直接从应用内置的 `Models/` 目录离线运行。实时字幕仅在你主动打开时调用 Apple 设备端语音识别。
- **摘要与日记默认使用本地能力。** 在支持的 iPhone 上默认调用 Apple 设备端 Foundation Models 在本地生成摘要和日记。
- **可选手动纯文本 HTTPS Chat Completions。** 打开一条已转写的录音，选择 **用我的 AI 整理**，即可把文字发到你填写的 OpenAI 兼容接口。地址要填完整，例如 `https://api.example.com/v1/chat/completions`。发送前可以删改文字，每次都要你确认。请求只包含这段文字、整理指令和模型名，不会上传音频，也不会自动触发。
- **无自动上传。** 录音、转写和笔记不会在后台自动发送到任何服务器。

### 使用 GitHub Actions 构建

工作流在私有仓库和公开 Fork 中均可直接运行，不需要任何密钥、Apple 账号或签名证书。

1. Fork 本仓库，并保持 `privacy-ios` 为默认分支。GitHub 只为默认分支上的工作流显示 **Run workflow**。
2. 进入仓库的 **Actions** 页面，如有提示请先启用工作流，再选择 **Build OpenBean Private for iPhone**。
3. 点击 **Run workflow** 手动触发 `macos-26` 构建。
4. 构建完成后下载产物 `OpenBean-Private`（内含 `OpenBean-Private.ipa`）。
5. 使用你自己的签名工具（如 Xcode、AltStore、SideStore 或 Sideloadly）签名并安装到 iPhone。

工作流会自动检出锁定提交的 `imraywang/openbean`，依次应用 `patches/guard-ios27-fm-classify.patch` 与 `Privacy/{app,storage,cloud,tests}.patch`，运行 `Privacy/CloudTests.swift` 以及上游的 OpenBeanKit、OpenBeanLibrary 测试，校验 XcodeGen、`sherpa-onnx`、ONNX Runtime 和所有内置模型的 SHA-256，编译未签名 IPA，最后运行 `Privacy/verify-ipa.sh` 校验成品。

### 在本地 macOS 构建

需要 macOS 26、Xcode 26、`git`、`curl`、`unzip` 和 `python3`。在本仓库根目录执行以下命令：

```bash
git clone https://github.com/imraywang/openbean.git /tmp/openbean-upstream
git -C /tmp/openbean-upstream checkout e75ec6ad892033388384e199fefda9be662174bf

bash Privacy/prepare-project.sh --upstream /tmp/openbean-upstream
swiftc /tmp/openbean-upstream/App/Mobile/ManualCloud.swift Privacy/CloudTests.swift -o /tmp/cloud-tests && /tmp/cloud-tests
bash Privacy/run-unit-tests.sh /tmp/openbean-upstream /tmp/openbean-unit-tests

bash Privacy/fetch-deps.sh --root /tmp/openbean-upstream --xcodegen-dir /tmp/xcodegen
bash Privacy/prepare-project.sh --upstream /tmp/openbean-upstream --xcodegen /tmp/xcodegen/xcodegen/bin/xcodegen --generate-only

xcodebuild -project /tmp/openbean-upstream/App/OpenBean.xcodeproj -scheme OpenBeanMobile \
	-configuration Release -destination 'generic/platform=iOS' \
	-derivedDataPath /tmp/openbean-build \
	CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build

mkdir -p /tmp/openbean-pkg/Payload
ditto /tmp/openbean-build/Build/Products/Release-iphoneos/OpenBean.app /tmp/openbean-pkg/Payload/OpenBean.app
(cd /tmp/openbean-pkg && zip -qry "$OLDPWD/OpenBean-Private.ipa" Payload)
bash Privacy/verify-ipa.sh OpenBean-Private.ipa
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
