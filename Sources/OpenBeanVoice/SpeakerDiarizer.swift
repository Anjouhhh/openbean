// SPDX-License-Identifier: Apache-2.0

import Foundation

/// 离线多说话人分离（Speaker Diarization）：
/// 复用 `3dspeaker CAM++` 算好的每句声纹窗口，用平均连接层次聚类区分不同说话人。
/// - 编号 `0` 始终保留给已登记的佩戴者本人（未登记/未匹配时不分配 0）。
/// - 其他说话人按在录音里首次出现的顺序依次编号为 `1, 2, 3…`。
public enum SpeakerDiarizer {
    /// 余弦距离 ≤ 0.55（相似度 ≥ 0.45）合并为同一说话人
    public static let defaultDistance: Float = 0.55
    /// 至少这么长（秒）的句子才独立参与聚类
    public static let minSentenceSeconds: Double = 0.8
    /// 孤立单句簇与多句簇的余弦相似度 ≥ 0.35 时并入最近的大簇，减少噪声碎片说话人
    public static let outlierMergeSimilarity: Float = 0.35

    /// 对整条录音做说话人聚类，返回与 `times` 等长的说话人编号数组（nil 表示无法判定）。
    public static func cluster(
        windows: SpeakerWindows,
        times: [(start: Double, end: Double)],
        wearerVector: [Float]? = nil,
        isWearer: [Bool?]? = nil,
        maxDistance: Float = defaultDistance
    ) -> [Int?] {
        let count = times.count
        guard count > 0, windows.dim > 0 else { return Array(repeating: nil, count: count) }

        // 1. 按句子聚合窗口下标
        var bySentence: [[Int]] = Array(repeating: [], count: count)
        for idx in 0..<windows.count {
            let s = Int(windows.sentence[idx])
            if s >= 0 && s < count {
                bySentence[s].append(idx)
            }
        }

        // 2. 筛选达到最小时长且有窗口的句子，计算归一化均值向量
        let dim = windows.dim
        var eligible: [Int] = []
        var flat: [Float] = []
        for i in 0..<count {
            let dur = times[i].end - times[i].start
            guard dur >= minSentenceSeconds, !bySentence[i].isEmpty else { continue }
            var sum = [Float](repeating: 0, count: dim)
            for wi in bySentence[i] {
                let v = windows.vector(wi)
                for (d, val) in v.enumerated() { sum[d] += val }
            }
            eligible.append(i)
            flat.append(contentsOf: SpeakerMath.normalized(sum))
        }

        guard !eligible.isEmpty else { return Array(repeating: nil, count: count) }

        // 3. 层次聚类
        var rawLabels: [Int]
        if eligible.count == 1 {
            rawLabels = [0]
        } else {
            rawLabels = SpeakerID.averageLinkage(flat, dim: dim, count: eligible.count, maxDistance: maxDistance)
        }

        // 4. 计算各簇中心与大小，合并与多句大簇够像的孤立单句簇
        func buildStats(_ labels: [Int]) -> (centroids: [Int: [Float]], sizes: [Int: Int]) {
            var sums: [Int: [Float]] = [:]
            var sizes: [Int: Int] = [:]
            for (k, c) in labels.enumerated() {
                var acc = sums[c] ?? [Float](repeating: 0, count: dim)
                let base = k * dim
                for d in 0..<dim { acc[d] += flat[base + d] }
                sums[c] = acc
                sizes[c, default: 0] += 1
            }
            var centroids: [Int: [Float]] = [:]
            for (c, s) in sums {
                centroids[c] = SpeakerMath.normalized(s)
            }
            return (centroids, sizes)
        }

        var stats = buildStats(rawLabels)
        let multiClusters = stats.sizes.filter { $0.value > 1 }.map(\.key)
        if !multiClusters.isEmpty && stats.sizes.count > 1 {
            var remap: [Int: Int] = [:]
            for (c, size) in stats.sizes where size == 1 {
                guard let cv = stats.centroids[c] else { continue }
                var bestTarget: Int?
                var bestSim: Float = outlierMergeSimilarity
                for m in multiClusters {
                    guard let mv = stats.centroids[m] else { continue }
                    let sim = SpeakerMath.dot(cv, mv)
                    if sim >= bestSim {
                        bestSim = sim
                        bestTarget = m
                    }
                }
                if let bestTarget { remap[c] = bestTarget }
            }
            if !remap.isEmpty {
                rawLabels = rawLabels.map { remap[$0] ?? $0 }
                stats = buildStats(rawLabels)
            }
        }

        // 5. 确定哪些簇属于佩戴者（编号 0），其余按首次出现顺序编号 1, 2, 3…
        var clusterMembers: [Int: [Int]] = [:]
        var firstSeen: [Int: Int] = [:]
        for (k, c) in rawLabels.enumerated() {
            let sIdx = eligible[k]
            clusterMembers[c, default: []].append(sIdx)
            if firstSeen[c] == nil || sIdx < firstSeen[c]! {
                firstSeen[c] = sIdx
            }
        }

        var finalID: [Int: Int] = [:]
        let normWearer = wearerVector.map(SpeakerMath.normalized)
        for c in clusterMembers.keys {
            var isMe = false
            if let normWearer, let cv = stats.centroids[c], SpeakerMath.dot(cv, normWearer) >= SpeakerID.windowThreshold {
                isMe = true
            } else if let isWearer, let members = clusterMembers[c], !members.isEmpty {
                let valid = members.filter { $0 < isWearer.count }
                let yesCount = valid.filter { isWearer[$0] == true }.count
                if !valid.isEmpty && yesCount * 2 > valid.count {
                    isMe = true
                }
            }
            if isMe { finalID[c] = 0 }
        }

        var nextOther = 1
        let otherClusters = clusterMembers.keys
            .filter { finalID[$0] == nil }
            .sorted { (firstSeen[$0] ?? Int.max) < (firstSeen[$1] ?? Int.max) }
        for c in otherClusters {
            finalID[c] = nextOther
            nextOther += 1
        }

        var out: [Int?] = Array(repeating: nil, count: count)
        for (k, c) in rawLabels.enumerated() {
            out[eligible[k]] = finalID[c]
        }

        // 6. 短句 / 无窗口句继承前后邻近句子的说话人
        let initial = out
        for i in 0..<count where initial[i] == nil {
            let prev = (0..<i).reversed().first { initial[$0] != nil }
            let next = ((i + 1)..<count).first { initial[$0] != nil }
            let prevGap = prev.map { times[i].start - times[$0].end } ?? .infinity
            let nextGap = next.map { times[$0].start - times[i].end } ?? .infinity
            if let p = prev, let n = next,
               prevGap <= SpeakerID.neighbourGap, nextGap <= SpeakerID.neighbourGap,
               initial[p] == initial[n] {
                out[i] = initial[p]
            } else if let p = prev, prevGap <= 2.5, (next == nil || prevGap <= nextGap) {
                out[i] = initial[p]
            } else if let n = next, nextGap <= 2.5 {
                out[i] = initial[n]
            }
        }
        return out
    }
}
