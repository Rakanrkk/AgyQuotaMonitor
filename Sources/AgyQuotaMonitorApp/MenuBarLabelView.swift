import SwiftUI
import AgyQuotaCore

/// 顶部菜单栏纯圆环视图（零文字，随当前登录/最新调用账号及明暗外观实时刷新）
struct MenuBarLabelView: View {
    let viewModel: MonitorViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let image = MenuBarRingRenderer.render(
            style: viewModel.config.ringStyle,
            metrics: viewModel.menuBarRingMetrics,
            isDark: colorScheme == .dark
        )
        Image(nsImage: image)
            .renderingMode(.original)
            .accessibilityLabel(viewModel.menuBarAccessibilityLabel)
    }
}
