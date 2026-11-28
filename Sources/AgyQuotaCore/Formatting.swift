import Foundation

/// 本地数值与时间格式化工具
public enum Formatting {
    /// 中文倒计时，例如 "4 小时 12 分"、"38 分 15 秒"、"已到期"
    public static func countdownString(to target: Date, from now: Date = Date()) -> String {
        let diff = Int(target.timeIntervalSince(now))
        if diff <= 0 {
            return "已到期"
        }
        let days = diff / 86400
        let hours = (diff % 86400) / 3600
        let minutes = (diff % 3600) / 60
        let seconds = diff % 60

        if days > 0 {
            return "\(days) 天 \(hours) 小时"
        }
        if hours > 0 {
            return "\(hours) 小时 \(minutes) 分"
        }
        if minutes > 0 {
            return "\(minutes) 分 \(seconds) 秒"
        }
        return "\(seconds) 秒"
    }

    /// 紧凑英文/符号倒计时，用于状态栏与窄徽章，例如 "4h12m"
    public static func compactCountdown(to target: Date, from now: Date = Date()) -> String {
        let diff = Int(target.timeIntervalSince(now))
        if diff <= 0 { return "0m" }
        let days = diff / 86400
        let hours = (diff % 86400) / 3600
        let minutes = (diff % 3600) / 60
        if days > 0 { return "\(days)d\(hours)h" }
        if hours > 0 { return "\(hours)h\(minutes)m" }
        return "\(max(1, minutes))m"
    }

    /// 中文相对时间，例如 "刚刚"、"5 分钟前"、"2 小时前"
    public static func relativeTimeString(from date: Date, to now: Date = Date()) -> String {
        let diff = max(0, Int(now.timeIntervalSince(date)))
        if diff < 30 {
            return "刚刚"
        }
        if diff < 3600 {
            return "\(diff / 60) 分钟前"
        }
        if diff < 86400 {
            return "\(diff / 3600) 小时前"
        }
        return "\(diff / 86400) 天前"
    }

    /// Token 紧凑数值格式，例如 "1.42M"、"86.4K"、"920"
    public static func compactTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.2fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    /// 百分比格式
    public static func percentString(_ value: Double) -> String {
        if value >= 99.95 || value <= 0.05 || abs(value.rounded() - value) < 0.05 {
            return String(format: "%.0f%%", value)
        }
        return String(format: "%.1f%%", value)
    }

    /// 邮箱隐私打码，例如 "rom***@gmail.com"
    public static func maskEmailAddress(_ email: String) -> String {
        let parts = email.split(separator: "@", maxSplits: 1)
        guard parts.count == 2 else { return email }
        let local = String(parts[0])
        let domain = String(parts[1])
        let prefixLen = min(3, local.count)
        let prefix = String(local.prefix(prefixLen))
        return "\(prefix)***@\(domain)"
    }
}
