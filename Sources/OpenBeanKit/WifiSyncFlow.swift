// SPDX-License-Identifier: Apache-2.0

import Foundation

public protocol HotspotJoining: AnyObject {
    func join(ssid: String, password: String, device: SoftAPEndpoint) async throws
    func leave(ssid: String, device: SoftAPEndpoint) async
}

public protocol WifiTransport: AnyObject {
    func open() async throws
    func fetch(_ file: RecordingFile, spool: FrameSpool, shouldCancel: @escaping () async -> Bool,
               progress: @escaping (DownloadProgress) async -> Void) async throws -> DownloadResult
    func close() async
}

extension WifiExport: WifiTransport {
    public func open() async throws { try await connect(attempts: connectAttempts) }
    public func fetch(_ file: RecordingFile, spool: FrameSpool, shouldCancel: @escaping () async -> Bool,
                      progress: @escaping (DownloadProgress) async -> Void) async throws -> DownloadResult {
        try await download(file, spool: spool, idle: 20, shouldCancel: shouldCancel, progress: progress)
    }
}

public enum WifiSyncError: Error, Equatable, CustomStringConvertible {
    case noAddress
    case userDenied
    case joinFailed(String)
    case notOnHotspot
    case localNetworkDenied
    case unreachable
    case cancelled
    case dropped

    public var description: String {
        switch self {
        case .noAddress: return "no Wi‑Fi address from the recorder"
        case .userDenied: return "Joining the recorder's Wi‑Fi was cancelled"
        case let .joinFailed(why): return "couldn't join the recorder's Wi‑Fi: \(why)"
        case .notOnHotspot: return "not on the recorder's Wi‑Fi"
        case .localNetworkDenied: return "Local Network access is off"
        case .unreachable: return "Wi‑Fi sync is disabled in this BLE-only build"
        case .cancelled: return "cancelled"
        case .dropped: return "the Wi‑Fi connection dropped"
        }
    }
}

public enum WifiSyncStep: Equatable, Sendable {
    case openingHotspot
    case joining
    case connecting
    case downloading(index: Int, count: Int, percent: Int)
    case leaving
    case waitingForBluetooth
}

public struct WifiSyncFlow {
    public static let defaultSSID = ""
    public static let defaultPassword = ""

    public var openHotspot: () async throws -> SoftAPEndpoint
    public var joiner: HotspotJoining
    public var makeTransport: (SoftAPEndpoint) -> WifiTransport
    public var ssid: String
    public var password: String
    public var settle: Double = 10
    public var log: (String) -> Void = { _ in }
    public var sleep: (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    public var now: () -> Date = Date.init

    public init(openHotspot: @escaping () async throws -> SoftAPEndpoint, joiner: HotspotJoining,
                makeTransport: @escaping (SoftAPEndpoint) -> WifiTransport, ssid: String, password: String) {
        self.openHotspot = openHotspot
        self.joiner = joiner
        self.makeTransport = makeTransport
        self.ssid = ssid
        self.password = password
    }

    public enum Stage: Equatable, Sendable {
        case opening, joining, connecting, downloading, finished
    }

    public struct Report {
        public var endpoint: SoftAPEndpoint?
        public var files: [(id: UInt32, result: DownloadResult)] = []
        public var failure: Error?
        public var stage: Stage = .opening
        public var joined = false
        public var joinSeconds: Double?
    }

    public func run(files: [RecordingFile],
                    spool: (UInt32) async throws -> FrameSpool,
                    shouldCancel: @escaping () async -> Bool = { false },
                    step: @escaping (WifiSyncStep) async -> Void,
                    fileDone: (UInt32, DownloadResult, FrameSpool) async -> Void) async -> Report {
        var report = Report()
        report.failure = WifiSyncError.unreachable
        return report
    }
}

public enum WifiAdvice {
    public static let suggestAfterIOS: TimeInterval = 10 * 60

    public struct Estimate: Equatable, Sendable {
        public let bluetooth: Double
        public let wifi: Double
    }

    public static func estimate(durationsMs: [Double], bluetoothBytesPerSecond: Double) -> Estimate {
        let bytes = durationsMs.map { SyncEstimate.audioBytes(durationMs: $0) }
        let bt = bytes.reduce(0.0) { $0 + SyncEstimate.fileSeconds(bytes: $1, bytesPerSecond: bluetoothBytesPerSecond) }
        return Estimate(bluetooth: bt, wifi: bt)
    }

    public static func suggest(bluetoothSeconds: Double?, wifiSeconds: Double, threshold: TimeInterval = suggestAfterIOS) -> Bool {
        false
    }
}
