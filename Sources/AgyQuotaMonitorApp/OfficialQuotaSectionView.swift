import SwiftUI
import AgyQuotaCore

struct OfficialQuotaSectionView: View {
    @Bindable var viewModel: MonitorViewModel
    @Environment(\.colorScheme) private var colorScheme

    private static let skyGradient = LinearGradient(
        colors: [
            Color(red: 0.00, green: 0.48, blue: 1.00), // #007AFF
            Color(red: 0.22, green: 0.74, blue: 0.97)  // #38BDF8
        ],
        startPoint: .leading,
        endPoint: .trailing
    )

    private static let indigoGradient = LinearGradient(
        colors: [
            Color(red: 0.31, green: 0.27, blue: 0.90), // #4F46E5
            Color(red: 0.49, green: 0.51, blue: 0.96)  // #7D83F5
        ],
        startPoint: .leading,
        endPoint: .trailing
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let unsynced = viewModel.unsyncedActiveEmail {
                unsyncedBanner(email: unsynced)
            }

            if viewModel.orderedAccounts.isEmpty {
                emptyStateCard
            } else {
                ForEach(viewModel.orderedAccounts) { account in
                    accountCard(account)
                }
            }
        }
    }

    private func unsyncedBanner(email: String) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.blue.opacity(0.85))
                .frame(width: 6, height: 6)
            Text("当前账号 \(viewModel.formattedEmail(email)) 待同步")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button(viewModel.isSyncingQuota ? "刷新中..." : "刷新") {
                Task { await viewModel.refreshQuotaHeadless() }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(viewModel.isSyncingQuota)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.blue.opacity(0.24), lineWidth: 1)
        )
    }

    private func accountCard(_ account: AccountQuotaState) -> some View {
        let isRingSource = (account.email == viewModel.ringSourceEmail)
        let isPinned = (viewModel.config.pinnedRingAccountEmail == account.email)
        let showPinControl = viewModel.orderedAccounts.count > 1 || isPinned

        let gemini5h = account.bucket(pool: .gemini, window: .fiveHour)
        let gemini7d = account.bucket(pool: .gemini, window: .sevenDay)
        let partner5h = account.bucket(pool: .claudeGPT, window: .fiveHour)
        let partner7d = account.bucket(pool: .claudeGPT, window: .sevenDay)
        let extras = account.extraBuckets

        return VStack(alignment: .leading, spacing: 11) {
            // 卡片头：账号名 + 套餐徽章 + 当前状态 + 固定图标
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 6) {
                        Text(viewModel.displayTitle(for: account.email))
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let tier = account.compactTierLabel {
                            Text(tier)
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.primary.opacity(0.07))
                                .foregroundStyle(.secondary)
                                .clipShape(Capsule())
                        }
                    }

                    if let secondary = viewModel.secondaryEmail(for: account.email) {
                        Text(secondary)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 4)

                if isRingSource {
                    Text(isPinned ? "已固定" : "当前")
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.15))
                        .foregroundStyle(Color.blue)
                        .clipShape(Capsule())
                }

                if showPinControl {
                    Button {
                        viewModel.togglePinRingAccount(account.email)
                    } label: {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 10))
                            .foregroundStyle(isPinned ? Color.blue : .secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.primary.opacity(isPinned ? 0.09 : 0.04))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(isPinned ? "取消固定（恢复自动跟随活跃账号）" : "固定此账号到顶部菜单栏圆环")
                }
            }

            // Gemini 模型池
            poolGroup(title: "Gemini", bucket5h: gemini5h, bucket7d: gemini7d)

            // Claude / GPT 模型池
            poolGroup(title: "Claude / GPT", bucket5h: partner5h, bucket7d: partner7d)

            // 附加桶兜底展示
            if !extras.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("其他")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(extras) { bucket in
                        quotaRow(
                            windowLabel: bucket.displayName,
                            isSevenDay: bucket.window == .sevenDay,
                            bucket: bucket,
                            compactLabelWidth: false
                        )
                    }
                }
            }

            // 卡片底部：同步时间 & 最近模型
            HStack {
                Text("更新于 \(Formatting.relativeTimeString(from: account.capturedAt, to: viewModel.now))")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Spacer()
                if let modelName = account.lastModelDisplayName, !modelName.isEmpty {
                    Text(modelName)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isRingSource ? Color.blue.opacity(0.32) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
    }

    private func poolGroup(
        title: String,
        bucket5h: QuotaBucketSnapshot?,
        bucket7d: QuotaBucketSnapshot?
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)

            quotaRow(windowLabel: "5h", isSevenDay: false, bucket: bucket5h, compactLabelWidth: true)
            quotaRow(windowLabel: "7d", isSevenDay: true, bucket: bucket7d, compactLabelWidth: true)
        }
    }

    private func quotaRow(
        windowLabel: String,
        isSevenDay: Bool,
        bucket: QuotaBucketSnapshot?,
        compactLabelWidth: Bool
    ) -> some View {
        let now = viewModel.now
        let disabled = bucket?.disabled ?? false
        let idleFull = bucket?.isIdleFullWindow ?? false
        let expired = bucket?.isResetWindowExpired(at: now) ?? false
        let pct = bucket?.remainingPercent
        let pace = viewModel.config.showPaceMarker ? bucket?.paceRemainingFraction(at: now) : nil
        let gradient = isSevenDay ? Self.indigoGradient : Self.skyGradient

        return HStack(spacing: 8) {
            Text(windowLabel)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: compactLabelWidth ? 20 : nil, alignment: .leading)
                .lineLimit(1)

            // 蓝色进度条 + Pace 刻度线
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    if expired {
                        Capsule()
                            .strokeBorder(
                                Color.blue.opacity(0.35),
                                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                            )
                            .background(Capsule().fill(Color.blue.opacity(0.06)))
                            .frame(height: 7)
                    } else {
                        Capsule()
                            .fill(Color.primary.opacity(0.09))
                            .frame(height: 7)

                        if !disabled, let pct {
                            let fillWidth = pct <= 0.1
                                ? 0
                                : max(6, width * CGFloat(pct / 100.0))
                            if fillWidth > 0 {
                                Capsule()
                                    .fill(gradient)
                                    .frame(width: min(width, fillWidth), height: 7)
                            }
                        }
                    }

                    if let pace, !expired, !disabled {
                        let markerX = max(1.5, min(width - 1.5, width * CGFloat(pace)))
                        let onFilledBar = (pct ?? 0) / 100.0 >= pace
                        let tickColor: Color = (colorScheme == .dark || onFilledBar)
                            ? Color.white.opacity(0.95)
                            : Color.primary.opacity(0.55)
                        let haloColor: Color = (colorScheme == .dark || onFilledBar)
                            ? Color.black.opacity(0.35)
                            : Color.white.opacity(0.75)

                        Capsule()
                            .fill(tickColor)
                            .frame(width: 1.8, height: 11)
                            .shadow(color: haloColor, radius: 1, x: 0, y: 0)
                            .offset(x: markerX - 0.9)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 12)

            // 剩余百分比（低额时数字旁以小色点辅助）
            HStack(spacing: 3.5) {
                if !disabled && !expired, let pct, let dotColor = alertDotColor(for: pct) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 5, height: 5)
                }

                Text(percentLabel(disabled: disabled, expired: expired, pct: pct, amount: bucket?.remainingAmount))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(expired || disabled || pct == nil ? .secondary : .primary)
            }
            .frame(width: 52, alignment: .trailing)

            // 倒计时 / 满额 / 待同步
            Text(countdownLabel(bucket: bucket, disabled: disabled, idleFull: idleFull, expired: expired, now: now))
                .font(.system(size: 10.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(expired ? Color.blue : .secondary)
                .frame(width: 50, alignment: .trailing)
                .lineLimit(1)
        }
    }

    private func percentLabel(disabled: Bool, expired: Bool, pct: Double?, amount: Double?) -> String {
        if disabled { return "停用" }
        if expired { return "--" }
        if let pct { return Formatting.percentString(pct) }
        if let amount { return String(format: "%.0f", amount) }
        return "--"
    }

    private func countdownLabel(
        bucket: QuotaBucketSnapshot?,
        disabled: Bool,
        idleFull: Bool,
        expired: Bool,
        now: Date
    ) -> String {
        if disabled { return "--" }
        if idleFull { return "满额" }
        if expired { return "待同步" }
        if let reset = bucket?.resetTime, bucket?.hasValidResetTime == true {
            return Formatting.compactCountdown(to: reset, from: now)
        }
        return "--"
    }

    private func alertDotColor(for percent: Double) -> Color? {
        if percent < 20.0 || percent <= Double(viewModel.config.criticalThresholdPercent) {
            return Color(red: 1.00, green: 0.27, blue: 0.23) // 珊瑚红（与菜单栏 <20% 同步）
        }
        if percent <= Double(viewModel.config.warningThresholdPercent) {
            return Color(red: 1.00, green: 0.62, blue: 0.04) // 琥珀橙
        }
        return nil
    }

    private var emptyStateCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("暂无账号额度记录")
                .font(.system(size: 13, weight: .semibold))

            Text("点击下方按钮即可静默获取当前 agy 账号的 5h / 7d 剩余额度与重置倒计时。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                Task { await viewModel.refreshQuotaHeadless() }
            } label: {
                HStack(spacing: 6) {
                    if viewModel.isSyncingQuota {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11))
                    }
                    Text(viewModel.isSyncingQuota ? "正在刷新..." : "立即刷新当前账号额度")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(viewModel.isSyncingQuota)
        }
        .padding(14)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
