// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI

/// App 包里的只读 MCP 服务（bin/build-app、bin/release 把它放进 Contents/Helpers）
enum MCPHelper {
    static var url: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/openbean-mcp") }
    static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: url.path) }
    /// 开发版用另一个名字，免得和正式版的配置重名
    static var serverName: String { Flavor.isDev ? "openbean-dev" : "openbean" }
    /// 从「下载」等处直接打开时系统会把 App 搬到随机的临时路径（App Translocation），那个路径下次就没了
    static var isTranslocated: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }

    /// 标准的 mcpServers 配置片段（适用于所有兼容 MCP 的 AI 助手）
    static var configJSON: String {
        let entry: [String: Any] = ["command": url.path, "args": [String]()]
        let obj: [String: Any] = ["mcpServers": [serverName: entry]]
        let d = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: d, as: UTF8.self)
    }
}

/// 设置窗口「助手」页：面向所有 MCP 兼容 AI 助手的中性配置面板
struct AgentSettingsSection: View {
    @State private var copied: String?

    var body: some View {
        Section {
            Text("Connect any MCP-compatible AI assistant to browse memories by date, read summaries, and search transcripts.")
            if MCPHelper.isInstalled {
                LabeledContent("Server") {
                    Text(MCPHelper.url.path)
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                        .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                }
                if MCPHelper.isTranslocated || !Bundle.main.bundlePath.hasPrefix("/Applications/") {
                    Label("Move OpenBean to the Applications folder first: the path changes when the app moves.",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange)
                }
                HStack(spacing: 10) {
                    Button("Copy MCP Config (JSON)") { copy(MCPHelper.configJSON, as: "config") }
                        .buttonStyle(.borderedProminent)
                    Button("Copy Server Path") { copy(MCPHelper.url.path, as: "path") }
                        .buttonStyle(.bordered)
                    if copied != nil {
                        Label("Copied", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(MacBeanTheme.sage)
                            .transition(.opacity)
                    }
                }
                Text(verbatim: MCPHelper.configJSON)
                    .font(.caption.monospaced())
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(MacBeanTheme.well)
                    )
            } else {
                Label("This build doesn't include openbean-mcp. Build the app with bin/build-app.", systemImage: "questionmark.circle")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("AI Assistants (MCP)")
        } footer: {
            Text("Add this configuration to your AI assistant’s MCP server settings. Runs locally as a read-only stdio server—assistants can only read summaries and transcripts, never modify, delete, or access audio or voice typing, and it only runs when invoked.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func copy(_ text: String, as what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation { copied = what }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { if copied == what { copied = nil } }
        }
    }
}
