// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI

/// 录音豆面板顶上的照片：充电盒和录音豆叠放；在盒里时换成合在一起的那张
struct BeanSheetArtwork: View {
    let finish: BeanFinish
    let docked: Bool
    let dimmed: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            // 深色下黑色的硬件垫一个浅一些的圆底，看得清轮廓
            if colorScheme == .dark && finish == .obsidian {
                Circle()
                    .fill(BeanTheme.darkArtworkBacking.opacity(0.55))
                    .frame(width: 206, height: 206)
                    .offset(x: 47, y: 4)
            }
            if docked && finish == .obsidian {
                photo("BeanBlackDocked", size: 210)
                    .offset(x: 45, y: 2)
            } else {
                photo(finish.caseImageName, size: 200)
                    .offset(x: 14, y: 12)
                photo(finish.soloImageName, size: 150)
                    .offset(x: docked ? 118 : 152, y: docked ? 18 : -2)
            }
        }
        .frame(width: 300, height: 214, alignment: .topLeading)
        .opacity(dimmed ? 0.72 : 1)
        .saturation(dimmed ? 0.35 : 1)
        .accessibilityHidden(true)
    }

    private func photo(_ name: String, size: CGFloat) -> some View {
        Image(name)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

/// 一项电量或存储：名字、说明、数值和一条进度条
struct BeanGauge: View {
    let title: LocalizedStringKey
    let note: String?
    let value: String
    let fraction: Double

    init(title: LocalizedStringKey, note: String?, value: String, fraction: Double) {
        self.title = title
        self.note = note
        self.value = value
        self.fraction = fraction
    }

    /// 电量百分比；读不到时显示短横线
    init(title: LocalizedStringKey, note: String?, level: Int?) {
        self.init(title: title, note: note, value: level.map { "\($0)%" } ?? "–",
                  fraction: Double(level ?? 0) / 100)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    name
                    Spacer(minLength: 8)
                    trailing
                }
                VStack(alignment: .leading, spacing: 2) {
                    name
                    trailing
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(BeanTheme.well)
                    Capsule().fill(BeanTheme.ink)
                        .frame(width: geo.size.width * min(max(fraction, 0), 1))
                }
            }
            .frame(height: 5)
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(title)
            .font(BeanTheme.body)
            .foregroundStyle(BeanTheme.ink)
    }

    private var trailing: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let note {
                Text(verbatim: note)
                    .font(BeanTheme.footnote.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
            Text(verbatim: value)
                .font(BeanTheme.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(BeanTheme.ink)
        }
    }
}

/// 要人处理的事：墨色文字放在凹底上
struct BeanWarningCard: View {
    let title: String
    let message: String
    let symbol: String
    var actionTitle: String? = nil
    var action: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(BeanTheme.body)
                .foregroundStyle(BeanTheme.ink)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title)
                    .font(BeanTheme.note.weight(.semibold))
                    .foregroundStyle(BeanTheme.ink)
                Text(verbatim: message)
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkSecondary)
                if let actionTitle {
                    Button(action: action) {
                        Text(verbatim: actionTitle)
                            .font(BeanTheme.note.weight(.semibold))
                            .foregroundStyle(BeanTheme.accent)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(BeanTheme.well, in: RoundedRectangle(cornerRadius: BeanTheme.innerRadius, style: .continuous))
    }
}

/// 同步这一行：等几段、要多久、正在传第几个、失败原因
struct BeanSyncRow: View {
    let library: LibraryStore
    let pendingCount: Int
    let busy: Bool
    let ready: Bool
    let sync: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    labels
                    Spacer(minLength: 8)
                    button
                }
                VStack(alignment: .leading, spacing: 8) {
                    labels
                    button
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if case let .downloading(_, _, _, fraction, _) = library.sync {
                ProgressView(value: fraction)
                    .tint(BeanTheme.ink)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 64)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(BeanTheme.body.monospacedDigit())
                .foregroundStyle(BeanTheme.ink)
            Text(verbatim: detail)
                .font(BeanTheme.footnote.monospacedDigit())
                .foregroundStyle(BeanTheme.inkTertiary)
        }
    }

    @ViewBuilder private var button: some View {
        if pendingCount > 0 && !busy {
            Button("Sync now", action: sync)
                .buttonStyle(.beanQuiet(compact: true))
                .disabled(!ready)
        }
    }

    private var title: String {
        switch library.sync {
        case let .downloading(_, done, total, _, _):
            return String(localized: "Downloading \(done + 1) of \(total)")
        case .listing:
            return String(localized: "Checking the recorder…")
        case .failed:
            return String(localized: "Sync failed")
        default:
            if pendingCount == 0 { return String(localized: "Nothing waiting to sync") }
            return String(localized: "\(pendingCount) waiting to sync")
        }
    }

    private var detail: String {
        switch library.sync {
        case let .downloading(_, _, _, _, kbps):
            return String(format: "%.0f KB/s", kbps)
        case let .failed(why):
            return why
        default:
            if pendingCount > 0, let seconds = library.pendingSyncSeconds {
                return String(localized: "Over Bluetooth, about \(DeviceTab.minutes(seconds))")
            }
            return String(localized: "Syncs by itself when back in the case")
        }
    }
}

/// 外观、指示灯和固件
struct BeanHardwareView: View {
    let device: DeviceController

    static func finishName(_ color: DeviceColor?) -> String {
        switch color {
        case .white: return String(localized: "Pearl White")
        case .black: return String(localized: "Obsidian Black")
        case .other(let v): return String(localized: "Edition #\(v)")
        case nil: return String(localized: "Unknown")
        }
    }

    var body: some View {
        BeanPage("Appearance, lights and firmware", largeTitle: false) {
            if let info = device.info {
                VStack(alignment: .leading, spacing: 26) {
                    looks(info)
                    power(info)
                    firmware(info)
                }
                .padding(.top, 20)
            } else {
                Text("Connect the recorder to see its details.")
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .padding(.top, 12)
            }
        }
    }

    private func looks(_ info: DeviceInfo) -> some View {
        BeanSettingsGroup {
            row("Finish", Self.finishName(info.deviceColor))
            BeanHairline()
            row("Pickup light", light(info.pickupIndicatorOn))
            BeanHairline()
            row("Case light", light(info.caseIndicatorOn))
        }
    }

    private func power(_ info: DeviceInfo) -> some View {
        let short = info.autoPowerOffEnabled == true && (info.autoPowerOffLevel ?? 0) <= 1
        let value = info.autoPowerOffEnabled == false
            ? String(localized: "Off")
            : (short ? String(localized: "Short timer") : String(localized: "Level \(info.autoPowerOffLevel ?? 0)"))
        let footer: LocalizedStringKey? = short
            ? "Tip: Extend auto power-off in the vendor app so idle wearing won’t disconnect."
            : nil
        return BeanSettingsGroup(footer: footer) {
            row("Auto power-off", value)
        }
    }

    private func firmware(_ info: DeviceInfo) -> some View {
        BeanSettingsGroup(title: "Firmware") {
            row("Recorder", info.firmware)
            BeanHairline()
            row("Charging case", info.caseFirmware)
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        BeanSettingsRow(title, value: value, showsChevron: false)
    }

    private func light(_ on: Bool?) -> String {
        guard let on else { return "–" }
        return on ? String(localized: "On") : String(localized: "Off")
    }
}

/// 录音豆上现在有的录音，以及手机上有没有副本
struct OnRecorderView: View {
    let library: LibraryStore

    private var recordings: [Recording] { library.recordings.filter { $0.onDevice && !$0.isDictation } }

    var body: some View {
        BeanPage("On the recorder") {
            if recordings.isEmpty {
                Text("No recordings are stored on the recorder.")
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .padding(.top, 12)
            } else {
                BeanSettingsGroup {
                    ForEach(recordings) { recording in
                        if recording.id != recordings.first?.id { BeanHairline() }
                        row(recording)
                    }
                }
                .padding(.top, 20)
            }
        }
    }

    private func row(_ r: Recording) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(r.start.formatted(date: .abbreviated, time: .omitted)) \(BeanFormat.clockTime(r.start))")
                    .font(BeanTheme.body.monospacedDigit())
                    .foregroundStyle(BeanTheme.ink)
                Text(verbatim: BeanFormat.duration(r.duration))
                    .font(BeanTheme.footnote.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
            Spacer(minLength: 8)
            Text(r.downloaded ? "On this iPhone" : "Not synced")
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.inkSecondary)
        }
        .frame(minHeight: 62)
        .accessibilityElement(children: .combine)
    }
}
