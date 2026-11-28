import Foundation

// MARK: - agy statusLine 原始输入结构体

/// 对应 agy CLI statusLine 经 stdin 传入的 JSON 结构
public struct RawStatusLinePayload: Codable, Sendable, Equatable {
    public var cwd: String?
    public var sessionId: String?
    public var conversationId: String?
    public var version: String?
    public var agentState: String?
    public var planTier: String?
    public var email: String?
    public var model: RawModelInfo?
    public var contextWindow: RawContextWindow?
    public var cost: RawCostInfo?
    public var quota: [String: RawQuotaBucket]?

    enum CodingKeys: String, CodingKey {
        case cwd
        case sessionId = "session_id"
        case conversationId = "conversation_id"
        case version
        case agentState = "agent_state"
        case planTier = "plan_tier"
        case email
        case model
        case contextWindow = "context_window"
        case cost
        case quota
    }
}

public struct RawModelInfo: Codable, Sendable, Equatable {
    public var id: String?
    public var displayName: String?
    public var effort: String?

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case effort
    }
}

public struct RawContextWindow: Codable, Sendable, Equatable {
    public var totalInputTokens: Int?
    public var totalOutputTokens: Int?
    public var contextWindowSize: Int?
    public var usedPercentage: Double?
    public var remainingPercentage: Double?

    enum CodingKeys: String, CodingKey {
        case totalInputTokens = "total_input_tokens"
        case totalOutputTokens = "total_output_tokens"
        case contextWindowSize = "context_window_size"
        case usedPercentage = "used_percentage"
        case remainingPercentage = "remaining_percentage"
    }
}

public struct RawCostInfo: Codable, Sendable, Equatable {
    public var totalUSD: Double?
    public var subagentUSD: Double?
    public var estimated: Bool?

    enum CodingKeys: String, CodingKey {
        case totalUSD = "total_usd"
        case subagentUSD = "subagent_usd"
        case estimated
    }
}

public struct RawQuotaBucket: Codable, Sendable, Equatable {
    public var remainingFraction: Double?
    public var remainingAmount: Double?
    public var resetTime: String?
    public var resetInSeconds: Double?
    public var disabled: Bool?

    enum CodingKeys: String, CodingKey {
        case remainingFraction = "remaining_fraction"
        case remainingAmount = "remaining_amount"
        case resetTime = "reset_time"
        case resetInSeconds = "reset_in_seconds"
        case disabled
    }
}

// MARK: - 额度模型池、周期窗口与菜单栏样式枚举

public enum QuotaPool: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case gemini = "Gemini"
    case claudeGPT = "Claude / GPT"
    case other = "其他"

    public var id: String { rawValue }
}

public enum QuotaWindow: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case fiveHour = "5h"
    case sevenDay = "7d"
    case other = "其他"

    public var id: String { rawValue }

    /// 窗口总时长（秒），用于计算 Pace 剩余时间基准线
    public var durationSeconds: TimeInterval? {
        switch self {
        case .fiveHour: return 5.0 * 3600.0
        case .sevenDay: return 7.0 * 86400.0
        case .other: return nil
        }
    }
}

public enum MenuBarRingStyle: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case splitHalf
    case openGauge
    case twinRings
    case ringPlusBar

    public var id: String { rawValue }

    public var code: String {
        switch self {
        case .splitHalf: return "E"
        case .openGauge: return "B"
        case .twinRings: return "C"
        case .ringPlusBar: return "D"
        }
    }

    public var title: String {
        switch self {
        case .splitHalf: return "E · 上下分裂圆环"
        case .openGauge: return "B · 270° 开口表盘环"
        case .twinRings: return "C · 并排双小环"
        case .ringPlusBar: return "D · 圆环 + 底部微条"
        }
    }

    public var subtitle: String {
        switch self {
        case .splitHalf: return "上半 5h / 下半 7d · 从右往左消耗 · 接缝柔化过渡"
        case .openGauge: return "单表盘环展示当前更紧缺周期"
        case .twinRings: return "左环 5h · 右环 7d 独立双环"
        case .ringPlusBar: return "上环 5h · 下方微条 7d"
        }
    }
}

public enum RingPoolPreference: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case lowest
    case geminiOnly
    case claudeGPTOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .lowest: return "自动（取更紧缺池）"
        case .geminiOnly: return "仅 Gemini"
        case .claudeGPTOnly: return "仅 Claude / GPT"
        }
    }
}

public struct RingMetrics: Sendable, Equatable {
    public var pct5h: Double?
    public var pct7d: Double?
    public var expired5h: Bool
    public var expired7d: Bool

    public init(
        pct5h: Double? = nil,
        pct7d: Double? = nil,
        expired5h: Bool = false,
        expired7d: Bool = false
    ) {
        self.pct5h = pct5h
        self.pct7d = pct7d
        self.expired5h = expired5h
        self.expired7d = expired7d
    }

    public var hasAnyValue: Bool {
        pct5h != nil || pct7d != nil
    }
}

// MARK: - 持久化额度快照模型

public struct QuotaBucketSnapshot: Codable, Sendable, Equatable, Identifiable {
    /// 用于过滤未开启计时时返回的 1970-01-01 哨兵时间戳
    public static let validEpochThreshold: TimeInterval = 86_400

    public var id: String
    public var displayName: String
    public var remainingFraction: Double?
    public var remainingAmount: Double?
    public var resetTime: Date?
    public var resetInSecondsAtCapture: Double?
    public var disabled: Bool

    public init(
        id: String,
        displayName: String,
        remainingFraction: Double? = nil,
        remainingAmount: Double? = nil,
        resetTime: Date? = nil,
        resetInSecondsAtCapture: Double? = nil,
        disabled: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.remainingFraction = remainingFraction
        self.remainingAmount = remainingAmount
        self.resetTime = resetTime
        self.resetInSecondsAtCapture = resetInSecondsAtCapture
        self.disabled = disabled
    }

    /// 归属模型池（Gemini / Claude·GPT / 其他）
    public var pool: QuotaPool {
        let lower = id.lowercased()
        if lower.hasPrefix("3p")
            || lower.contains("claude")
            || lower.contains("gpt")
            || lower.contains("partner")
            || lower.contains("third") {
            return .claudeGPT
        }
        if lower.contains("gemini") || lower.contains("flash") || lower.contains("pro") {
            return .gemini
        }
        return .other
    }

    /// 归属周期窗口（5h / 7d / 其他）
    public var window: QuotaWindow {
        let lower = id.lowercased()
        if lower.contains("5h") || lower.contains("five") {
            return .fiveHour
        }
        if lower.contains("weekly") || lower.contains("7d") || lower.contains("week") {
            return .sevenDay
        }
        return .other
    }

    /// 剩余百分比（0 ~ 100），若无 fraction 字段则返回 nil
    public var remainingPercent: Double? {
        guard let remainingFraction else { return nil }
        return max(0.0, min(100.0, remainingFraction * 100.0))
    }

    /// resetTime 是否为有效的真实重置时间戳（排除 1970-01-01 哨兵值）
    public var hasValidResetTime: Bool {
        guard let resetTime else { return false }
        return resetTime.timeIntervalSince1970 > Self.validEpochThreshold
    }

    /// 满额待机态（例如 3p-5h / 3p-weekly 满额未使用，reset_time 为 1970-01-01 或为空）
    public var isIdleFullWindow: Bool {
        guard !disabled, let frac = remainingFraction, frac >= 0.999 else {
            return false
        }
        return !hasValidResetTime
    }

    /// 判断捕获时的重置窗口是否已到期
    public func isResetWindowExpired(at now: Date) -> Bool {
        if isIdleFullWindow { return false }
        guard let resetTime, hasValidResetTime else { return false }
        return now >= resetTime
    }

    /// 距离重置还剩多少秒（最小为 0；无效哨兵时间返回 nil）
    public func secondsUntilReset(at now: Date) -> TimeInterval? {
        guard let resetTime, hasValidResetTime else { return nil }
        return max(0, resetTime.timeIntervalSince(now))
    }

    /// 本周期剩余时间比例（0 ~ 1），与剩余额度条同向对齐；满额待机或已到期返回 nil
    public func paceRemainingFraction(at now: Date) -> Double? {
        guard !disabled,
              !isIdleFullWindow,
              !isResetWindowExpired(at: now),
              let duration = window.durationSeconds,
              let remaining = secondsUntilReset(at: now),
              duration > 0 else {
            return nil
        }
        return max(0.0, min(1.0, remaining / duration))
    }

    /// 将 bucket ID 映射为易读的中文名称
    public static func localizedDisplayName(for id: String) -> String {
        let lower = id.lowercased()
        if lower.hasPrefix("3p") || lower.contains("claude") || lower.contains("gpt") || lower.contains("partner") || lower.contains("third") {
            if lower.contains("weekly") || lower.contains("7d") || lower.contains("week") {
                return "Claude / GPT 7d"
            }
            if lower.contains("5h") || lower.contains("five") {
                return "Claude / GPT 5h"
            }
            return "Claude / GPT"
        }
        if lower.contains("gemini") {
            if lower.contains("weekly") || lower.contains("7d") || lower.contains("week") {
                return "Gemini 7d"
            }
            if lower.contains("5h") || lower.contains("five") {
                return "Gemini 5h"
            }
            return "Gemini"
        }
        if lower.contains("flash") {
            return (lower.contains("weekly") || lower.contains("7d")) ? "Gemini Flash 7d" : "Gemini Flash"
        }
        if lower.contains("pro") {
            return (lower.contains("weekly") || lower.contains("7d")) ? "Gemini Pro 7d" : "Gemini Pro"
        }
        if lower.contains("credit") {
            return "AI Credits"
        }
        if lower.contains("5h") || lower.contains("five") {
            return "5h 窗口"
        }
        if lower.contains("weekly") || lower.contains("7d") {
            return "7d 窗口"
        }
        return id
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }
}

public struct AccountQuotaState: Codable, Sendable, Equatable, Identifiable {
    public var id: String { email }
    public var email: String
    public var planTier: String?
    public var buckets: [QuotaBucketSnapshot]
    public var capturedAt: Date
    public var lastSeenAt: Date
    public var cliVersion: String?
    public var lastModelDisplayName: String?
    public var lastCostUSD: Double?

    public init(
        email: String,
        planTier: String? = nil,
        buckets: [QuotaBucketSnapshot] = [],
        capturedAt: Date,
        lastSeenAt: Date,
        cliVersion: String? = nil,
        lastModelDisplayName: String? = nil,
        lastCostUSD: Double? = nil
    ) {
        self.email = email
        self.planTier = planTier
        self.buckets = buckets
        self.capturedAt = capturedAt
        self.lastSeenAt = lastSeenAt
        self.cliVersion = cliVersion
        self.lastModelDisplayName = lastModelDisplayName
        self.lastCostUSD = lastCostUSD
    }

    /// 紧凑套餐徽章文案（如 "Google AI Pro" -> "AI Pro"）
    public var compactTierLabel: String? {
        guard let raw = planTier?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if lower == "google ai pro" { return "AI Pro" }
        if lower == "google ai ultra" { return "AI Ultra" }
        if lower == "google ai plus" { return "AI Plus" }
        if lower == "google ai free" || lower == "free" { return "Free" }
        if raw.hasPrefix("Google ") {
            return String(raw.dropFirst("Google ".count))
        }
        return raw
    }

    public func bucket(pool: QuotaPool, window: QuotaWindow) -> QuotaBucketSnapshot? {
        buckets.first { $0.pool == pool && $0.window == window }
    }

    /// 非标准 Gemini / Claude·GPT 四桶之外的附加桶，防止丢数据
    public var extraBuckets: [QuotaBucketSnapshot] {
        buckets.filter { $0.pool == .other || $0.window == .other }
    }

    /// 最低未过期可用桶的剩余百分比
    public func lowestActivePercent(at now: Date) -> Double? {
        let validPercents = buckets
            .filter { !$0.disabled && !$0.isResetWindowExpired(at: now) }
            .compactMap(\.remainingPercent)
        return validPercents.min()
    }

    /// 按指定模型池策略提取用于菜单栏圆环展示的 5h / 7d 剩余百分比
    public func ringMetrics(preference: RingPoolPreference = .lowest, at now: Date) -> RingMetrics {
        let pools: [QuotaPool]
        switch preference {
        case .lowest:
            pools = [.gemini, .claudeGPT]
        case .geminiOnly:
            pools = [.gemini]
        case .claudeGPTOnly:
            pools = [.claudeGPT]
        }

        func resolve(window: QuotaWindow) -> (pct: Double?, expired: Bool) {
            var candidates = buckets.filter { pools.contains($0.pool) && $0.window == window }
            if candidates.isEmpty && preference == .lowest {
                candidates = buckets.filter { $0.window == window }
            }
            let activePercents = candidates
                .filter { !$0.disabled && !$0.isResetWindowExpired(at: now) }
                .compactMap(\.remainingPercent)
            if let minPct = activePercents.min() {
                return (minPct, false)
            }
            let hasExpired = candidates.contains { !$0.disabled && $0.isResetWindowExpired(at: now) }
            return (nil, hasExpired)
        }

        let r5h = resolve(window: .fiveHour)
        let r7d = resolve(window: .sevenDay)
        return RingMetrics(
            pct5h: r5h.pct,
            pct7d: r7d.pct,
            expired5h: r5h.expired,
            expired7d: r7d.expired
        )
    }
}

public struct OfficialQuotaStoreData: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var activeEmail: String?
    public var accounts: [String: AccountQuotaState]

    public init(
        schemaVersion: Int = 1,
        activeEmail: String? = nil,
        accounts: [String: AccountQuotaState] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.activeEmail = activeEmail
        self.accounts = accounts
    }
}

public struct QuotaHistoryPoint: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var email: String
    public var bucketId: String
    public var remainingFraction: Double?
    public var remainingAmount: Double?
    public var resetTime: Date?

    public init(
        timestamp: Date,
        email: String,
        bucketId: String,
        remainingFraction: Double? = nil,
        remainingAmount: Double? = nil,
        resetTime: Date? = nil
    ) {
        self.timestamp = timestamp
        self.email = email
        self.bucketId = bucketId
        self.remainingFraction = remainingFraction
        self.remainingAmount = remainingAmount
        self.resetTime = resetTime
    }
}

// MARK: - 本地日志统计模型

public enum UsageSource: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case orcaCLI = "Orca / CLI"
    case desktopApp = "Antigravity 桌面端"

    public var id: String { rawValue }
}

public enum ModelGroup: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case geminiPro = "Gemini Pro / Frontier"
    case geminiFlash = "Gemini Flash"
    case partner = "Claude / GPT"
    case other = "其他模型"

    public var id: String { rawValue }
}

public struct UsageEvent: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var source: UsageSource
    public var model: String
    public var group: ModelGroup
    public var inputTokens: Int
    public var cacheReadTokens: Int
    public var outputTokens: Int

    public init(
        timestamp: Date,
        source: UsageSource,
        model: String,
        group: ModelGroup,
        inputTokens: Int,
        cacheReadTokens: Int,
        outputTokens: Int
    ) {
        self.timestamp = timestamp
        self.source = source
        self.model = model
        self.group = group
        self.inputTokens = max(0, inputTokens)
        self.cacheReadTokens = max(0, cacheReadTokens)
        self.outputTokens = max(0, outputTokens)
    }

    /// 在 Antigravity 本地 transcript 中，input_tokens 即为当步净新（未命中缓存）输入，cache_read_tokens 为单独统计的缓存读取输入
    public var freshInputTokens: Int {
        inputTokens
    }

    public var totalInputTokens: Int {
        inputTokens + cacheReadTokens
    }

    public var totalTokens: Int {
        inputTokens + cacheReadTokens + outputTokens
    }
}

public struct GroupUsageSummary: Sendable, Equatable {
    public var invocations: Int
    public var inputTokens: Int
    public var cacheReadTokens: Int
    public var freshInputTokens: Int
    public var outputTokens: Int
    public var totalTokens: Int

    public init(
        invocations: Int = 0,
        inputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        freshInputTokens: Int = 0,
        outputTokens: Int = 0,
        totalTokens: Int = 0
    ) {
        self.invocations = invocations
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.freshInputTokens = freshInputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
    }
}

public struct SourceUsageSummary: Sendable, Equatable {
    public var invocations: Int
    public var totalTokens: Int

    public init(invocations: Int = 0, totalTokens: Int = 0) {
        self.invocations = invocations
        self.totalTokens = totalTokens
    }
}

public struct UsageChartBucket: Identifiable, Sendable, Equatable {
    public var id: Date { bucketStart }
    public var bucketStart: Date
    public var label: String
    public var freshInputTokens: Int
    public var cacheReadTokens: Int
    public var outputTokens: Int
    public var invocations: Int

    public init(
        bucketStart: Date,
        label: String,
        freshInputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        outputTokens: Int = 0,
        invocations: Int = 0
    ) {
        self.bucketStart = bucketStart
        self.label = label
        self.freshInputTokens = freshInputTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
        self.invocations = invocations
    }

    public var totalTokens: Int {
        freshInputTokens + cacheReadTokens + outputTokens
    }
}

public struct WindowUsageStats: Sendable, Equatable {
    public var invocations: Int
    public var inputTokens: Int
    public var cacheReadTokens: Int
    public var freshInputTokens: Int
    public var outputTokens: Int
    public var totalTokens: Int
    public var cacheHitRate: Double
    public var byGroup: [ModelGroup: GroupUsageSummary]
    public var bySource: [UsageSource: SourceUsageSummary]
    public var chartBuckets: [UsageChartBucket]

    public static let empty = WindowUsageStats(
        invocations: 0,
        inputTokens: 0,
        cacheReadTokens: 0,
        freshInputTokens: 0,
        outputTokens: 0,
        totalTokens: 0,
        cacheHitRate: 0,
        byGroup: [:],
        bySource: [:],
        chartBuckets: []
    )

    public init(
        invocations: Int,
        inputTokens: Int,
        cacheReadTokens: Int,
        freshInputTokens: Int,
        outputTokens: Int,
        totalTokens: Int,
        cacheHitRate: Double,
        byGroup: [ModelGroup: GroupUsageSummary],
        bySource: [UsageSource: SourceUsageSummary],
        chartBuckets: [UsageChartBucket]
    ) {
        self.invocations = invocations
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.freshInputTokens = freshInputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.cacheHitRate = cacheHitRate
        self.byGroup = byGroup
        self.bySource = bySource
        self.chartBuckets = chartBuckets
    }
}

public struct LocalUsageSnapshot: Sendable, Equatable {
    public var last5Hours: WindowUsageStats
    public var today: WindowUsageStats
    public var last7Days: WindowUsageStats
    public var sinceCalibration: WindowUsageStats?
    public var scannedFilesCount: Int
    public var lastScannedAt: Date
    public var latestEventTimestamp: Date?

    public static let empty = LocalUsageSnapshot(
        last5Hours: .empty,
        today: .empty,
        last7Days: .empty,
        sinceCalibration: nil,
        scannedFilesCount: 0,
        lastScannedAt: Date.distantPast,
        latestEventTimestamp: nil
    )

    public init(
        last5Hours: WindowUsageStats,
        today: WindowUsageStats,
        last7Days: WindowUsageStats,
        sinceCalibration: WindowUsageStats?,
        scannedFilesCount: Int,
        lastScannedAt: Date,
        latestEventTimestamp: Date? = nil
    ) {
        self.last5Hours = last5Hours
        self.today = today
        self.last7Days = last7Days
        self.sinceCalibration = sinceCalibration
        self.scannedFilesCount = scannedFilesCount
        self.lastScannedAt = lastScannedAt
        self.latestEventTimestamp = latestEventTimestamp
    }
}

// MARK: - 应用配置与提醒状态

public struct AppConfig: Codable, Sendable, Equatable {
    public var upstreamStatusLineCommand: String
    public var forwardUpstreamStatusLine: Bool
    public var appendQuotaToStatusLine: Bool
    public var ringStyle: MenuBarRingStyle
    public var ringPoolPreference: RingPoolPreference
    public var pinnedRingAccountEmail: String?
    public var showPaceMarker: Bool
    public var accountAliases: [String: String]
    public var maskEmail: Bool
    public var notificationsEnabled: Bool
    public var warningThresholdPercent: Int
    public var criticalThresholdPercent: Int
    public var notifyOnReset: Bool
    public var refreshIntervalSeconds: Int
    public var autoRefreshOnUsage: Bool
    public var autoRefreshCooldownSeconds: Int

    public init(
        upstreamStatusLineCommand: String = AppPaths.defaultUpstreamCommand,
        forwardUpstreamStatusLine: Bool = false,
        appendQuotaToStatusLine: Bool = false,
        ringStyle: MenuBarRingStyle = .splitHalf,
        ringPoolPreference: RingPoolPreference = .lowest,
        pinnedRingAccountEmail: String? = nil,
        showPaceMarker: Bool = true,
        accountAliases: [String: String] = [:],
        maskEmail: Bool = false,
        notificationsEnabled: Bool = true,
        warningThresholdPercent: Int = 20,
        criticalThresholdPercent: Int = 10,
        notifyOnReset: Bool = true,
        refreshIntervalSeconds: Int = 10,
        autoRefreshOnUsage: Bool = true,
        autoRefreshCooldownSeconds: Int = 180
    ) {
        self.upstreamStatusLineCommand = upstreamStatusLineCommand
        self.forwardUpstreamStatusLine = forwardUpstreamStatusLine
        self.appendQuotaToStatusLine = appendQuotaToStatusLine
        self.ringStyle = ringStyle
        self.ringPoolPreference = ringPoolPreference
        self.pinnedRingAccountEmail = pinnedRingAccountEmail
        self.showPaceMarker = showPaceMarker
        self.accountAliases = accountAliases
        self.maskEmail = maskEmail
        self.notificationsEnabled = notificationsEnabled
        self.warningThresholdPercent = warningThresholdPercent
        self.criticalThresholdPercent = criticalThresholdPercent
        self.notifyOnReset = notifyOnReset
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.autoRefreshOnUsage = autoRefreshOnUsage
        self.autoRefreshCooldownSeconds = autoRefreshCooldownSeconds
    }

    enum CodingKeys: String, CodingKey {
        case upstreamStatusLineCommand
        case forwardUpstreamStatusLine
        case appendQuotaToStatusLine
        case ringStyle
        case ringPoolPreference
        case pinnedRingAccountEmail
        case showPaceMarker
        case accountAliases
        case maskEmail
        case notificationsEnabled
        case warningThresholdPercent
        case criticalThresholdPercent
        case notifyOnReset
        case refreshIntervalSeconds
        case autoRefreshOnUsage
        case autoRefreshCooldownSeconds
    }

    /// 向后兼容解码旧版 config.json（缺失字段使用默认值，未知字段安全忽略）
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.upstreamStatusLineCommand = try c.decodeIfPresent(String.self, forKey: .upstreamStatusLineCommand) ?? AppPaths.defaultUpstreamCommand
        self.forwardUpstreamStatusLine = try c.decodeIfPresent(Bool.self, forKey: .forwardUpstreamStatusLine) ?? false
        self.appendQuotaToStatusLine = try c.decodeIfPresent(Bool.self, forKey: .appendQuotaToStatusLine) ?? false
        self.ringStyle = try c.decodeIfPresent(MenuBarRingStyle.self, forKey: .ringStyle) ?? .splitHalf
        self.ringPoolPreference = try c.decodeIfPresent(RingPoolPreference.self, forKey: .ringPoolPreference) ?? .lowest
        self.pinnedRingAccountEmail = try c.decodeIfPresent(String.self, forKey: .pinnedRingAccountEmail)
        self.showPaceMarker = try c.decodeIfPresent(Bool.self, forKey: .showPaceMarker) ?? true
        self.accountAliases = try c.decodeIfPresent([String: String].self, forKey: .accountAliases) ?? [:]
        self.maskEmail = try c.decodeIfPresent(Bool.self, forKey: .maskEmail) ?? false
        self.notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        self.warningThresholdPercent = try c.decodeIfPresent(Int.self, forKey: .warningThresholdPercent) ?? 20
        self.criticalThresholdPercent = try c.decodeIfPresent(Int.self, forKey: .criticalThresholdPercent) ?? 10
        self.notifyOnReset = try c.decodeIfPresent(Bool.self, forKey: .notifyOnReset) ?? true
        self.refreshIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .refreshIntervalSeconds) ?? 10
        self.autoRefreshOnUsage = try c.decodeIfPresent(Bool.self, forKey: .autoRefreshOnUsage) ?? true
        self.autoRefreshCooldownSeconds = try c.decodeIfPresent(Int.self, forKey: .autoRefreshCooldownSeconds) ?? 180
    }
}

public struct AlertState: Codable, Sendable, Equatable {
    public var sentAlertKeys: [String: Date]

    public init(sentAlertKeys: [String: Date] = [:]) {
        self.sentAlertKeys = sentAlertKeys
    }
}
