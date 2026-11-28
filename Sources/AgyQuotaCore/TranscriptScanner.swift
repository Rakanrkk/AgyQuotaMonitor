import Foundation

/// 增量只读扫描 Orca/CLI 与 Antigravity 桌面端的 transcript.jsonl，统计多窗口模型消耗
public actor TranscriptScanner {
    private struct CachedFile {
        var mtime: Date
        var fileSize: UInt64
        var byteOffset: UInt64
        var events: [UsageEvent]
    }

    private struct RawTranscriptLine: Decodable {
        var type: String?
        var createdAt: String?
        var model: String?
        var inputTokens: Int?
        var cacheReadTokens: Int?
        var outputTokens: Int?

        enum CodingKeys: String, CodingKey {
            case type
            case createdAt = "created_at"
            case model
            case inputTokens = "input_tokens"
            case cacheReadTokens = "cache_read_tokens"
            case outputTokens = "output_tokens"
        }
    }

    public let paths: AppPaths
    private var fileCache: [String: CachedFile] = [:]
    private let plannerMarker = Data("\"PLANNER_RESPONSE\"".utf8)

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    public func scan(now: Date = Date(), calibrationDate: Date? = nil) -> LocalUsageSnapshot {
        let cutoff8Days = now.addingTimeInterval(-8.0 * 86400.0)
        var activeFileKeys = Set<String>()
        var allEvents: [UsageEvent] = []
        var scannedCount = 0

        let roots: [(URL, UsageSource)] = [
            (paths.cliBrainDir, .orcaCLI),
            (paths.orcaChatBrainDir, .orcaCLI),
            (paths.desktopBrainDir, .desktopApp)
        ]

        let fm = FileManager.default
        var seenRoots = Set<String>()
        for (root, source) in roots {
            let canonicalRoot = root.standardizedFileURL.path
            guard seenRoots.insert(canonicalRoot).inserted else { continue }
            guard let subdirs = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for subdir in subdirs {
                let transcriptURL = subdir
                    .appendingPathComponent(".system_generated", isDirectory: true)
                    .appendingPathComponent("logs", isDirectory: true)
                    .appendingPathComponent("transcript.jsonl", isDirectory: false)

                guard let attrs = try? transcriptURL.resourceValues(forKeys: [
                    .isRegularFileKey,
                    .contentModificationDateKey,
                    .fileSizeKey
                ]),
                    attrs.isRegularFile == true,
                    let mtime = attrs.contentModificationDate,
                    let sizeInt = attrs.fileSize,
                    mtime >= cutoff8Days else {
                    continue
                }

                scannedCount += 1
                let fileSize = UInt64(max(0, sizeInt))
                let key = "\(source.rawValue)::\(transcriptURL.path)"
                activeFileKeys.insert(key)

                let events = loadEventsIncremental(
                    key: key,
                    url: transcriptURL,
                    source: source,
                    mtime: mtime,
                    fileSize: fileSize
                )
                allEvents.append(contentsOf: events)
            }
        }

        // 清理已移除或过期的缓存
        for existingKey in fileCache.keys where !activeFileKeys.contains(existingKey) {
            fileCache.removeValue(forKey: existingKey)
        }

        let start5h = now.addingTimeInterval(-5.0 * 3600.0)
        let calendar = Calendar.current
        let startToday = calendar.startOfDay(for: now)
        let start7d = calendar.date(byAdding: .day, value: -6, to: startToday) ?? now.addingTimeInterval(-7.0 * 86400.0)

        let stats5h = Self.aggregate(events: allEvents, from: start5h, to: now, mode: .fiveHours)
        let statsToday = Self.aggregate(events: allEvents, from: startToday, to: now, mode: .today)
        let stats7d = Self.aggregate(events: allEvents, from: start7d, to: now, mode: .sevenDays)

        let statsSinceCal: WindowUsageStats?
        if let calibrationDate {
            let filtered = allEvents.filter { $0.timestamp > calibrationDate }
            statsSinceCal = Self.aggregate(events: filtered, from: calibrationDate, to: now, mode: .sinceCalibration)
        } else {
            statsSinceCal = nil
        }

        let latestEventTs = allEvents.map(\.timestamp).max()

        return LocalUsageSnapshot(
            last5Hours: stats5h,
            today: statsToday,
            last7Days: stats7d,
            sinceCalibration: statsSinceCal,
            scannedFilesCount: scannedCount,
            lastScannedAt: now,
            latestEventTimestamp: latestEventTs
        )
    }

    private func loadEventsIncremental(
        key: String,
        url: URL,
        source: UsageSource,
        mtime: Date,
        fileSize: UInt64
    ) -> [UsageEvent] {
        var cached = fileCache[key]
        if let cached, cached.mtime == mtime && cached.fileSize == fileSize {
            return cached.events
        }

        var startOffset: UInt64 = 0
        var existingEvents: [UsageEvent] = []
        if let cached, fileSize >= cached.byteOffset {
            startOffset = cached.byteOffset
            existingEvents = cached.events
        }

        guard fileSize > startOffset else {
            if let cached {
                var updated = cached
                updated.mtime = mtime
                updated.fileSize = fileSize
                fileCache[key] = updated
                return updated.events
            }
            return []
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return existingEvents
        }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: startOffset)
            let chunk = try handle.readToEnd() ?? Data()
            guard !chunk.isEmpty else { return existingEvents }

            // 仅处理到最后一个换行符，防止读到写入中的半行 JSON
            guard let lastNewlineIndex = chunk.lastIndex(of: 0x0A) else {
                return existingEvents
            }

            let completeSliceEnd = lastNewlineIndex + 1
            let completeData = chunk[..<completeSliceEnd]
            let newOffset = startOffset + UInt64(completeSliceEnd)

            let decoder = JSONDecoder()
            var start = completeData.startIndex
            while start < completeData.endIndex {
                let nextNewline = completeData[start...].firstIndex(of: 0x0A) ?? completeData.endIndex
                let lineData = completeData[start..<nextNewline]
                start = nextNewline < completeData.endIndex ? completeData.index(after: nextNewline) : completeData.endIndex

                guard !lineData.isEmpty, lineData.range(of: plannerMarker) != nil else {
                    continue
                }
                guard let parsed = try? decoder.decode(RawTranscriptLine.self, from: Data(lineData)),
                      parsed.type == "PLANNER_RESPONSE",
                      let ts = QuotaStore.parseISO8601(parsed.createdAt) else {
                    continue
                }
                let model = parsed.model ?? ""
                let input = parsed.inputTokens ?? 0
                let cache = parsed.cacheReadTokens ?? 0
                let output = parsed.outputTokens ?? 0
                if model.isEmpty && input == 0 && output == 0 {
                    continue
                }
                existingEvents.append(
                    UsageEvent(
                        timestamp: ts,
                        source: source,
                        model: model,
                        group: ModelClassifier.classify(model),
                        inputTokens: input,
                        cacheReadTokens: cache,
                        outputTokens: output
                    )
                )
            }

            cached = CachedFile(
                mtime: mtime,
                fileSize: fileSize,
                byteOffset: newOffset,
                events: existingEvents
            )
            fileCache[key] = cached
            return existingEvents
        } catch {
            return existingEvents
        }
    }

    // MARK: - 统计与分桶聚合

    public enum AggregationMode: Sendable {
        case fiveHours
        case today
        case sevenDays
        case sinceCalibration
    }

    public static func aggregate(
        events: [UsageEvent],
        from start: Date,
        to end: Date,
        mode: AggregationMode
    ) -> WindowUsageStats {
        let filtered = events.filter { $0.timestamp >= start && $0.timestamp <= end }
        var totalIn = 0
        var totalCache = 0
        var totalFresh = 0
        var totalOut = 0
        var byGroup: [ModelGroup: GroupUsageSummary] = [:]
        var bySource: [UsageSource: SourceUsageSummary] = [:]

        for ev in filtered {
            totalIn += ev.totalInputTokens
            totalCache += ev.cacheReadTokens
            totalFresh += ev.freshInputTokens
            totalOut += ev.outputTokens

            var grp = byGroup[ev.group] ?? GroupUsageSummary()
            grp.invocations += 1
            grp.inputTokens += ev.totalInputTokens
            grp.cacheReadTokens += ev.cacheReadTokens
            grp.freshInputTokens += ev.freshInputTokens
            grp.outputTokens += ev.outputTokens
            grp.totalTokens += ev.totalTokens
            byGroup[ev.group] = grp

            var src = bySource[ev.source] ?? SourceUsageSummary()
            src.invocations += 1
            src.totalTokens += ev.totalTokens
            bySource[ev.source] = src
        }

        let totalAll = totalIn + totalOut
        let hitRate = totalIn > 0 ? Double(totalCache) / Double(totalIn) : 0.0
        let buckets = buildChartBuckets(events: filtered, from: start, to: end, mode: mode)

        return WindowUsageStats(
            invocations: filtered.count,
            inputTokens: totalIn,
            cacheReadTokens: totalCache,
            freshInputTokens: totalFresh,
            outputTokens: totalOut,
            totalTokens: totalAll,
            cacheHitRate: hitRate,
            byGroup: byGroup,
            bySource: bySource,
            chartBuckets: buckets
        )
    }

    private static func buildChartBuckets(
        events: [UsageEvent],
        from start: Date,
        to end: Date,
        mode: AggregationMode
    ) -> [UsageChartBucket] {
        let calendar = Calendar.current
        let labelFmt = DateFormatter()
        labelFmt.locale = Locale(identifier: "zh_CN")

        switch mode {
        case .fiveHours:
            // 5 小时按 20 分钟切分为 15 桶
            let step: TimeInterval = 20 * 60
            labelFmt.dateFormat = "HH:mm"
            var buckets: [UsageChartBucket] = []
            for idx in 0..<15 {
                let bStart = start.addingTimeInterval(Double(idx) * step)
                let bEnd = bStart.addingTimeInterval(step)
                let slice = events.filter { $0.timestamp >= bStart && (idx == 14 ? $0.timestamp <= end : $0.timestamp < bEnd) }
                buckets.append(makeBucket(start: bStart, label: labelFmt.string(from: bStart), events: slice))
            }
            return buckets

        case .today:
            labelFmt.dateFormat = "HH"
            let currentHour = calendar.component(.hour, from: end)
            var buckets: [UsageChartBucket] = []
            for hour in 0...max(0, currentHour) {
                guard let bStart = calendar.date(byAdding: .hour, value: hour, to: start),
                      let bEnd = calendar.date(byAdding: .hour, value: 1, to: bStart) else { continue }
                let slice = events.filter { $0.timestamp >= bStart && $0.timestamp < bEnd }
                buckets.append(makeBucket(start: bStart, label: labelFmt.string(from: bStart), events: slice))
            }
            return buckets

        case .sevenDays:
            labelFmt.dateFormat = "MM/dd"
            var buckets: [UsageChartBucket] = []
            for dayOffset in 0..<7 {
                guard let bStart = calendar.date(byAdding: .day, value: dayOffset, to: start),
                      let bEnd = calendar.date(byAdding: .day, value: 1, to: bStart) else { continue }
                let slice = events.filter { $0.timestamp >= bStart && $0.timestamp < bEnd }
                buckets.append(makeBucket(start: bStart, label: labelFmt.string(from: bStart), events: slice))
            }
            return buckets

        case .sinceCalibration:
            return []
        }
    }

    private static func makeBucket(start: Date, label: String, events: [UsageEvent]) -> UsageChartBucket {
        var fresh = 0
        var cache = 0
        var output = 0
        for ev in events {
            fresh += ev.freshInputTokens
            cache += ev.cacheReadTokens
            output += ev.outputTokens
        }
        return UsageChartBucket(
            bucketStart: start,
            label: label,
            freshInputTokens: fresh,
            cacheReadTokens: cache,
            outputTokens: output,
            invocations: events.count
        )
    }
}
