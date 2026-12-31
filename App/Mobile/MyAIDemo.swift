// SPDX-License-Identifier: Apache-2.0

import Foundation

/// 演示数据里的「我的 AI」：固定的示例服务、内存钥匙串替身与演示偏好。
/// 不读写正式偏好或真实钥匙串，也不联网。
///
/// 启动参数（只在 `Flavor.isDemo` 下起作用）：
/// `-aiDemo unset|ready|setup|compose|confirm|sending|unsaved|result|error|leave`
enum MyAIDemo {
    enum State: String { case unset, ready, setup, compose, confirm, sending, unsaved, result, error, leave }

    static var state: State? {
        guard Flavor.isDemo else { return nil }
        return UserDefaults.standard.string(forKey: "aiDemo").flatMap(State.init(rawValue:))
    }

    static let endpoint = "https://api.example.com/v1/chat/completions"
    static let host = "api.example.com"
    static let model = "example-model"
    static let apiKey = "demo-key-not-real"

    private static let seedLock = NSLock()
    private static var seeded = false
    private static let sharedKeyStore = DemoCloudKeyStore()

    private static func rawSettingsStore() -> ManualCloudSettingsStore {
        ManualCloudSettingsStore(defaults: Flavor.defaults, prefix: "demoCloud.")
    }

    private static func ensureSeeded() {
        seedLock.lock()
        defer { seedLock.unlock() }
        guard !seeded else { return }
        seeded = true
        let settings = rawSettingsStore()
        try? sharedKeyStore.deleteAllKeys()
        if state == .unset {
            settings.clear()
        } else {
            settings.save(ManualCloudSavedSettings(endpoint: endpoint, model: model))
            if let parsed = try? ManualCloudEndpoint(rawValue: endpoint) {
                try? sharedKeyStore.saveKey(apiKey, for: parsed)
            }
        }
    }

    static var settingsStore: ManualCloudSettingsStore {
        ensureSeeded()
        return rawSettingsStore()
    }

    static var keyStore: DemoCloudKeyStore {
        ensureSeeded()
        return sharedKeyStore
    }

    static func draft(initialTranscript: String) -> ManualCloudDraft {
        ManualCloudDraft.load(
            initialTranscript: Probe.on("probeLong") ? Array(repeating: initialTranscript, count: 8).joined(separator: "\n\n") : initialTranscript,
            defaultInstructions: ManualCloudCopy.pick(
                "把这段对话整理成清楚的笔记：先写结论，再列谁要做什么，最后列还没说清楚的地方。不要补充原文没有的内容。",
                "Turn this conversation into clear notes: the conclusions first, then who does what, then what is still open. Don't add anything that isn't in the text."
            ),
            settingsStore: settingsStore,
            keyStore: keyStore
        )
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

/// 只保存在内存中的演示钥匙串替身，从不读写真实钥匙串
final class DemoCloudKeyStore: ManualCloudKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    func loadKey(for endpoint: ManualCloudEndpoint) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[endpoint.canonicalString]
    }

    func saveKey(_ key: String, for endpoint: ManualCloudEndpoint) throws {
        lock.lock()
        defer { lock.unlock() }
        if key.isEmpty {
            storage.removeValue(forKey: endpoint.canonicalString)
        } else {
            storage[endpoint.canonicalString] = key
        }
    }

    func deleteKey(for endpoint: ManualCloudEndpoint) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: endpoint.canonicalString)
    }

    func deleteAllKeys() throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll()
    }
}
