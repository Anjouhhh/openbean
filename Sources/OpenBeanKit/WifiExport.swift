// SPDX-License-Identifier: Apache-2.0

import Foundation

public struct SoftAPEndpoint: CustomStringConvertible, Equatable, Sendable {
    public let ip: String
    public let port: Int

    public init(ip: String, port: Int) {
        self.ip = ip
        self.port = port
    }
    public var description: String { "\(ip):\(port)" }

    /// BLE 回包 1A/05：IP 在第 9–12 字节（倒序），端口在 13–14（小端）。
    public init?(frame r: [UInt8]) {
        guard r.count >= 15, (r[4] & 0x0F) == 1 else { return nil }
        ip = "\(r[12]).\(r[11]).\(r[10]).\(r[9])"
        port = Int(r[13]) | Int(r[14]) << 8
        guard port > 0 else { return nil }
    }
}

/// Offline BLE-only build: Wi-Fi SoftAP transport is disabled while preserving API compatibility.
public final class WifiExport: NSObject, TransferChannel, @unchecked Sendable {
    private let q = DispatchQueue(label: "d3200.wifi")
    public private(set) var rxBytes = 0
    public var log: (String) -> Void = { _ in }
    public var connectAttempts = 0
    public var onPacket: ((Packet) -> Void)?

    public init(endpoint: SoftAPEndpoint, crypto: SessionCrypto) {
        super.init()
    }

    public func connect(attempts: Int = 3) async throws {
        throw WifiSyncError.unreachable
    }

    public func pull(_ file: RecordingFile, maxSeconds: Double? = nil, idle: Double = 20,
                     progress: (Int, Int, Double) async -> Void) async throws -> Transfer {
        throw WifiSyncError.unreachable
    }

    public func sync<T>(_ body: () throws -> T) rethrows -> T { try q.sync(execute: body) }

    public var isConnected: Bool { false }

    public func download(_ file: RecordingFile, spool: FrameSpool, idle: Double = 20,
                         shouldCancel: @escaping () async -> Bool = { false },
                         progress: @escaping (DownloadProgress) async -> Void) async throws -> DownloadResult {
        throw WifiSyncError.unreachable
    }

    public func close() async {}
}
