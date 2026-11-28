import Foundation

/// 原子读写配额快照、14 天去重历史记录、配置及本地日志活跃邮箱识别
public struct QuotaStore: Sendable {
    public struct DetectedLogEmail: Sendable, Equatable {
        public let email: String
        public let timestamp: Date

        public init(email: String, timestamp: Date) {
            self.email = email
            self.timestamp = timestamp
        }
    }

    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    // MARK: - ISO8601 解析/格式化

    public static func parseISO8601(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: string) {
            return d
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    public static func formatISO8601(_ date: Date) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fmt.string(from: date)
    }

    // MARK: - JSON 编解码

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            if let date = Self.parseISO8601(str) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
        }
        return decoder
    }

    private func makeEncoder(pretty: Bool = true) -> JSONEncoder {
        let encoder = JSONEncoder()
        var fmt: JSONEncoder.OutputFormatting = [.sortedKeys]
        if pretty {
            fmt.insert(.prettyPrinted)
        }
        encoder.outputFormatting = fmt
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Self.formatISO8601(date))
        }
        return encoder
    }

    // MARK: - 原子文件写入

    public func atomicWrite(_ data: Data, to targetURL: URL) throws {
        let dir = targetURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tempURL = dir.appendingPathComponent(".\(targetURL.lastPathComponent).tmp.\(UUID().uuidString)")
        try data.write(to: tempURL, options: .atomic)
        let fm = FileManager.default
        if fm.fileExists(atPath: targetURL.path) {
            _ = try fm.replaceItemAt(targetURL, withItemAt: tempURL, backupItemName: nil, options: [])
        } else {
            try fm.moveItem(at: tempURL, to: targetURL)
        }
    }

    // MARK: - Config

    public func loadConfig() -> AppConfig {
        guard let data = try? Data(contentsOf: paths.configFile),
              let decoded = try? makeDecoder().decode(AppConfig.self, from: data) else {
            return AppConfig()
        }
        return decoded
    }

    public func saveConfig(_ config: AppConfig) throws {
        try paths.ensureAppSupportDirectory()
        let data = try makeEncoder(pretty: true).encode(config)
        try atomicWrite(data, to: paths.configFile)
    }

    // MARK: - Alert State

    public func loadAlertState() -> AlertState {
        guard let data = try? Data(contentsOf: paths.alertStateFile),
              let decoded = try? makeDecoder().decode(AlertState.self, from: data) else {
            return AlertState()
        }
        return decoded
    }

    public func saveAlertState(_ state: AlertState) throws {
        try paths.ensureAppSupportDirectory()
        let data = try makeEncoder(pretty: true).encode(state)
        try atomicWrite(data, to: paths.alertStateFile)
    }

    // MARK: - Official Quota

    public func loadOfficialQuota() -> OfficialQuotaStoreData {
        guard let data = try? Data(contentsOf: paths.officialQuotaFile),
              let decoded = try? makeDecoder().decode(OfficialQuotaStoreData.self, from: data) else {
            return OfficialQuotaStoreData()
        }
        return decoded
    }

    public func saveOfficialQuota(_ store: OfficialQuotaStoreData) throws {
        try paths.ensureAppSupportDirectory()
        let data = try makeEncoder(pretty: true).encode(store)
        try atomicWrite(data, to: paths.officialQuotaFile)
    }

    /// 删除指定账号的本地快照记录
    public func removeAccount(email: String) throws {
        var store = loadOfficialQuota()
        guard store.accounts.removeValue(forKey: email) != nil else { return }
        if store.activeEmail == email {
            store.activeEmail = store.accounts.values
                .sorted { $0.lastSeenAt > $1.lastSeenAt }
                .first?.email
        }
        try saveOfficialQuota(store)
    }

    // MARK: - Quota History (JSONL, 保留最近 14 天)

    public func loadHistory(limitDays: Int = 14, now: Date = Date()) -> [QuotaHistoryPoint] {
        guard let content = try? String(contentsOf: paths.quotaHistoryFile, encoding: .utf8) else {
            return []
        }
        let cutoff = now.addingTimeInterval(-Double(limitDays) * 86400.0)
        let decoder = makeDecoder()
        var points: [QuotaHistoryPoint] = []
        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let lineData = line.data(using: .utf8),
                  let point = try? decoder.decode(QuotaHistoryPoint.self, from: lineData),
                  point.timestamp >= cutoff else {
                continue
            }
            points.append(point)
        }
        return points
    }

    private func saveHistory(_ points: [QuotaHistoryPoint]) throws {
        try paths.ensureAppSupportDirectory()
        let encoder = makeEncoder(pretty: false)
        var lines: [String] = []
        lines.reserveCapacity(points.count)
        for point in points {
            let data = try encoder.encode(point)
            if let str = String(data: data, encoding: .utf8) {
                lines.append(str)
            }
        }
        let joined = lines.isEmpty ? "" : (lines.joined(separator: "\n") + "\n")
        try atomicWrite(Data(joined.utf8), to: paths.quotaHistoryFile)
    }

    // MARK: - 接收 statusLine 载荷

    public struct IngestResult: Sendable, Equatable {
        public let email: String
        public let hasQuotaBuckets: Bool
        public let accountState: AccountQuotaState
    }

    /// 消费来自 agy statusLine 的 JSON；若 quota 为空，绝不覆盖已有有效桶快照
    @discardableResult
    public func ingestStatusLinePayload(_ rawData: Data, now: Date = Date()) throws -> IngestResult? {
        guard !rawData.isEmpty else { return nil }
        let payload = try makeDecoder().decode(RawStatusLinePayload.self, from: rawData)

        let rawEmail = payload.email?.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = (rawEmail?.isEmpty == false) ? rawEmail! : (detectActiveEmailFromLogs() ?? "default")

        var store = loadOfficialQuota()
        let existing = store.accounts[email]

        var mappedBuckets: [QuotaBucketSnapshot] = []
        if let quotaDict = payload.quota, !quotaDict.isEmpty {
            let sortedKeys = quotaDict.keys.sorted()
            for key in sortedKeys {
                guard let rawBucket = quotaDict[key] else { continue }
                let parsedResetTime: Date?
                if let explicit = Self.parseISO8601(rawBucket.resetTime),
                   explicit.timeIntervalSince1970 > QuotaBucketSnapshot.validEpochThreshold {
                    parsedResetTime = explicit
                } else if let sec = rawBucket.resetInSeconds, sec > 0 {
                    parsedResetTime = now.addingTimeInterval(sec)
                } else {
                    parsedResetTime = nil
                }

                mappedBuckets.append(
                    QuotaBucketSnapshot(
                        id: key,
                        displayName: QuotaBucketSnapshot.localizedDisplayName(for: key),
                        remainingFraction: rawBucket.remainingFraction,
                        remainingAmount: rawBucket.remainingAmount,
                        resetTime: parsedResetTime,
                        resetInSecondsAtCapture: rawBucket.resetInSeconds,
                        disabled: rawBucket.disabled ?? false
                    )
                )
            }
        }

        let hasQuota = !mappedBuckets.isEmpty
        let updatedAccount = AccountQuotaState(
            email: email,
            planTier: payload.planTier ?? existing?.planTier,
            buckets: hasQuota ? mappedBuckets : (existing?.buckets ?? []),
            capturedAt: hasQuota ? now : (existing?.capturedAt ?? now),
            lastSeenAt: now,
            cliVersion: payload.version ?? existing?.cliVersion,
            lastModelDisplayName: payload.model?.displayName ?? existing?.lastModelDisplayName,
            lastCostUSD: payload.cost?.totalUSD ?? existing?.lastCostUSD
        )

        store.activeEmail = email
        store.accounts[email] = updatedAccount
        try saveOfficialQuota(store)

        if hasQuota {
            try appendDeduplicatedHistory(email: email, buckets: mappedBuckets, now: now)
        }

        return IngestResult(email: email, hasQuotaBuckets: hasQuota, accountState: updatedAccount)
    }

    private func appendDeduplicatedHistory(email: String, buckets: [QuotaBucketSnapshot], now: Date) throws {
        var history = loadHistory(limitDays: 14, now: now)
        var added = false

        for bucket in buckets where !bucket.disabled {
            let last = history.last { $0.email == email && $0.bucketId == bucket.id }
            let shouldAppend: Bool
            if let last {
                let elapsed = now.timeIntervalSince(last.timestamp)
                let fracDiff = abs((bucket.remainingFraction ?? -1.0) - (last.remainingFraction ?? -1.0))
                let amountChanged = bucket.remainingAmount != last.remainingAmount
                shouldAppend = elapsed >= 300.0 || fracDiff >= 0.001 || amountChanged
            } else {
                shouldAppend = true
            }

            if shouldAppend {
                history.append(
                    QuotaHistoryPoint(
                        timestamp: now,
                        email: email,
                        bucketId: bucket.id,
                        remainingFraction: bucket.remainingFraction,
                        remainingAmount: bucket.remainingAmount,
                        resetTime: bucket.resetTime
                    )
                )
                added = true
            }
        }

        if added {
            try saveHistory(history)
        }
    }

    // MARK: - 从本地日志识别最新鉴权邮箱（按行内真实鉴权时间，不受文件 mtime 心跳漂移影响）

    /// 同时扫描 CLI 与 Orca 隔离会话日志目录，解析各文件 `applyAuthResult: email=` 行内真实时间戳，
    /// 返回最近一次鉴权登录的邮箱及其真实鉴权时间（绝不以文件 mtime 冒充活跃时间，避免旧长连接心跳引起账号漂移）。
    public func detectLatestActiveEmailFromLogs(now: Date = Date()) -> DetectedLogEmail? {
        let fm = FileManager.default
        let logDirs = [paths.cliLogDir, paths.orcaChatLogDir]
        var seenDirs = Set<String>()
        var seenFiles = Set<String>()
        var candidateFiles: [(url: URL, created: Date, mtime: Date)] = []

        for dir in logDirs {
            let canonical = dir.standardizedFileURL.path
            guard seenDirs.insert(canonical).inserted else { continue }
            guard let entries = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            let allLogs = entries.compactMap { url -> (url: URL, created: Date, mtime: Date)? in
                let name = url.lastPathComponent
                guard name.hasSuffix(".log"),
                      name.hasPrefix("acp-server-") || name.hasPrefix("cli-") else {
                    return nil
                }
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey, .isRegularFileKey])
                guard values?.isRegularFile == true else { return nil }
                let mtime = values?.contentModificationDate ?? Date.distantPast
                let created = values?.creationDate ?? mtime
                return (url, created, mtime)
            }

            // 取按文件名（启动时间）最新的 10 个 + 按 mtime 最新的 10 个，既覆盖新启动会话也覆盖长连接内重新登录
            let byName = allLogs.sorted { $0.url.lastPathComponent > $1.url.lastPathComponent }.prefix(10)
            let byMtime = allLogs.sorted { $0.mtime > $1.mtime }.prefix(10)

            for item in Array(byName) + Array(byMtime) {
                let path = item.url.standardizedFileURL.path
                if seenFiles.insert(path).inserted {
                    candidateFiles.append(item)
                }
            }
        }

        let marker = "applyAuthResult: email="
        var latestDetected: DetectedLogEmail?

        for item in candidateFiles {
            guard let text = try? String(contentsOf: item.url, encoding: .utf8) else { continue }
            let inferredYear = Self.extractYearFromLogFilename(item.url.lastPathComponent)
            text.enumerateLines { line, _ in
                guard let range = line.range(of: marker) else { return }
                let tail = line[range.upperBound...]
                let emailPart = tail.prefix { ch in
                    ch != "," && ch != " " && ch != "\t" && ch != "\r"
                }
                let candidate = String(emailPart).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !candidate.isEmpty && candidate.contains("@") else { return }

                let authTime = Self.parseGlogTimestamp(line: line, preferredYear: inferredYear, now: now) ?? item.created
                if let existing = latestDetected {
                    if authTime > existing.timestamp {
                        latestDetected = DetectedLogEmail(email: candidate, timestamp: authTime)
                    }
                } else {
                    latestDetected = DetectedLogEmail(email: candidate, timestamp: authTime)
                }
            }
        }
        return latestDetected
    }

    public func detectActiveEmailFromLogs() -> String? {
        detectLatestActiveEmailFromLogs()?.email
    }

    /// 从日志文件名（如 `cli-20261129_072558.log`）提取 4 位年份
    private static func extractYearFromLogFilename(_ filename: String) -> Int? {
        let chars = Array(filename)
        guard chars.count >= 8 else { return nil }
        for i in 0...(chars.count - 8) {
            if chars[i] == "2", chars[i + 1] == "0",
               chars[i + 2].isNumber, chars[i + 3].isNumber,
               chars[i + 4].isNumber, chars[i + 5].isNumber,
               chars[i + 6].isNumber, chars[i + 7].isNumber {
                if let year = Int(String(chars[i..<(i + 4)])), year >= 2020 && year <= 2100 {
                    return year
                }
            }
        }
        return nil
    }

    /// 解析 glog 行首时间戳，格式如 `I1129 07:25:58.656255 ...`
    public static func parseGlogTimestamp(line: String, preferredYear: Int? = nil, now: Date = Date()) -> Date? {
        guard line.count >= 15 else { return nil }
        let chars = Array(line)
        let level = chars[0]
        guard level == "I" || level == "W" || level == "E" || level == "F" else { return nil }
        guard chars[5] == " ", chars[8] == ":", chars[11] == ":" else { return nil }

        guard let month = Int(String(chars[1...2])),
              let day = Int(String(chars[3...4])),
              let hour = Int(String(chars[6...7])),
              let minute = Int(String(chars[9...10])),
              let second = Int(String(chars[12...13])) else {
            return nil
        }

        var nanosecond = 0
        if chars.count > 15 && chars[14] == "." {
            var idx = 15
            var fracStr = ""
            while idx < chars.count && chars[idx].isNumber && fracStr.count < 9 {
                fracStr.append(chars[idx])
                idx += 1
            }
            if !fracStr.isEmpty {
                let padded = fracStr.padding(toLength: 9, withPad: "0", startingAt: 0)
                nanosecond = Int(padded) ?? 0
            }
        }

        let calendar = Calendar.current
        let baseYear = preferredYear ?? calendar.component(.year, from: now)
        var comps = DateComponents()
        comps.calendar = calendar
        comps.timeZone = calendar.timeZone
        comps.year = baseYear
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        comps.nanosecond = nanosecond

        guard let parsed = calendar.date(from: comps) else { return nil }
        // 若未从文件名拿到年份且解析出跨年未来时间，则回退一年
        if preferredYear == nil && parsed.timeIntervalSince(now) > 86_400 {
            comps.year = baseYear - 1
            return calendar.date(from: comps) ?? parsed
        }
        return parsed
    }
}
