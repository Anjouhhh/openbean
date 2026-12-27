// SPDX-License-Identifier: Apache-2.0

import Foundation
import Network
import Observation
import OpenBeanLibrary
import OpenBeanVoice

/// Persistent background upload queue for synced recordings (custom webhook / personal cloud server).
/// Automatically retries with exponential backoff when connectivity returns or when triggered by BGProcessingTask.
@MainActor @Observable
final class UploadService {
    private(set) var items: [UInt32: UploadQueueItem] = [:]
    private(set) var progress: [UInt32: Double] = [:]
    private(set) var isRunning = false
    private(set) var isOnline = true
    private(set) var isOnWifi = true

    @ObservationIgnored weak var library: LibraryStore?
    @ObservationIgnored weak var device: DeviceController?
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    private var queueURL: URL { AppPaths.library.appendingPathComponent("upload-queue.json") }

    init(settings: Settings) {
        self.settings = settings
        load()
    }

    func startMonitoringNetwork() {
        guard monitor == nil, !Flavor.isFake else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let changed = self.isOnline != online || self.isOnWifi != wifi
                self.isOnline = online
                self.isOnWifi = wifi
                if changed, online {
                    self.scheduleDrain()
                }
            }
        }
        m.start(queue: DispatchQueue(label: "openbean.upload.network"))
        monitor = m
    }

    // MARK: - Queries

    var isConfigured: Bool {
        settings.webhookUploadEnabled && settings.webhookURL != nil
    }

    func status(for id: UInt32) -> UploadTaskStatus? {
        items[id]?.status
    }

    func protectsAudio(_ id: UInt32) -> Bool {
        UploadPolicy.protectsLocalAudio(items[id])
    }

    var pendingCount: Int {
        items.values.filter { $0.status.isActiveOrPending }.count
    }

    var failedCount: Int {
        items.values.filter { $0.status.isFailed }.count
    }

    var uploadedCount: Int {
        items.values.filter { $0.status.isDone }.count
    }

    var hasPendingOrRetryable: Bool {
        items.values.contains { $0.status.isActiveOrPending || $0.status.isFailed }
    }

    var networkBlockReason: UploadPolicy.BlockReason? {
        UploadPolicy.blockReason(wifiOnly: settings.uploadWifiOnly, online: isOnline, onWifi: isOnWifi)
    }

    // MARK: - Enqueue & Retry

    /// Enqueues a recording for automatic webhook upload if webhook upload is enabled and configured.
    func enqueueIfEnabled(_ id: UInt32, force: Bool = false) {
        guard force || isConfigured else { return }
        if !force, let existing = items[id], existing.status.isDone { return }
        let size = (try? FileManager.default.attributesOfItem(atPath: library?.audioURL(id).path ?? "")[.size] as? NSNumber)?.int64Value
        items[id] = UploadQueueItem(recordingId: id, status: .pending, enqueuedAt: Date(), audioSizeBytes: size)
        save()
        Log.write("上传队列：加入录音 \(id)")
        scheduleDrain()
    }

    /// Manually retry a single recording upload (resets failure count & backoff).
    func retry(_ id: UInt32) {
        guard settings.webhookURL != nil else { return }
        enqueueIfEnabled(id, force: true)
    }

    /// Manually retry all failed uploads.
    func retryAllFailed() {
        guard settings.webhookURL != nil else { return }
        let ids = items.values.filter { $0.status.isFailed }.map(\.recordingId)
        for id in ids {
            items[id]?.status = .pending
        }
        save()
        scheduleDrain()
    }

    /// Remove a recording from the upload queue when deleted locally.
    func forget(_ id: UInt32) {
        items[id] = nil
        progress[id] = nil
        save()
    }

    /// Trigger a non-blocking drain pass.
    func scheduleDrain() {
        guard activeTask == nil else { return }
        activeTask = Task { [weak self] in
            await self?.drain()
            self?.activeTask = nil
        }
    }

    /// Drains all ready uploads sequentially (called from foreground triggers and BGProcessingTask).
    func drain() async {
        guard !Flavor.isFake else { return }
        guard !isRunning else { return }
        guard let endpoint = settings.webhookURL else { return }
        if let block = networkBlockReason {
            Log.write("上传队列暂停：\(block == .offline ? "离线" : "等待 Wi‑Fi")")
            return
        }
        let now = Date()
        let ready = items.values
            .filter { UploadPolicy.isReady($0, now: now) }
            .sorted { $0.enqueuedAt < $1.enqueuedAt }
        guard !ready.isEmpty else { return }

        isRunning = true
        defer { isRunning = false }

        for item in ready {
            if Task.isCancelled { break }
            if networkBlockReason != nil { break }
            await uploadOne(item, endpoint: endpoint)
        }
        // Re-check local audio retention now that uploads may have finished
        library?.applyAudioRetention()
    }

    private func uploadOne(_ item: UploadQueueItem, endpoint: URL) async {
        guard let library, let r = library.recordings.first(where: { $0.id == item.recordingId }) else {
            items[item.recordingId] = nil
            save()
            return
        }
        let audioURL = library.audioURL(r.id)
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            items[r.id] = UploadPolicy.markFailed(item, error: String(localized: "Audio file is no longer on this iPhone."))
            save()
            return
        }

        items[r.id]?.status = .uploading
        progress[r.id] = 0.02
        save()

        let segs: [TranscriptSegment]? = r.transcribed ? library.transcript(r.id) : nil
        let meta = AudioUploadMetadata(
            recordingId: r.id,
            start: r.start,
            end: r.end,
            durationMs: r.durationMs,
            title: r.title,
            marks: library.marks(r.id),
            deviceSerial: device?.info?.serial.isEmpty == false ? device?.info?.serial : nil,
            firmware: device?.info?.firmware.isEmpty == false ? device?.info?.firmware : nil,
            transcript: segs
        )
        let token = settings.webhookToken
        let wifiOnly = settings.uploadWifiOnly
        let id = r.id
        let t0 = Date()

        do {
            let resp = try await AudioUploadClient.upload(
                audioURL: audioURL,
                target: .webhook(endpoint: endpoint, bearerToken: token, metadata: meta),
                wifiOnly: wifiOnly
            ) { [weak self] p in
                Task { @MainActor [weak self] in
                    self?.progress[id] = max(0.02, p)
                }
            }
            progress[id] = nil
            items[id]?.status = .uploaded(at: Date(), remoteId: resp.remoteId)
            save()
            Log.write(String(format: "已上传录音 %u（%.1f 秒%@）", id, Date().timeIntervalSince(t0),
                             resp.remoteId.map { "，远端 ID \($0)" } ?? ""))
            // If the personal server returned segments or a summary, ingest them locally!
            if let returnedSegs = resp.segments, !r.transcribed {
                library.applyExternalTranscript(id, segments: returnedSegs)
            }
            if let returnedSummary = resp.summary {
                library.notes.applyExternalSummary(id, summary: returnedSummary, model: endpoint.host ?? "server")
            }
        } catch {
            progress[id] = nil
            let updated = UploadPolicy.markFailed(item, error: "\(error)")
            items[id] = updated
            save()
            Log.write("上传录音 \(id) 失败：\(error)")
        }
    }

    // MARK: - Persistence & Demo

    private func load() {
        guard let d = try? Data(contentsOf: queueURL),
              let list = try? JSONDecoder().decode([UploadQueueItem].self, from: d) else { return }
        var map: [UInt32: UploadQueueItem] = [:]
        for var item in list {
            // Any upload interrupted mid-flight when the app terminated becomes pending again
            if case .uploading = item.status { item.status = .pending }
            map[item.recordingId] = item
        }
        items = map
    }

    private func save() {
        let list = Array(items.values).sorted { $0.enqueuedAt < $1.enqueuedAt }
        if let d = try? JSONEncoder().encode(list) {
            try? d.write(to: queueURL, options: .atomic)
        }
    }

    #if DEMO || DEBUG || os(iOS)
    func demoSeed(_ seed: [UploadQueueItem], activeProgress: [UInt32: Double] = [:]) {
        items = Dictionary(uniqueKeysWithValues: seed.map { ($0.recordingId, $0) })
        progress = activeProgress
    }
    #endif
}
