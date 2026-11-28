import AppKit
import Foundation
import Observation
import UserNotifications
import AgyQuotaCore

@MainActor
@Observable
final class MonitorViewModel {
    enum PanelTab: String, CaseIterable, Identifiable {
        case quota = "额度"
        case usage = "用量"
        case settings = "设置"

        var id: String { rawValue }
    }

    enum UsageWindowSelection: String, CaseIterable, Identifiable {
        case fiveHours = "5 小时"
        case today = "今日"
        case sevenDays = "7 天"

        var id: String { rawValue }
    }

    let paths: AppPaths
    let store: QuotaStore
    private let scanner: TranscriptScanner
    private let installer: StatusLineInstaller
    private let refresher: HeadlessQuotaRefresher

    var config: AppConfig
    var officialStore: OfficialQuotaStoreData
    var historyPoints: [QuotaHistoryPoint] = []
    var usageSnapshot: LocalUsageSnapshot = .empty
    var latestLogEmail: QuotaStore.DetectedLogEmail?
    var statusLineStatus: StatusLineInstaller.Status = .missingSettings
    var launchAtLoginEnabled: Bool = false

    var currentTab: PanelTab = .quota
    var selectedUsageWindow: UsageWindowSelection = .fiveHours
    var now: Date = Date()
    var feedbackMessage: String?
    var feedbackIsError: Bool = false
    var isRefreshing: Bool = false
    var isSyncingQuota: Bool = false

    @ObservationIgnored private var directoryWatcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var watchedFD: Int32 = -1
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var autoRefreshCoordinator = AutoRefreshCoordinator()

    init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        self.store = QuotaStore(paths: paths)
        self.scanner = TranscriptScanner(paths: paths)
        self.installer = StatusLineInstaller(paths: paths)
        self.refresher = HeadlessQuotaRefresher(paths: paths)

        self.config = store.loadConfig()
        self.officialStore = store.loadOfficialQuota()
        self.latestLogEmail = store.detectLatestActiveEmailFromLogs()
        self.statusLineStatus = installer.inspectStatus()
        self.launchAtLoginEnabled = FileManager.default.fileExists(atPath: paths.launchAgentPlist.path)

        try? paths.ensureAppSupportDirectory()
        startDirectoryWatcher()
        startBackgroundLoops()

        Task {
            await refreshAll(forceTranscriptScan: true)
            await requestNotificationAuthorizationIfNeeded()
        }
    }

    deinit {
        tickTask?.cancel()
        pollTask?.cancel()
        directoryWatcher?.cancel()
    }

    // MARK: - 活跃账号与菜单栏指标解析

    /// 自动检测到的当前登录 / 最新调用账号（综合 CLI/Orca 日志与最近快照时间）
    var activeLoggedInEmail: String? {
        let newestSnapshot = officialStore.accounts.values
            .sorted { $0.lastSeenAt > $1.lastSeenAt }
            .first

        if let logDetected = latestLogEmail {
            if let snap = newestSnapshot {
                if logDetected.timestamp > snap.lastSeenAt {
                    return logDetected.email
                }
            } else {
                return logDetected.email
            }
        }

        if let active = officialStore.activeEmail, officialStore.accounts[active] != nil {
            return active
        }
        return newestSnapshot?.email ?? latestLogEmail?.email
    }

    /// 是否由用户手动固定了菜单栏圆环所跟随的账号
    var isRingAccountPinned: Bool {
        guard let pinned = config.pinnedRingAccountEmail, !pinned.isEmpty else { return false }
        return officialStore.accounts[pinned] != nil
    }

    /// 当前实际驱动菜单栏圆环的账号邮箱
    var ringSourceEmail: String? {
        if let pinned = config.pinnedRingAccountEmail, officialStore.accounts[pinned] != nil {
            return pinned
        }
        return activeLoggedInEmail
    }

    /// 当前驱动菜单栏圆环的账号快照（若活跃账号尚无快照则返回 nil，避免展示其他账号旧数据）
    var ringAccount: AccountQuotaState? {
        guard let email = ringSourceEmail else { return nil }
        return officialStore.accounts[email]
    }

    /// 自动跟随模式下，若最新登录账号尚未同步过快照，则在顶部轻提示
    var unsyncedActiveEmail: String? {
        guard !isRingAccountPinned,
              let email = activeLoggedInEmail,
              officialStore.accounts[email] == nil else {
            return nil
        }
        return email
    }

    /// 多账号展示排序：当前驱动圆环的账号置顶，其余按最近活跃时间降序
    var orderedAccounts: [AccountQuotaState] {
        let sourceEmail = ringSourceEmail
        return officialStore.accounts.values.sorted { lhs, rhs in
            if lhs.email == sourceEmail && rhs.email != sourceEmail {
                return true
            }
            if rhs.email == sourceEmail && lhs.email != sourceEmail {
                return false
            }
            if lhs.lastSeenAt != rhs.lastSeenAt {
                return lhs.lastSeenAt > rhs.lastSeenAt
            }
            return lhs.email < rhs.email
        }
    }

    var menuBarRingMetrics: RingMetrics {
        ringAccount?.ringMetrics(preference: config.ringPoolPreference, at: now) ?? RingMetrics()
    }

    /// 设置页四款圆环预览使用的指标（有真实数据用真实数据，无数据时用清晰示例值）
    var previewRingMetrics: RingMetrics {
        let live = menuBarRingMetrics
        if live.hasAnyValue {
            return live
        }
        return RingMetrics(pct5h: 14.1, pct7d: 78.1)
    }

    var menuBarAccessibilityLabel: String {
        let m = menuBarRingMetrics
        let p5 = m.pct5h.map { Formatting.percentString($0) } ?? "未同步"
        let p7 = m.pct7d.map { Formatting.percentString($0) } ?? "未同步"
        return "Antigravity 额度，5小时 \(p5)，7天 \(p7)"
    }

    var currentUsageStats: WindowUsageStats {
        switch selectedUsageWindow {
        case .fiveHours: return usageSnapshot.last5Hours
        case .today: return usageSnapshot.today
        case .sevenDays: return usageSnapshot.last7Days
        }
    }

    func formattedEmail(_ email: String) -> String {
        if config.maskEmail && email.contains("@") {
            return Formatting.maskEmailAddress(email)
        }
        return email
    }

    func displayTitle(for email: String) -> String {
        if let alias = config.accountAliases[email]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !alias.isEmpty {
            return alias
        }
        return formattedEmail(email)
    }

    func secondaryEmail(for email: String) -> String? {
        guard let alias = config.accountAliases[email]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !alias.isEmpty else {
            return nil
        }
        return formattedEmail(email)
    }

    // MARK: - 数据加载与后台循环

    private func startBackgroundLoops() {
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { break }
                let currentNow = Date()
                self?.now = currentNow
                self?.maybeTriggerAutoRefresh(at: currentNow)
            }
        }

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = max(5, self?.config.refreshIntervalSeconds ?? 10)
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { break }
                await self?.refreshAll(forceTranscriptScan: false)
            }
        }
    }

    private func startDirectoryWatcher() {
        let dirPath = paths.appSupportDir.path
        let fd = open(dirPath, O_EVTONLY)
        guard fd >= 0 else { return }
        watchedFD = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .attrib],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                await self?.reloadOfficialAndConfig()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        directoryWatcher = source
    }

    func reloadOfficialAndConfig() async {
        let latestStore = store.loadOfficialQuota()
        let latestConfig = store.loadConfig()
        let latestHistory = store.loadHistory(limitDays: 14, now: Date())
        let detected = store.detectLatestActiveEmailFromLogs()
        let latestStatus = installer.inspectStatus()

        self.officialStore = latestStore
        self.config = latestConfig
        self.historyPoints = latestHistory
        self.latestLogEmail = detected
        self.statusLineStatus = latestStatus

        if let newestCapture = latestStore.accounts.values.map(\.capturedAt).max() {
            autoRefreshCoordinator.observeExternalSync(at: newestCapture)
        }

        await evaluateAlerts()
    }

    func refreshAll(forceTranscriptScan: Bool) async {
        if isRefreshing && !forceTranscriptScan { return }
        isRefreshing = true
        defer { isRefreshing = false }

        await reloadOfficialAndConfig()
        let currentNow = Date()
        self.now = currentNow
        let calDate = ringAccount?.buckets.isEmpty == false ? ringAccount?.capturedAt : nil
        let snap = await scanner.scan(now: currentNow, calibrationDate: calDate)
        self.usageSnapshot = snap

        autoRefreshCoordinator.observeUsage(latestEventTimestamp: snap.latestEventTimestamp, at: currentNow)
        maybeTriggerAutoRefresh(at: currentNow)
    }

    private func maybeTriggerAutoRefresh(at currentNow: Date) {
        guard autoRefreshCoordinator.shouldTrigger(
            enabled: config.autoRefreshOnUsage,
            cooldownSeconds: config.autoRefreshCooldownSeconds,
            isSyncing: isSyncingQuota,
            at: currentNow
        ) else {
            return
        }
        autoRefreshCoordinator.markRefreshStarted(at: currentNow)
        Task { [weak self] in
            await self?.refreshQuotaHeadless(isAutomatic: true)
        }
    }

    // MARK: - 配置与多账号管理

    func updateConfig(_ mutate: (inout AppConfig) -> Void) {
        var next = config
        mutate(&next)
        config = next
        do {
            try store.saveConfig(next)
        } catch {
            showFeedback("保存配置失败：\(error.localizedDescription)", isError: true)
        }
    }

    func togglePinRingAccount(_ email: String) {
        if config.pinnedRingAccountEmail == email {
            updateConfig { $0.pinnedRingAccountEmail = nil }
            showFeedback("菜单栏已恢复自动跟随当前活跃账号", isError: false)
        } else {
            updateConfig { $0.pinnedRingAccountEmail = email }
            showFeedback("菜单栏已固定展示 \(displayTitle(for: email))", isError: false)
        }
    }

    func setAlias(_ alias: String, for email: String) {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = config.accountAliases[email] ?? ""
        guard trimmed != current else { return }
        updateConfig { cfg in
            if trimmed.isEmpty {
                cfg.accountAliases.removeValue(forKey: email)
            } else {
                cfg.accountAliases[email] = trimmed
            }
        }
    }

    func deleteAccountSnapshot(email: String) {
        do {
            try store.removeAccount(email: email)
            officialStore = store.loadOfficialQuota()
            updateConfig { cfg in
                if cfg.pinnedRingAccountEmail == email {
                    cfg.pinnedRingAccountEmail = nil
                }
                cfg.accountAliases.removeValue(forKey: email)
            }
            showFeedback("已移除账号记录：\(formattedEmail(email))", isError: false)
        } catch {
            showFeedback("移除失败：\(error.localizedDescription)", isError: true)
        }
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        let fm = FileManager.default
        let plistURL = paths.launchAgentPlist
        do {
            if enabled {
                try fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let executable = "\(AppPaths.defaultAppInstallPath)/Contents/MacOS/AgyQuotaMonitorApp"
                let plistDict: [String: Any] = [
                    "Label": AppPaths.launchAgentLabel,
                    "ProgramArguments": [executable],
                    "RunAtLoad": true,
                    "KeepAlive": false
                ]
                let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
                try store.atomicWrite(data, to: plistURL)
                launchAtLoginEnabled = true
                showFeedback("已开启登录自启动", isError: false)
            } else {
                if fm.fileExists(atPath: plistURL.path) {
                    try fm.removeItem(at: plistURL)
                }
                launchAtLoginEnabled = false
                showFeedback("已关闭登录自启动", isError: false)
            }
        } catch {
            launchAtLoginEnabled = fm.fileExists(atPath: plistURL.path)
            showFeedback("设置开机自启失败：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - statusLine 采集器管理

    func installOrRepairStatusLine() {
        do {
            try installer.installWrapper()
            statusLineStatus = installer.inspectStatus()
            config = store.loadConfig()
            showFeedback("已接入 agy statusLine 采集器", isError: false)
        } catch {
            showFeedback("接入失败：\(error.localizedDescription)", isError: true)
        }
    }

    func restoreUpstreamStatusLine() {
        do {
            let restored = try installer.restoreUpstream()
            statusLineStatus = installer.inspectStatus()
            if let restored {
                showFeedback("已还原为原 statusLine：\(restored)", isError: false)
            } else {
                showFeedback("已移除 statusLine 采集器配置", isError: false)
            }
        } catch {
            showFeedback("还原失败：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - 进程内 Headless 刷新额度与本地日志

    func refreshQuotaHeadless(isAutomatic: Bool = false) async {
        guard !isSyncingQuota else { return }
        isSyncingQuota = true
        autoRefreshCoordinator.markRefreshStarted(at: Date())
        defer { isSyncingQuota = false }

        do {
            let result = try await refresher.refresh(timeoutSeconds: 15.0)
            autoRefreshCoordinator.observeExternalSync(at: Date())
            await refreshAll(forceTranscriptScan: true)
            if !isAutomatic {
                let secs = String(format: "%.1fs", result.elapsedSeconds)
                showFeedback("已刷新 \(displayTitle(for: result.email)) 额度（\(secs)）", isError: false)
            }
        } catch {
            await refreshAll(forceTranscriptScan: true)
            if !isAutomatic {
                showFeedback(error.localizedDescription, isError: true)
            }
        }
    }

    func openDataFolder() {
        try? paths.ensureAppSupportDirectory()
        NSWorkspace.shared.activateFileViewerSelecting([paths.appSupportDir])
    }

    func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - 系统通知（带防重）

    private var isRunningInAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    private func requestNotificationAuthorizationIfNeeded() async {
        guard isRunningInAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    private func evaluateAlerts() async {
        guard isRunningInAppBundle,
              config.notificationsEnabled,
              let account = ringAccount else {
            return
        }

        let currentNow = Date()
        var alertState = store.loadAlertState()
        let cutoff = currentNow.addingTimeInterval(-14 * 86400)
        alertState.sentAlertKeys = alertState.sentAlertKeys.filter { $0.value >= cutoff }

        var dirty = false
        for bucket in account.buckets where !bucket.disabled {
            if bucket.isIdleFullWindow {
                continue
            }

            let resetStamp = bucket.resetTime.map { QuotaStore.formatISO8601($0) } ?? "no-reset"
            let label = QuotaBucketSnapshot.localizedDisplayName(for: bucket.id)

            if bucket.isResetWindowExpired(at: currentNow) {
                if config.notifyOnReset {
                    let key = "reset:\(account.email):\(bucket.id):\(resetStamp)"
                    if alertState.sentAlertKeys[key] == nil {
                        await postNotification(
                            id: key,
                            title: "额度窗口预计已重置",
                            body: "\(displayTitle(for: account.email)) · \(label) 已到重置时间，可运行 agy 同步最新剩余量。"
                        )
                        alertState.sentAlertKeys[key] = currentNow
                        dirty = true
                    }
                }
                continue
            }

            guard let pct = bucket.remainingPercent else { continue }
            if pct <= Double(config.criticalThresholdPercent) {
                let key = "crit:\(account.email):\(bucket.id):\(resetStamp)"
                if alertState.sentAlertKeys[key] == nil {
                    await postNotification(
                        id: key,
                        title: "额度严重不足（\(Formatting.percentString(pct))）",
                        body: "\(displayTitle(for: account.email)) · \(label) 低于 \(config.criticalThresholdPercent)%。"
                    )
                    alertState.sentAlertKeys[key] = currentNow
                    dirty = true
                }
            } else if pct <= Double(config.warningThresholdPercent) {
                let key = "warn:\(account.email):\(bucket.id):\(resetStamp)"
                if alertState.sentAlertKeys[key] == nil {
                    await postNotification(
                        id: key,
                        title: "额度偏低（\(Formatting.percentString(pct))）",
                        body: "\(displayTitle(for: account.email)) · \(label) 低于 \(config.warningThresholdPercent)%。"
                    )
                    alertState.sentAlertKeys[key] = currentNow
                    dirty = true
                }
            }
        }

        if dirty {
            try? store.saveAlertState(alertState)
        }
    }

    private func postNotification(id: String, title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(req)
    }

    private func showFeedback(_ msg: String, isError: Bool) {
        feedbackMessage = msg
        feedbackIsError = isError
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.feedbackMessage == msg {
                self?.feedbackMessage = nil
            }
        }
    }
}
