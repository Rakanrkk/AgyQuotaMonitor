import Foundation

/// 事件驱动自动刷新状态机：仅在检测到新的本地模型调用后，经防抖与冷却门控触发一次 Headless 刷新；空闲时完全静默。
public struct AutoRefreshCoordinator: Sendable, Equatable {
    public var debounceSeconds: TimeInterval
    public var maxDeferSeconds: TimeInterval

    public private(set) var hasInitializedBaseline: Bool = false
    public private(set) var lastObservedEventTimestamp: Date?
    public private(set) var firstPendingActivityAt: Date?
    public private(set) var lastPendingActivityAt: Date?
    public private(set) var lastRefreshAt: Date?

    public init(
        debounceSeconds: TimeInterval = 15.0,
        maxDeferSeconds: TimeInterval = 60.0
    ) {
        self.debounceSeconds = debounceSeconds
        self.maxDeferSeconds = maxDeferSeconds
    }

    /// 喂入最新扫描到的本地事件时间戳；首次调用仅建立基线，不触发启动刷屏。
    public mutating func observeUsage(latestEventTimestamp: Date?, at now: Date) {
        if !hasInitializedBaseline {
            hasInitializedBaseline = true
            lastObservedEventTimestamp = latestEventTimestamp
            return
        }

        guard let latestEventTimestamp else { return }
        let isNewer: Bool
        if let prev = lastObservedEventTimestamp {
            isNewer = latestEventTimestamp > prev
        } else {
            isNewer = true
        }

        if isNewer {
            lastObservedEventTimestamp = latestEventTimestamp
            if firstPendingActivityAt == nil {
                firstPendingActivityAt = now
            }
            lastPendingActivityAt = now
        }
    }

    /// 同步已知的最新快照时间（例如手动点刷新或用户直接开了 agy），避免重复刷。
    public mutating func observeExternalSync(at timestamp: Date) {
        if let prev = lastRefreshAt {
            if timestamp > prev {
                lastRefreshAt = timestamp
            }
        } else {
            lastRefreshAt = timestamp
        }
        if let lastPending = lastPendingActivityAt, timestamp >= lastPending {
            firstPendingActivityAt = nil
            lastPendingActivityAt = nil
        }
    }

    /// 判断此刻是否满足触发自动刷新的条件（已启用 + 非刷新中 + 有待处理调用 + 过防抖或超最大延迟 + 过冷却期）
    public func shouldTrigger(
        enabled: Bool,
        cooldownSeconds: Int,
        isSyncing: Bool,
        at now: Date
    ) -> Bool {
        guard enabled,
              !isSyncing,
              let firstPending = firstPendingActivityAt,
              let lastPending = lastPendingActivityAt else {
            return false
        }

        let quietElapsed = now.timeIntervalSince(lastPending)
        let totalWaitElapsed = now.timeIntervalSince(firstPending)
        guard quietElapsed >= debounceSeconds || totalWaitElapsed >= maxDeferSeconds else {
            return false
        }

        if let lastRefreshAt {
            let cooldown = TimeInterval(max(30, cooldownSeconds))
            guard now.timeIntervalSince(lastRefreshAt) >= cooldown else {
                return false
            }
        }

        return true
    }

    /// 记录一次刷新已开始/完成，清空当前待刷新标记并重置冷却计时器。
    public mutating func markRefreshStarted(at now: Date) {
        firstPendingActivityAt = nil
        lastPendingActivityAt = nil
        lastRefreshAt = now
    }
}
