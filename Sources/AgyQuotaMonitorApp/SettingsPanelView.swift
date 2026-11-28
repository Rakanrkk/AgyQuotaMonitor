import SwiftUI
import AgyQuotaCore

struct SettingsPanelView: View {
    @Bindable var viewModel: MonitorViewModel
    @Environment(\.colorScheme) private var colorScheme

    private let styleColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ringStyleSection
            displaySection
            notificationSection
            if !viewModel.orderedAccounts.isEmpty {
                accountsSection
            }
            collectorSection
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 1. 菜单栏圆环样式与跟随策略

    private var ringStyleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("菜单栏圆环")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: styleColumns, spacing: 8) {
                    ForEach(MenuBarRingStyle.allCases) { style in
                        ringStyleCard(style)
                    }
                }

                Divider().opacity(0.4)

                HStack {
                    Text("跟随账号")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("跟随账号", selection: Binding<String>(
                        get: { viewModel.config.pinnedRingAccountEmail ?? "" },
                        set: { value in
                            viewModel.updateConfig {
                                $0.pinnedRingAccountEmail = value.isEmpty ? nil : value
                            }
                        }
                    )) {
                        Text("自动（当前 / 最新账号）").tag("")
                        ForEach(viewModel.orderedAccounts) { acc in
                            Text(viewModel.displayTitle(for: acc.email)).tag(acc.email)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 188)
                    .controlSize(.small)
                }

                HStack {
                    Text("模型池来源")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("模型池来源", selection: Binding(
                        get: { viewModel.config.ringPoolPreference },
                        set: { pref in viewModel.updateConfig { $0.ringPoolPreference = pref } }
                    )) {
                        ForEach(RingPoolPreference.allCases) { pref in
                            Text(pref.title).tag(pref)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 188)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func ringStyleCard(_ style: MenuBarRingStyle) -> some View {
        let isSelected = viewModel.config.ringStyle == style
        let previewImage = MenuBarRingRenderer.render(
            style: style,
            metrics: viewModel.previewRingMetrics,
            isDark: colorScheme == .dark,
            scale: 1.4
        )

        return Button {
            viewModel.updateConfig { $0.ringStyle = style }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center) {
                    Text(style.code)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(isSelected ? Color.blue : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(isSelected ? Color.blue.opacity(0.16) : Color.primary.opacity(0.07))
                        .clipShape(Capsule())

                    Spacer()

                    Image(nsImage: previewImage)
                        .renderingMode(.original)
                        .frame(height: 25)
                }

                Text(styleShortName(style))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(styleCompactSubtitle(style))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.blue.opacity(0.10) : Color.primary.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? Color.blue.opacity(0.55) : Color.primary.opacity(0.07), lineWidth: isSelected ? 1.4 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func styleShortName(_ style: MenuBarRingStyle) -> String {
        switch style {
        case .splitHalf: return "上下分裂圆环"
        case .openGauge: return "270° 开口环"
        case .twinRings: return "并排双小环"
        case .ringPlusBar: return "圆环 + 底部微条"
        }
    }

    private func styleCompactSubtitle(_ style: MenuBarRingStyle) -> String {
        switch style {
        case .splitHalf: return "上 5h / 下 7d，从右往左消耗"
        case .openGauge: return "单环展示当前更紧缺周期"
        case .twinRings: return "左环 5h · 右环 7d 独立双环"
        case .ringPlusBar: return "上环 5h · 下方微条 7d"
        }
    }

    // MARK: - 2. 显示与常规

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("显示与常规")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 9) {
                switchRow("对话调用后自动刷新额度", isOn: Binding(
                    get: { viewModel.config.autoRefreshOnUsage },
                    set: { val in viewModel.updateConfig { $0.autoRefreshOnUsage = val } }
                ))

                if viewModel.config.autoRefreshOnUsage {
                    HStack {
                        Text("自动刷新冷却间隔")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("自动刷新冷却间隔", selection: Binding(
                            get: { viewModel.config.autoRefreshCooldownSeconds },
                            set: { sec in viewModel.updateConfig { $0.autoRefreshCooldownSeconds = sec } }
                        )) {
                            Text("1 分钟").tag(60)
                            Text("3 分钟").tag(180)
                            Text("5 分钟").tag(300)
                            Text("10 分钟").tag(600)
                        }
                        .labelsHidden()
                        .frame(width: 112)
                        .controlSize(.small)
                    }
                }

                Divider().opacity(0.35)

                switchRow("进度条显示时间刻度线（Pace）", isOn: Binding(
                    get: { viewModel.config.showPaceMarker },
                    set: { val in viewModel.updateConfig { $0.showPaceMarker = val } }
                ))

                switchRow("隐藏账号邮箱部分字符", isOn: Binding(
                    get: { viewModel.config.maskEmail },
                    set: { val in viewModel.updateConfig { $0.maskEmail = val } }
                ))

                switchRow("登录 macOS 时自动启动", isOn: Binding(
                    get: { viewModel.launchAtLoginEnabled },
                    set: { val in viewModel.toggleLaunchAtLogin(val) }
                ))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    // MARK: - 3. 通知

    private var notificationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("通知提醒")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 9) {
                switchRow("低额度与窗口重置通知", isOn: Binding(
                    get: { viewModel.config.notificationsEnabled },
                    set: { val in viewModel.updateConfig { $0.notificationsEnabled = val } }
                ))

                if viewModel.config.notificationsEnabled {
                    HStack {
                        Text("偏低提醒阈值")
                            .font(.system(size: 11.5))
                        Spacer()
                        Stepper(
                            "\(viewModel.config.warningThresholdPercent)%",
                            value: Binding(
                                get: { viewModel.config.warningThresholdPercent },
                                set: { val in viewModel.updateConfig { $0.warningThresholdPercent = max(5, min(60, val)) } }
                            ),
                            in: 5...60,
                            step: 5
                        )
                        .font(.system(size: 11.5))
                        .controlSize(.small)
                    }

                    HStack {
                        Text("紧急提醒阈值")
                            .font(.system(size: 11.5))
                        Spacer()
                        Stepper(
                            "\(viewModel.config.criticalThresholdPercent)%",
                            value: Binding(
                                get: { viewModel.config.criticalThresholdPercent },
                                set: { val in viewModel.updateConfig { $0.criticalThresholdPercent = max(1, min(30, val)) } }
                            ),
                            in: 1...30,
                            step: 5
                        )
                        .font(.system(size: 11.5))
                        .controlSize(.small)
                    }

                    switchRow("窗口到达重置时间时提醒", isOn: Binding(
                        get: { viewModel.config.notifyOnReset },
                        set: { val in viewModel.updateConfig { $0.notifyOnReset = val } }
                    ))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    // MARK: - 4. 已记录账号别名与清理

    private var accountsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("已记录账号")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                ForEach(viewModel.orderedAccounts) { acc in
                    AccountAliasRow(
                        email: acc.email,
                        maskedEmail: viewModel.formattedEmail(acc.email),
                        initialAlias: viewModel.config.accountAliases[acc.email] ?? "",
                        onCommitAlias: { newAlias in
                            viewModel.setAlias(newAlias, for: acc.email)
                        },
                        onDelete: {
                            viewModel.deleteAccountSnapshot(email: acc.email)
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    // MARK: - 5. statusLine 采集器

    private var collectorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("statusLine 采集器")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 9) {
                statusLineStateRow

                switchRow("透传原上游 statusLine 命令", isOn: Binding(
                    get: { viewModel.config.forwardUpstreamStatusLine },
                    set: { val in viewModel.updateConfig { $0.forwardUpstreamStatusLine = val } }
                ))

                if !viewModel.config.upstreamStatusLineCommand
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(viewModel.config.upstreamStatusLineCommand)
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                switchRow("在 agy 终端状态栏追加紧凑额度", isOn: Binding(
                    get: { viewModel.config.appendQuotaToStatusLine },
                    set: { val in viewModel.updateConfig { $0.appendQuotaToStatusLine = val } }
                ))

                HStack(spacing: 8) {
                    Button("安装 / 修复") {
                        viewModel.installOrRepairStatusLine()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("还原上游") {
                        viewModel.restoreUpstreamStatusLine()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button("数据目录") {
                        viewModel.openDataFolder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11.5))
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }

    @ViewBuilder
    private var statusLineStateRow: some View {
        switch viewModel.statusLineStatus {
        case .installed:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.blue)
                Text("已接入 ~/.gemini/antigravity-cli/settings.json")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
        case .notInstalled(let current):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(current == nil ? "尚未配置 statusLine" : "当前由其它命令占用")
                    .font(.system(size: 11, weight: .medium))
            }
        case .missingSettings:
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.secondary)
                Text("未找到 ~/.gemini/antigravity-cli/settings.json")
                    .font(.system(size: 11))
            }
        }
    }
}

private struct AccountAliasRow: View {
    let email: String
    let maskedEmail: String
    let onCommitAlias: (String) -> Void
    let onDelete: () -> Void

    @State private var aliasText: String

    init(
        email: String,
        maskedEmail: String,
        initialAlias: String,
        onCommitAlias: @escaping (String) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.email = email
        self.maskedEmail = maskedEmail
        self.onCommitAlias = onCommitAlias
        self.onDelete = onDelete
        self._aliasText = State(initialValue: initialAlias)
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(maskedEmail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                TextField("自定义别名（回车保存）", text: $aliasText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .onSubmit {
                        onCommitAlias(aliasText)
                    }
                    .onDisappear {
                        onCommitAlias(aliasText)
                    }
            }

            Button(role: .destructive) {
                onDelete()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("移除此账号的本地快照")
        }
    }
}
