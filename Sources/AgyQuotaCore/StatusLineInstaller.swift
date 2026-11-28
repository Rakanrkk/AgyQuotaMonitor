import Foundation

/// 安装、检查与还原 ~/.gemini/antigravity-cli/settings.json 中的 statusLine 采集命令
public struct StatusLineInstaller: Sendable {
    public enum Status: Sendable, Equatable {
        case installed(upstreamCommand: String)
        case notInstalled(currentCommand: String?)
        case missingSettings
    }

    public enum InstallerError: LocalizedError {
        case invalidSettingsJSON(String)
        case noUpstreamToRestore

        public var errorDescription: String? {
            switch self {
            case .invalidSettingsJSON(let detail):
                return "无法解析 settings.json：\(detail)"
            case .noUpstreamToRestore:
                return "未记录上游 statusLine 命令，已改为移除包装器配置"
            }
        }
    }

    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    public func inspectStatus(wrapperPath: String = AppPaths.defaultWrapperInstallPath) -> Status {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.cliSettingsFile.path),
              let data = try? Data(contentsOf: paths.cliSettingsFile),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .missingSettings
        }

        let sl = json["statusLine"] as? [String: Any]
        let cmd = sl?["command"] as? String
        if let cmd, isOurWrapperCommand(cmd, expectedPath: wrapperPath) {
            let upstream = QuotaStore(paths: paths).loadConfig().upstreamStatusLineCommand
            return .installed(upstreamCommand: upstream)
        }
        return .notInstalled(currentCommand: cmd)
    }

    public func installWrapper(wrapperPath: String = AppPaths.defaultWrapperInstallPath) throws {
        let fm = FileManager.default
        let settingsDir = paths.cliSettingsFile.deletingLastPathComponent()
        try fm.createDirectory(at: settingsDir, withIntermediateDirectories: true)

        var rootDict: [String: Any] = [:]
        if fm.fileExists(atPath: paths.cliSettingsFile.path) {
            let rawData = try Data(contentsOf: paths.cliSettingsFile)
            guard let parsed = try JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
                throw InstallerError.invalidSettingsJSON("根节点不是 JSON 对象")
            }
            rootDict = parsed
            try backupSettingsFile(rawData: rawData)
        }

        var slDict = (rootDict["statusLine"] as? [String: Any]) ?? [:]
        let store = QuotaStore(paths: paths)
        var config = store.loadConfig()

        // 仅当当前 command 不是我们自身包装器时才更新 upstreamStatusLineCommand，避免重复安装自我覆盖；
        // 原本没有 statusLine.command 时保持已记录的上游命令（空表示无上游命令）
        if let existingCmd = slDict["command"] as? String,
           !existingCmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !isOurWrapperCommand(existingCmd, expectedPath: wrapperPath) {
            config.upstreamStatusLineCommand = existingCmd
        }
        try store.saveConfig(config)

        slDict["type"] = "command"
        slDict["command"] = wrapperPath
        rootDict["statusLine"] = slDict

        let updatedData = try JSONSerialization.data(
            withJSONObject: rootDict,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        let trailingNewlineData = updatedData + Data("\n".utf8)
        try store.atomicWrite(trailingNewlineData, to: paths.cliSettingsFile)
    }

    @discardableResult
    public func restoreUpstream(wrapperPath: String = AppPaths.defaultWrapperInstallPath) throws -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.cliSettingsFile.path) else {
            return nil
        }
        let rawData = try Data(contentsOf: paths.cliSettingsFile)
        guard var rootDict = try JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            throw InstallerError.invalidSettingsJSON("根节点不是 JSON 对象")
        }

        try backupSettingsFile(rawData: rawData)

        let store = QuotaStore(paths: paths)
        let config = store.loadConfig()
        let upstream = config.upstreamStatusLineCommand.trimmingCharacters(in: .whitespacesAndNewlines)

        if !upstream.isEmpty && !isOurWrapperCommand(upstream, expectedPath: wrapperPath) {
            var slDict = (rootDict["statusLine"] as? [String: Any]) ?? [:]
            slDict["type"] = "command"
            slDict["command"] = upstream
            rootDict["statusLine"] = slDict
        } else {
            rootDict.removeValue(forKey: "statusLine")
        }

        let updatedData = try JSONSerialization.data(
            withJSONObject: rootDict,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        let trailingNewlineData = updatedData + Data("\n".utf8)
        try store.atomicWrite(trailingNewlineData, to: paths.cliSettingsFile)
        return upstream.isEmpty ? nil : upstream
    }

    private func isOurWrapperCommand(_ cmd: String, expectedPath: String) -> Bool {
        let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == expectedPath || trimmed.hasSuffix("/agy-quota-statusline") || trimmed == "agy-quota-statusline"
    }

    private func backupSettingsFile(rawData: Data) throws {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = fmt.string(from: Date())
        let backupURL = paths.cliSettingsFile
            .deletingLastPathComponent()
            .appendingPathComponent("settings.json.bak-agy-quota-\(stamp)", isDirectory: false)
        try rawData.write(to: backupURL, options: .atomic)
    }
}
