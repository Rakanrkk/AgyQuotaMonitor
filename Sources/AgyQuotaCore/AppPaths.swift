import Foundation

/// 管理监视器涉及的本地数据与日志路径。
public struct AppPaths: Sendable, Equatable {
    public let appSupportDir: URL
    public let cliSettingsFile: URL
    public let cliBrainDir: URL
    public let orcaChatBrainDir: URL
    public let desktopBrainDir: URL
    public let cliLogDir: URL
    public let orcaChatLogDir: URL
    public let launchAgentPlist: URL

    /// 当前进程运行在 .app Bundle 内时返回实际安装路径，否则回落 /Applications 默认位置
    public static var defaultAppInstallPath: String {
        if Bundle.main.bundleURL.pathExtension.lowercased() == "app" {
            return Bundle.main.bundleURL.path
        }
        return "/Applications/AgyQuotaMonitor.app"
    }

    public static var defaultWrapperInstallPath: String {
        "\(defaultAppInstallPath)/Contents/Helpers/agy-quota-statusline"
    }

    public static let launchAgentLabel = "io.github.rakanrkk.agy-quota-monitor"
    public static let defaultUpstreamCommand = ""

    public init(
        appSupportDir: URL? = nil,
        cliSettingsFile: URL? = nil,
        cliBrainDir: URL? = nil,
        orcaChatBrainDir: URL? = nil,
        desktopBrainDir: URL? = nil,
        cliLogDir: URL? = nil,
        orcaChatLogDir: URL? = nil,
        launchAgentPlist: URL? = nil
    ) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        let baseAppSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Application Support", isDirectory: true)

        if let appSupportDir {
            self.appSupportDir = appSupportDir
        } else if let envOverride = ProcessInfo.processInfo.environment["AGY_QUOTA_DATA_DIR"],
                  !envOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.appSupportDir = URL(fileURLWithPath: envOverride, isDirectory: true)
        } else {
            self.appSupportDir = baseAppSupport.appendingPathComponent("AgyQuotaMonitor", isDirectory: true)
        }

        let defaultOrcaACPDir = baseAppSupport
            .appendingPathComponent("Orca/antigravity-chat/antigravity-acp", isDirectory: true)

        self.cliSettingsFile = cliSettingsFile
            ?? home.appendingPathComponent(".gemini/antigravity-cli/settings.json", isDirectory: false)
        self.cliBrainDir = cliBrainDir
            ?? home.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true)
        self.orcaChatBrainDir = orcaChatBrainDir
            ?? defaultOrcaACPDir.appendingPathComponent("brain", isDirectory: true)
        self.desktopBrainDir = desktopBrainDir
            ?? home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        self.cliLogDir = cliLogDir
            ?? home.appendingPathComponent(".gemini/antigravity-cli/log", isDirectory: true)
        self.orcaChatLogDir = orcaChatLogDir
            ?? defaultOrcaACPDir.appendingPathComponent("log", isDirectory: true)
        self.launchAgentPlist = launchAgentPlist
            ?? home.appendingPathComponent("Library/LaunchAgents/\(Self.launchAgentLabel).plist", isDirectory: false)
    }

    public var officialQuotaFile: URL {
        appSupportDir.appendingPathComponent("official-quota.json", isDirectory: false)
    }

    public var quotaHistoryFile: URL {
        appSupportDir.appendingPathComponent("quota-history.jsonl", isDirectory: false)
    }

    public var configFile: URL {
        appSupportDir.appendingPathComponent("config.json", isDirectory: false)
    }

    public var alertStateFile: URL {
        appSupportDir.appendingPathComponent("alert-state.json", isDirectory: false)
    }

    public func ensureAppSupportDirectory() throws {
        try FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
    }
}
