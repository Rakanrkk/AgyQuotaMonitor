import Charts
import SwiftUI
import AgyQuotaCore

struct LocalUsageSectionView: View {
    @Bindable var viewModel: MonitorViewModel

    private struct ChartSlice: Identifiable {
        let id: String
        let label: String
        let category: String
        let tokens: Int
    }

    var body: some View {
        let stats = viewModel.currentUsageStats

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("本机对话消耗")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Picker("时间窗口", selection: $viewModel.selectedUsageWindow) {
                    ForEach(MonitorViewModel.UsageWindowSelection.allCases) { window in
                        Text(window.rawValue).tag(window)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
                .controlSize(.mini)
            }

            HStack(spacing: 8) {
                kpiCard(
                    title: "模型调用",
                    value: "\(stats.invocations) 次",
                    subtitle: "已扫 \(viewModel.usageSnapshot.scannedFilesCount) 会话"
                )
                kpiCard(
                    title: "Token 总量",
                    value: Formatting.compactTokens(stats.totalTokens),
                    subtitle: "新 \(shortToken(stats.freshInputTokens)) / 出 \(shortToken(stats.outputTokens))"
                )
                kpiCard(
                    title: "缓存命中率",
                    value: Formatting.percentString(stats.cacheHitRate * 100),
                    subtitle: "省 \(shortToken(stats.cacheReadTokens))"
                )
            }

            chartSection(stats: stats)
            modelBreakdownSection(stats: stats)
            sourceBreakdownSection(stats: stats)
        }
    }

    private func shortToken(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.0fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    private func kpiCard(title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func chartSection(stats: WindowUsageStats) -> some View {
        let slices = buildChartSlices(from: stats.chartBuckets)
        let tickLabels = xAxisTickLabels(from: stats.chartBuckets)

        VStack(alignment: .leading, spacing: 6) {
            if stats.totalTokens == 0 || slices.isEmpty {
                HStack {
                    Spacer()
                    Text("当前窗口暂无本地对话记录")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(height: 92)
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Chart(slices) { slice in
                    BarMark(
                        x: .value("时段", slice.label),
                        y: .value("Token", slice.tokens)
                    )
                    .foregroundStyle(by: .value("构成", slice.category))
                    .cornerRadius(2)
                }
                .chartForegroundStyleScale([
                    "缓存命中": Color(red: 0.22, green: 0.74, blue: 0.97).opacity(0.75),
                    "净新输入": Color(red: 0.00, green: 0.48, blue: 1.00),
                    "输出": Color(red: 0.39, green: 0.40, blue: 0.95)
                ])
                .chartXAxis {
                    AxisMarks(values: tickLabels) { value in
                        if let label = value.as(String.self) {
                            AxisValueLabel {
                                Text(label)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                            .foregroundStyle(Color.primary.opacity(0.1))
                        if let intVal = value.as(Int.self) {
                            AxisValueLabel {
                                Text(shortToken(intVal))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartLegend(position: .top, alignment: .trailing, spacing: 8)
                .frame(height: 122)
                .padding(10)
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                )
            }
        }
    }

    /// 针对字符串分类 X 轴显式挑选 4~5 个均匀分布刻度，彻底避免标签重叠
    private func xAxisTickLabels(from buckets: [UsageChartBucket]) -> [String] {
        let count = buckets.count
        guard count > 0 else { return [] }
        if count <= 5 {
            return buckets.map(\.label)
        }
        let targetTicks = 4
        var picked: [String] = []
        for i in 0..<targetTicks {
            let idx = Int(round(Double(i) * Double(count - 1) / Double(targetTicks - 1)))
            let label = buckets[min(count - 1, max(0, idx))].label
            if !picked.contains(label) {
                picked.append(label)
            }
        }
        return picked
    }

    private func buildChartSlices(from buckets: [UsageChartBucket]) -> [ChartSlice] {
        var result: [ChartSlice] = []
        result.reserveCapacity(buckets.count * 3)
        for (idx, bucket) in buckets.enumerated() {
            let keyPrefix = "\(idx)-\(bucket.label)"
            result.append(ChartSlice(id: "\(keyPrefix)-cache", label: bucket.label, category: "缓存命中", tokens: bucket.cacheReadTokens))
            result.append(ChartSlice(id: "\(keyPrefix)-fresh", label: bucket.label, category: "净新输入", tokens: bucket.freshInputTokens))
            result.append(ChartSlice(id: "\(keyPrefix)-out", label: bucket.label, category: "输出", tokens: bucket.outputTokens))
        }
        return result
    }

    private func modelBreakdownSection(stats: WindowUsageStats) -> some View {
        let orderedGroups = ModelGroup.allCases.filter { $0 != .other && (stats.byGroup[$0]?.totalTokens ?? 0) > 0 }
        let knownTotalTokens = orderedGroups.reduce(0) { $0 + (stats.byGroup[$1]?.totalTokens ?? 0) }
        return VStack(alignment: .leading, spacing: 6) {
            Text("按模型分组")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            if orderedGroups.isEmpty {
                Text("暂无模型分布数据")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 7) {
                    ForEach(orderedGroups) { group in
                        let summary = stats.byGroup[group] ?? GroupUsageSummary()
                        let ratio = knownTotalTokens > 0 ? Double(summary.totalTokens) / Double(knownTotalTokens) : 0
                        VStack(spacing: 3.5) {
                            HStack {
                                Circle()
                                    .fill(colorForGroup(group))
                                    .frame(width: 6.5, height: 6.5)
                                Text(group.rawValue)
                                    .font(.system(size: 11))
                                Spacer()
                                Text("\(summary.invocations) 次 · \(Formatting.compactTokens(summary.totalTokens))")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(colorForGroup(group).opacity(0.88))
                                        .frame(width: max(3, geo.size.width * CGFloat(ratio)))
                                }
                            }
                            .frame(height: 4.5)
                        }
                    }
                }
                .padding(10)
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                )
            }
        }
    }

    private func sourceBreakdownSection(stats: WindowUsageStats) -> some View {
        let orca = stats.bySource[.orcaCLI] ?? SourceUsageSummary()
        let desktop = stats.bySource[.desktopApp] ?? SourceUsageSummary()
        let total = max(1, orca.totalTokens + desktop.totalTokens)
        let orcaRatio = Double(orca.totalTokens) / Double(total)

        return VStack(alignment: .leading, spacing: 6) {
            Text("按入口来源")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Label("Orca/CLI \(orca.invocations)次 (\(shortToken(orca.totalTokens)))", systemImage: "terminal")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(red: 0.00, green: 0.48, blue: 1.00))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    Label("桌面端 \(desktop.invocations)次 (\(shortToken(desktop.totalTokens)))", systemImage: "macwindow")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(red: 0.39, green: 0.40, blue: 0.95))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                GeometryReader { geo in
                    HStack(spacing: 1.5) {
                        if orca.totalTokens > 0 {
                            Rectangle()
                                .fill(Color(red: 0.00, green: 0.48, blue: 1.00).opacity(0.85))
                                .frame(width: max(4, geo.size.width * CGFloat(orcaRatio)))
                        }
                        if desktop.totalTokens > 0 {
                            Rectangle()
                                .fill(Color(red: 0.39, green: 0.40, blue: 0.95).opacity(0.85))
                                .frame(maxWidth: .infinity)
                        }
                        if orca.totalTokens == 0 && desktop.totalTokens == 0 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.08))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 6)
            }
            .padding(10)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
    }

    private func colorForGroup(_ group: ModelGroup) -> Color {
        switch group {
        case .geminiPro: return Color(red: 0.00, green: 0.48, blue: 1.00)
        case .geminiFlash: return Color(red: 0.22, green: 0.74, blue: 0.97)
        case .partner: return Color(red: 0.39, green: 0.40, blue: 0.95)
        case .other: return .gray
        }
    }
}
