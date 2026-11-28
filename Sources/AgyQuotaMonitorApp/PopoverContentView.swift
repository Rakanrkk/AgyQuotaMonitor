import SwiftUI
import AgyQuotaCore

struct PopoverContentView: View {
    @Bindable var viewModel: MonitorViewModel

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            if let feedback = viewModel.feedbackMessage {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.feedbackIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(viewModel.feedbackIsError ? .red : .blue)
                    Text(feedback)
                        .font(.system(size: 11))
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    viewModel.feedbackIsError
                        ? Color.red.opacity(0.12)
                        : Color.blue.opacity(0.12)
                )
            }

            Divider()
                .opacity(0.4)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 11) {
                    switch viewModel.currentTab {
                    case .quota:
                        OfficialQuotaSectionView(viewModel: viewModel)
                    case .usage:
                        LocalUsageSectionView(viewModel: viewModel)
                    case .settings:
                        SettingsPanelView(viewModel: viewModel)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
                .opacity(0.4)

            footerBar
        }
        // 固定统一尺寸并复用 macOS MenuBarExtra 原生圆角玻璃背景，避免切换 Tab 时窗口不回缩造成上下透明空隙或直角断层
        .frame(width: 388, height: 530)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            // 左侧胶囊 Tab：额度 | 用量
            HStack(spacing: 2) {
                tabPill(title: "额度", tab: .quota)
                tabPill(title: "用量", tab: .usage)
            }
            .padding(2)
            .background(Color.primary.opacity(0.07))
            .clipShape(Capsule())

            Spacer()

            // 右侧操作图标：统一无窗口 Headless 刷新 & 设置
            Button {
                Task { await viewModel.refreshQuotaHeadless() }
            } label: {
                Group {
                    if viewModel.isSyncingQuota {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 26, height: 26)
                .background(Color.primary.opacity(0.06))
                .clipShape(Circle())
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isSyncingQuota)
            .help("刷新当前账号额度与本地用量")

            Button {
                viewModel.currentTab = viewModel.currentTab == .settings ? .quota : .settings
            } label: {
                Image(systemName: viewModel.currentTab == .settings ? "xmark" : "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(viewModel.currentTab == .settings ? Color.accentColor : .secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        viewModel.currentTab == .settings
                            ? Color.accentColor.opacity(0.18)
                            : Color.primary.opacity(0.06)
                    )
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(viewModel.currentTab == .settings ? "返回" : "设置")
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }

    private func tabPill(title: String, tab: MonitorViewModel.PanelTab) -> some View {
        let isActive = viewModel.currentTab == tab
        return Button {
            withAnimation(.easeInOut(duration: 0.14)) {
                viewModel.currentTab = tab
            }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? .primary : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(
                    Group {
                        if isActive {
                            Capsule()
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.92))
                                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                        } else {
                            Color.clear
                        }
                    }
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var footerBar: some View {
        HStack(spacing: 6) {
            if viewModel.isSyncingQuota {
                ProgressView()
                    .controlSize(.mini)
                Text("正在刷新当前账号额度...")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text("\(viewModel.orderedAccounts.count) 个账号")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                if let capturedAt = viewModel.ringAccount?.capturedAt {
                    Text("·")
                        .foregroundStyle(.quaternary)
                    Text("最近同步 \(Formatting.relativeTimeString(from: capturedAt, to: viewModel.now))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button("退出") {
                viewModel.quitApp()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
    }
}
