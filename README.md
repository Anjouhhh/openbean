# OpenBean

> **This fork's `privacy-ios` branch builds OpenBean Private**, a local-first iPhone variant with no cloud transcription, webhooks, or automatic uploads. See [Privacy/README.md](Privacy/README.md). The rest of this page describes the original [imraywang/openbean](https://github.com/imraywang/openbean).

**Use your soundcore Work (D3200) recorder on your own Mac — locally, without the vendor app or any cloud.**

OpenBean is an open-source macOS app and local driver for the soundcore Work clip-on recorder. It talks to the
recorder over Bluetooth LE and Wi‑Fi, decrypts its recordings and transcribes everything on your Mac, offline.

[中文说明](README.zh-CN.md) · [Download](https://github.com/imraywang/openbean/releases/latest) · [User guide](docs/GUIDE.md) · [Protocol](docs/PROTOCOL.md)

> Tested on macOS 26/27, Apple silicon, recorder firmware 04.82. English and Simplified Chinese UI.

## What it does

| | |
|---|---|
| **Today (all-day record)** | Opens directly into today's personal record with a 7-day date ribbon, daily diary, Things 3 to-dos, double-tap Marked Moments, and timeline |
| **Voice typing** | Press the recorder's button (or `⌥ Space`) and speak; text is typed at your cursor in any app with a Liquid Glass floating HUD — even while recording |
| **Recordings** | Automatic Bluetooth (resumable) or Wi‑Fi sync, offline transcripts with click-to-seek, silent-clip folding, Field Notes, search, highlight marks, optional Cloud ASR / Webhook upload, and Markdown notes |
| **Hardware Studio** | Real soundcore Work (D3200) Obsidian Black & Pearl White imagery, dual battery rings, remaining-hour estimates, `01/01` health check, Live Captions (`1A/07`), Find My Bean radar (`10/A2`), and `03.5x/03.6x` binding-key setup |
| **For agents & Spotlight** | Read-only MCP server for Claude Code / Claude Desktop / Cursor, plus macOS Spotlight `AppIntents` and Shortcuts |

OpenBean never binds or unbinds the recorder, factory-resets it or updates its firmware. It deletes a recording from
the recorder only when a complete, checked copy is on your Mac, and only when you ask, when Heart mode is set to clean
up after syncing, or for the file a voice-typing session created itself.

## Install

Requirements: macOS 26 or later, Apple silicon. About 250 MB for the speech models.

Download the signed and notarized `OpenBean-<version>.dmg` from
[Releases](https://github.com/imraywang/openbean/releases/latest), open it and drag OpenBean to Applications. A setup
assistant connects the recorder, downloads the speech models and asks for the permissions it needs: **Bluetooth**,
and **Accessibility** to type into other apps. OpenBean updates itself and asks before installing.

## Use

OpenBean sits quietly in the menu bar when closed and automatically appears in the Dock, `⌘Tab`, and native top menu bar (*Go*, *Bean*, *Settings*) whenever a window is open (toggle *Always show in Dock* in Settings). Left-click the bean for the Liquid Glass quick-control popover; right-click for the compact menu.

- **Today** — opens directly into your all-day personal record: 7-day date ribbon, sync progress, daily diary, Things 3 to-dos, double-tap Marked Moments, and conversation timeline.
- **Recordings** — list and reading view side by side: play with click-to-seek, silent-clip folding, Field Notes, search, summarise, upload, export.
- **Voice typing** — dictation history plus settings: shortcut (default `⌥ Space`), pauses, clean-up, and personal word list.
- **Recorder (Hardware Studio)** — Obsidian Black / Pearl White studio photo, Bean & Case battery rings, remaining recording hours, `01/01` always-on health check, *Start recording*, Live Captions, Find My Bean RSSI radar, and `03.5x/03.6x` binding-key management.
- **Settings** — library folder, notes, Cloud ASR & Webhook auto-upload, agents (MCP), speech models, Dock behavior, updates.

Speech recognition always runs on your Mac (Apple on-device dictation for the live preview, SenseVoice-Small for the
final text). Summaries, the diary and voice-typing clean-up are optional and use an OpenAI-compatible LLM service you
choose — a local one such as llama.cpp, Ollama or LM Studio, or a cloud service. **With a cloud service, transcript
text is sent to it; audio never leaves your Mac.**

Details — notes and templates, the word list, the diary, automation links, the MCP tools — are in the
[user guide](docs/GUIDE.md).

## What's in 0.7.0

- **macOS 27 Liquid Glass & unified design language.** Pure sans-serif (SF Pro / PingFang SC) Things 3–inspired aesthetic across Mac and iPhone, with Glacier White / Deep Navy-Obsidian surfaces, Modern Cobalt Blue controls, recording-only Vermilion cues, Warm Amber Gold highlights, a Cobalt Blue Bean icon, and logo-free D3200 Obsidian Black & Pearl White studio photos.
- **Liquid Glass status bar popover & floating HUD.** Left-click the menu bar icon for quick hardware status, battery, Record, Voice Typing, Sync, and Today snapshot; right-click keeps the concise menu. Voice Typing HUD uses native Liquid Glass.
- **Dynamic Dock & native menu bar + Spotlight Actions.** Appears in Dock, `⌘Tab`, and top menu bar while a window is open (or always, via Settings); control recording, Voice Typing, sync, and Today straight from Spotlight (`⌘Space`) and Shortcuts.
- **Zero-friction Today & Hardware Studio on macOS.** Opens straight into Today with a 7-day ribbon, Marked Moments, silent-clip folding, Field Notes, dual battery rings, remaining-hour estimates, `01/01` health check, Live Captions (`1A/07`), Find My Bean RSSI radar (`10/A2`), firmware `03.5x/03.6x` binding-key setup, and optional Cloud ASR / custom Webhook upload.

## iPhone (24/7 wearable companion)

The same recordings library and Today view run on an iPhone (iOS 26/27) with matching pure sans-serif Modern Cobalt Blue
design, Light / Dark / Tinted icons, logo-free soundcore Work (D3200) Obsidian Black & Pearl White hardware imagery, Live Activity & Dynamic Island status,
Action Button & Siri Shortcuts, on-demand Live Captions & Field Notes, Find My Bean RSSI radar (`10/A2`),
left-behind & low-battery alerts, silent-clip folding, background Bluetooth sync, Wi‑Fi transfer for long
recordings, on-device SenseVoice or optional cloud ASR/Webhook upload, and summaries and the diary from Apple's
on-device model or an LLM service you choose. Voice typing and the MCP server are Mac only, and the iPhone and Mac
libraries are separate for now.

There is no App Store or TestFlight build yet; build it from source (see below). It has been tested on one iPhone
with firmware 04.82. The recorder accepts one connection at a time, so quit OpenBean on the Mac while the iPhone
uses the recorder. To hand it back to the Mac, turn off Bluetooth on the iPhone: closing the app there may not
release the connection.

## For agents (MCP)

`openbean-mcp` ships inside the app. *Settings → For agents (MCP)* shows its path and a ready-to-copy configuration:

```bash
claude mcp add --transport stdio --scope user openbean -- /Applications/OpenBean.app/Contents/Helpers/openbean-mcp
```

It is read-only, never goes online and runs only while an agent has started it. What it reads goes to the agent you
connect and the model behind it. Heart mode transcripts are hidden from agents unless you allow them.

## Build from source

Needs Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
Scripts/fetch-deps.sh          # sherpa-onnx + SenseVoice and VAD models (once)
Scripts/make-signing-cert.sh   # recommended: permissions survive rebuilds
bin/build-app && open ".build/OpenBean Dev.app"
```

For the iPhone app: `bin/build-ios` builds for the simulator (no certificate needed; launch it with `-demo YES` for
sample data), `bin/build-ios device` for a phone. For a phone, first put your own Apple developer team and a bundle
identifier of yours in `App/project.yml` (target `OpenBeanMobile`).

This builds **OpenBean Dev**, a separate app with its own data and permissions; don't run it next to the released
app, both would connect to the recorder. The command-line tool, the Swift library, the demo build and the release
process are described in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md); the wire protocol in
[docs/PROTOCOL.md](docs/PROTOCOL.md).

## Known limits

- Voice typing misses about the first second after you press the button when the recorder has been idle.
- After voice typing during a recording, OpenBean reconnects Bluetooth (about 5 s) to stop the live stream.
- Bluetooth sync runs at roughly twice real time; for long recordings OpenBean offers Wi‑Fi, which takes your Mac
  offline for about a minute.
- Speakers: with *Recognise my voice* on, OpenBean marks which sentences you (the wearer) said; it does not
  tell other people apart, and sentences under a second are often left unmarked.
- iPhone: a recording made in the normal mode is treated like a Heart mode recording; Wi‑Fi transfer asks you to
  join the recorder's network each time.

## Third-party components

Downloaded by `Scripts/fetch-deps.sh`, not included in this repository:
[sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) (Apache-2.0) and ONNX Runtime (MIT),
[SenseVoice-Small](https://github.com/FunAudioLLM/SenseVoice) ([FunASR model license](https://github.com/modelscope/FunASR?tab=readme-ov-file#license)),
[Silero VAD](https://github.com/snakers4/silero-vad) (MIT). Updates use [Sparkle](https://sparkle-project.org).
The macOS virtual microphone jitter buffer design is adapted from [forrestchang/beanmic](https://github.com/forrestchang/beanmic) (Apache-2.0).

## Disclaimer

OpenBean is an independent project, not affiliated with, endorsed or sponsored by Anker Innovations. "soundcore" and
"Anker" are trademarks of their owners and are used only to say which hardware this works with. The protocol was
worked out for interoperability with hardware you own. A firmware update may break it at any time.

## License

[Apache-2.0](LICENSE)
