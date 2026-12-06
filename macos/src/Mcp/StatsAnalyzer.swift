import Foundation

enum StatsAnalyzer {
    static func analyze(_ allRuns: [RunRecord], filter: String) -> [String: Any] {
        let runs = filter.isEmpty ? allRuns : allRuns.filter { $0.animationId == filter }
        let reasons = counts(runs.map(\.exitReason), fallback: "unknown")
        let skips = runs.filter { $0.exitReason.lowercased() == "skipped" }.count
        let timeouts = runs.filter { $0.exitReason.lowercased() == "app-timeout" }.count
        let ready = runs.map(\.appReadyMs).filter { $0 >= 0 }.sorted()
        return [
            "count": runs.count, "runs": runs.map { $0.toDict() },
            "summary": [
                "appReadyMs": ["avg": rounded(average(ready.map(Double.init)), digits: 1),
                               "median": rounded(percentile(ready, 0.50), digits: 1),
                               "p95": rounded(percentile(ready, 0.95), digits: 1),
                               "max": ready.last ?? 0] as [String: Any],
                "avgDurationMs": rounded(average(runs.map { Double(max(0, $0.durationMs)) }), digits: 1),
                "skipRate": rounded(ratio(skips, runs.count), digits: 4),
                "skipCount": skips, "timeoutCount": timeouts,
                "fallbackCount": runs.filter(\.fallback).count,
                "byAnimation": counts(runs.map(\.animationId), fallback: AnimationCatalog.defaultId),
                "byMode": counts(runs.map(\.mode), fallback: "unknown"),
                "byTheme": counts(runs.map(\.theme), fallback: "unknown"),
                "byExitReason": reasons
            ],
            "recommendations": recommendations(Array(runs.suffix(20)))
        ]
    }

    private static func recommendations(_ runs: [RunRecord]) -> [[String: Any]] {
        guard !runs.isEmpty else { return [] }
        let n = runs.count
        let timeouts = runs.filter { $0.exitReason.lowercased() == "app-timeout" }.count
        let skips = runs.filter { $0.exitReason.lowercased() == "skipped" }.count
        let full = runs.filter { $0.mode.lowercased() == "full" }.count
        let ready = runs.map(\.appReadyMs).filter { $0 >= 0 }.sorted()
        let p95 = percentile(ready, 0.95)
        let frame = average(runs.map(\.avgFrameMs).filter { $0 > 0 })
        let compact = ["playback": ["playMode": "compact"]]
        var result: [[String: Any]] = []
        if ratio(timeouts, n) >= 0.20 {
            let suggested = Int(min(20000, max(4000, (p95 + 2000).rounded(.toNearestOrEven))))
            result.append(["id": "timeout-high", "level": "warn",
                           "text": "最近 \(n) 次冷启动中有 \(timeouts) 次等待应用超时，建议将 maxWaitForAppMs 调到 \(suggested)ms。",
                           "apply": ["readiness": ["maxWaitForAppMs": suggested]]])
        }
        if ratio(skips, n) >= 0.50 {
            result.append(["id": "skip-high", "level": "info", "apply": compact,
                           "text": "最近 \(n) 次冷启动跳过率达到 \(Int((ratio(skips, n) * 100).rounded()))%，建议改用精简模式（compact）。"])
        }
        if !ready.isEmpty && p95 < 1500 && ratio(full, n) >= 0.50 {
            result.append(["id": "fast-app", "level": "info", "apply": compact,
                           "text": "Antigravity 启动很快（P95 < 1500ms），可以改用精简模式（compact）。"])
        }
        if frame > 12 {
            result.append(["id": "slow-frames", "level": "warn",
                           "text": "近期平均帧耗时较高（\(String(format: "%.1f", frame))ms > 12ms），建议改用极简模式（minimal）或更换动画。"])
        }
        if let last = runs.last(where: \.fallback) {
            result.append(["id": "fallback", "level": "warn",
                           "text": "近期发生过动画出错兜底（当前记录：\(last.animationId)），请查看启动日志。"])
        }
        return result
    }

    private static func counts(_ keys: [String], fallback: String) -> [String: Int] {
        keys.reduce(into: [:]) { $0[$1.isEmpty ? fallback : $1, default: 0] += 1 }
    }

    private static func rounded(_ value: Double, digits: Int) -> Double {
        let scale = pow(10, Double(digits))
        return (value * scale).rounded(.toNearestOrEven) / scale
    }

    private static func ratio(_ count: Int, _ total: Int) -> Double {
        total == 0 ? 0 : Double(count) / Double(total)
    }

    private static func average(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    private static func percentile(_ sorted: [Int], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let index = p * Double(sorted.count - 1)
        let lower = Int(index.rounded(.down)), upper = Int(index.rounded(.up))
        return Double(sorted[lower]) + Double(sorted[upper] - sorted[lower]) * (index - Double(lower))
    }
}
