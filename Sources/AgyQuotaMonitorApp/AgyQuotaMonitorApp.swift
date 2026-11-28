import AppKit
import Darwin
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 忽略 SIGPIPE，避免 PTY / 管道对端提前关闭时触发进程静默退出
        Darwin.signal(SIGPIPE, SIG_IGN)
        // 作为纯菜单栏常驻应用运行，不在 Dock 栏占据图标
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct AgyQuotaMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel = MonitorViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverContentView(viewModel: viewModel)
        } label: {
            MenuBarLabelView(viewModel: viewModel)
        }
        .menuBarExtraStyle(.window)
    }
}
