// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// 关于：版本、开源说明、快捷指令的小提示、开源许可
struct AboutView: View {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    private var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }

    var body: some View {
        BeanPage("About") {
            VStack(alignment: .leading, spacing: 26) {
                versionGroup
                BeanSettingsGroup(title: "Shortcuts") {
                    Text("Assign “Toggle Bean Recording” to your iPhone Action Button or call it with Siri & Shortcuts.")
                        .font(BeanTheme.body)
                        .foregroundStyle(BeanTheme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 14)
                }
            }
            .padding(.top, 20)
        }
    }

    private var versionGroup: some View {
        BeanSettingsGroup(footer: "OpenBean is open source. Automatic sync, transcription, and on-device summaries stay local; external AI only sends transcript text after you review and confirm in Organize with My AI.") {
            BeanSettingsRow("Version", value: "\(Self.version) (\(build))", showsChevron: false)
            BeanHairline()
            NavigationLink { LicencesView() } label: {
                BeanSettingsRow("Licences")
            }
            .buttonStyle(.plain)
        }
    }
}

/// 开源许可。名单和 `Privacy/README.md` 的 Credits 一节一致，增减依赖时两边一起改
struct LicencesView: View {
    private struct Component: Identifiable {
        let name: String
        let license: String
        var id: String { name }
    }

    private let components = [
        Component(name: "openbean", license: "Apache-2.0, © 2026 The openbean authors"),
        Component(name: "beanmic (forrestchang)", license: "Apache-2.0"),
        Component(name: "sherpa-onnx", license: "Apache-2.0"),
        Component(name: "ONNX Runtime", license: "MIT"),
        Component(name: "SenseVoice-Small", license: "FunASR Model License"),
        Component(name: "Silero VAD", license: "MIT"),
        Component(name: "3D-Speaker CAM++", license: "Apache-2.0"),
        Component(name: "XcodeGen", license: "MIT"),
    ]

    var body: some View {
        BeanPage("Licences") {
            BeanSettingsGroup(footer: "This project is independent and is not affiliated with, endorsed by, or sponsored by Anker Innovations. “soundcore” and “Anker” are trademarks of their respective owners and are used only to identify compatible hardware.") {
                ForEach(components) { component in
                    if component.id != components.first?.id { BeanHairline() }
                    BeanSettingsRow(verbatim: component.name, subtitle: component.license, showsChevron: false)
                }
            }
            .padding(.top, 20)
        }
    }
}
