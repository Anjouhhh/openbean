// SPDX-License-Identifier: Apache-2.0

import Foundation

/// 演示数据里的「我的 AI」：固定的服务和结果。不读写钥匙串和正式偏好，也不联网。
///
/// 启动参数（只在 `Flavor.isDemo` 下起作用）：
/// `-aiDemo unset|ready|setup|compose|confirm|sending|result|error`
enum MyAIDemo {
    enum State: String { case unset, ready, setup, compose, confirm, sending, result, error }

    static var state: State? {
        guard Flavor.isDemo else { return nil }
        return UserDefaults.standard.string(forKey: "aiDemo").flatMap(State.init(rawValue:))
    }

    static let endpoint = "https://api.deepseek.com/v1/chat/completions"
    static let host = "api.deepseek.com"
    static let model = "deepseek-chat"

    static func draft(initialTranscript: String) -> ManualCloudDraft {
        let keys = DemoCloudKeyStore()
        var draft = ManualCloudDraft.load(
            initialTranscript: initialTranscript,
            defaultInstructions: ManualCloudCopy.pick(
                "把这段对话整理成清楚的笔记：先写结论，再列谁要做什么，最后列还没说清楚的地方。不要补充原文没有的内容。",
                "Turn this conversation into clear notes: the conclusions first, then who does what, then what is still open. Don't add anything that isn't in the text."
            ),
            settingsStore: ManualCloudSettingsStore(defaults: Flavor.defaults, prefix: "demoCloud."),
            keyStore: keys
        )
        if state != .unset {
            draft.updateEndpoint(endpoint, keyStore: keys)
            draft.modelText = model
            draft.updateAPIKey("demo-key-not-real")
        }
        return draft
    }

    static var resultText: String {
        ManualCloudCopy.pick(
            """
            这次评审定了三件事：先把同步重写做完，批量导出推到一月；定价页用 B 版；后端岗位周五给结论。

            ## 接下来谁做什么
            - 陈默：一月前把同步重写合进主干
            - 林岚：这周改完定价页，再跑一轮 A/B
            - 你和陈默：周四下午一起终面

            ## 还没说清楚的
            - 合进主干的日期没有写死，离线队列可能拖后
            """,
            """
            The review settled three things: finish the sync rewrite first and move bulk export to January; use version B of the pricing page; decide on the backend role on Friday.

            ## Who does what next
            - Chen Mo: merge the sync rewrite into main before January
            - Lin Lan: finish the pricing page this week and run another A/B test
            - You and Chen Mo: final interviews together on Thursday afternoon

            ## Still open
            - No firm date for merging, so the offline queue may slip
            """
        )
    }

    static func savedResult(sentCharacterCount: Int) -> ManualCloudSavedResult {
        var saved = ManualCloudSavedResult(text: resultText, model: model, endpointHost: host, savedAt: Date())
        saved.sentCharacterCount = sentCharacterCount
        return saved
    }
}

/// 什么都不存、什么都不读的钥匙串替身
struct DemoCloudKeyStore: ManualCloudKeyStore {
    func loadKey(for endpoint: ManualCloudEndpoint) -> String? { nil }
    func saveKey(_ key: String, for endpoint: ManualCloudEndpoint) throws {}
    func deleteKey(for endpoint: ManualCloudEndpoint) throws {}
    func deleteAllKeys() throws {}
}
