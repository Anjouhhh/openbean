// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// 「什么会离开这台 iPhone」。这页上每一句都要有代码兜底：
/// 联网只有 ManualCloud（逐条确认后发文字，密钥在 ThisDeviceOnly 钥匙串、随请求发给那个地址），
/// 录音库和支持目录排除出备份（AppPaths），转写用内置模型，摘要只用 Apple 端侧模型。改了行为要一起改这里
struct PrivacyView: View {
    @State private var service = AIService()
    @State private var confirmForget = false
    @State private var failed = false

    var body: some View {
        BeanPage("What leaves this iPhone", largeTitle: false) {
            outboundCard
                .padding(.top, 18)
            Text("Files you share and text you copy can also leave the phone.")
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.inkTertiary)
                .padding(.top, 10)
                .padding(.horizontal, 4)
            BeanSectionHeader("Stays on the phone")
                .padding(.top, 24)
                .padding(.bottom, 8)
            stays
        }
        .onAppear { service = AIService.load() }
        .confirmationDialog("Forget the API key?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget key", role: .destructive) {
                failed = !AIService.forgetKey()
                service = AIService.load()
            }
        } message: {
            Text("My AI can't send anything until you enter a key again.")
        }
        .alert("Couldn't remove the key from the Keychain.", isPresented: $failed) {}
    }

    private var outboundCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Text you confirm to send")
                .font(BeanTheme.rowTitle)
                .foregroundStyle(BeanTheme.outboundInk)
            Text("Only when you use My AI to organize a recording, once for each time you confirm. Your key goes with it to sign in.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.outboundInkSecondary)
                .padding(.top, 2)
            DashedLine()
                .padding(.vertical, 12)
            BeanKeyValueRow(key: "Sends to", value: service.host ?? String(localized: "Not set up"))
            BeanKeyValueRow(key: "Key", value: service.hasKey ? String(localized: "Only in this Keychain") : String(localized: "None saved"))
            buttons
                .padding(.top, 14)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .background(BeanTheme.outbound, in: RoundedRectangle(cornerRadius: BeanTheme.groupRadius, style: .continuous))
    }

    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttonContent }
            VStack(spacing: 10) { buttonContent }
        }
    }

    @ViewBuilder private var buttonContent: some View {
        NavigationLink(value: SettingsRoute.aiService) {
            pill(service.host == nil ? "Set up a service" : "Change service")
        }
        .buttonStyle(.plain)
        if service.hasKey {
            Button { confirmForget = true } label: { pill("Forget key") }
                .buttonStyle(.plain)
        }
    }

    private func pill(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(BeanTheme.note.weight(.semibold))
            .foregroundStyle(BeanTheme.outboundInk)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(BeanTheme.outboundLine, in: Capsule())
            .contentShape(Capsule())
    }

    private var stays: some View {
        VStack(spacing: 0) {
            stayRow("waveform", "Recording audio", "Comes from the recorder over Bluetooth and is never uploaded")
            BeanHairline()
            stayRow("doc.text", "Transcripts and speakers", "Built-in models, no network needed. Only text you confirm goes to My AI")
            BeanHairline()
            stayRow("sunrise", "Summaries, journal and to-dos", "Apple's on-device model")
            BeanHairline()
            stayRow("flag", "Marks, field notes and word list", "Left out of iCloud and computer backups")
        }
    }

    private func stayRow(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(BeanTheme.inkSecondary)
                .frame(width: 26)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BeanTheme.body.weight(.medium))
                    .foregroundStyle(BeanTheme.ink)
                Text(detail)
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// 「发给 …」这种一行两端的说明，放在会离开手机的深色卡片上
private struct BeanKeyValueRow: View {
    let key: LocalizedStringKey
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                label
                Spacer(minLength: 8)
                text
            }
            VStack(alignment: .leading, spacing: 2) {
                label
                text
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var label: some View {
        Text(key)
            .font(BeanTheme.note)
            .foregroundStyle(BeanTheme.outboundInkSecondary)
    }

    private var text: some View {
        Text(verbatim: value)
            .font(BeanTheme.note.weight(.medium))
            .foregroundStyle(BeanTheme.outboundInk)
    }
}

private struct DashedLine: View {
    var body: some View {
        Line()
            .stroke(BeanTheme.outboundLine, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            .frame(height: 1.5)
            .accessibilityHidden(true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}
