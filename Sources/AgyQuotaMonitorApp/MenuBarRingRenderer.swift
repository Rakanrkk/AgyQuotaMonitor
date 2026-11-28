import AppKit
import CoreGraphics
import Foundation
import AgyQuotaCore

/// 纯 CoreGraphics 矢量菜单栏圆环渲染器（零文字，支持 E / B / C / D 四款样式及亮/暗色自适应）
enum MenuBarRingRenderer {
    struct RGBA {
        let r: Double
        let g: Double
        let b: Double
        let a: Double

        var cgColor: CGColor {
            CGColor(red: r, green: g, blue: b, alpha: a)
        }

        func mix(_ other: RGBA, t: Double) -> RGBA {
            let c = max(0.0, min(1.0, t))
            return RGBA(
                r: r + (other.r - r) * c,
                g: g + (other.g - g) * c,
                b: b + (other.b - b) * c,
                a: a + (other.a - a) * c
            )
        }
    }

    /// 5h 周期色系（清亮天青蓝 -> 琥珀橙 -> 珊瑚红）
    static func color5h(percent: Double, isDark: Bool) -> RGBA {
        if percent < 20.0 {
            return isDark
                ? RGBA(r: 1.00, g: 0.27, b: 0.23, a: 1.0) // #FF453A
                : RGBA(r: 0.86, g: 0.15, b: 0.15, a: 1.0) // #DC2626
        }
        if percent <= 50.0 {
            return isDark
                ? RGBA(r: 1.00, g: 0.62, b: 0.04, a: 1.0) // #FF9F0A
                : RGBA(r: 0.85, g: 0.47, b: 0.02, a: 1.0) // #D97706
        }
        return isDark
            ? RGBA(r: 0.22, g: 0.74, b: 0.97, a: 1.0) // #38BDF8
            : RGBA(r: 0.01, g: 0.52, b: 0.78, a: 1.0) // #0284C7
    }

    /// 7d 周期色系（沉稳靛紫蓝 -> 暖紫红 -> 深绯红，全状态与 5h 明确区分）
    static func color7d(percent: Double, isDark: Bool) -> RGBA {
        if percent < 20.0 {
            return isDark
                ? RGBA(r: 0.96, g: 0.25, b: 0.37, a: 1.0) // #F43F5E
                : RGBA(r: 0.75, g: 0.07, b: 0.24, a: 1.0) // #BE123C
        }
        if percent <= 50.0 {
            return isDark
                ? RGBA(r: 0.85, g: 0.27, b: 0.94, a: 1.0) // #D946EF
                : RGBA(r: 0.64, g: 0.11, b: 0.69, a: 1.0) // #A21CAF
        }
        return isDark
            ? RGBA(r: 0.51, g: 0.55, b: 0.97, a: 1.0) // #818CF8
            : RGBA(r: 0.31, g: 0.27, b: 0.90, a: 1.0) // #4F46E5
    }

    private static func trackColor(isDark: Bool) -> RGBA {
        isDark
            ? RGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.24)
            : RGBA(r: 0.06, g: 0.09, b: 0.16, a: 0.19)
    }

    private static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    static func baseSize(for style: MenuBarRingStyle) -> NSSize {
        switch style {
        case .twinRings:
            return NSSize(width: 32, height: 18)
        case .splitHalf, .openGauge, .ringPlusBar:
            return NSSize(width: 18, height: 18)
        }
    }

    /// 渲染菜单栏或设置预览用高清矢量 NSImage
    static func render(
        style: MenuBarRingStyle,
        metrics: RingMetrics,
        isDark: Bool,
        scale: CGFloat = 1.0
    ) -> NSImage {
        let base = baseSize(for: style)
        let size = NSSize(width: base.width * scale, height: base.height * scale)

        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.scaleBy(x: scale, y: scale)

            switch style {
            case .splitHalf:
                drawSplitHalf(ctx: ctx, metrics: metrics, isDark: isDark)
            case .openGauge:
                drawOpenGauge(ctx: ctx, metrics: metrics, isDark: isDark)
            case .twinRings:
                drawTwinRings(ctx: ctx, metrics: metrics, isDark: isDark)
            case .ringPlusBar:
                drawRingPlusBar(ctx: ctx, metrics: metrics, isDark: isDark)
            }

            ctx.restoreGState()
            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: - E · 上下分裂圆环（上半 5h / 下半 7d，从右往左消耗，接缝处轻微颜色过渡）

    private static func drawSplitHalf(ctx: CGContext, metrics: RingMetrics, isDark: Bool) {
        let center = CGPoint(x: 9.0, y: 9.0)
        let radius: CGFloat = 6.5
        let lineWidth: CGFloat = 2.45

        // 整圆底轨
        ctx.saveGState()
        ctx.setLineWidth(lineWidth)
        ctx.setStrokeColor(trackColor(isDark: isDark).cgColor)
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()

        let pct5h = metrics.pct5h
        let pct7d = metrics.pct7d
        let frac5h = pct5h.map { max(0.0, min(1.0, $0 / 100.0)) } ?? 0.0
        let frac7d = pct7d.map { max(0.0, min(1.0, $0 / 100.0)) } ?? 0.0

        let has5h = frac5h > 0.004
        let has7d = frac7d > 0.004
        guard has5h || has7d else { return }

        let c5 = color5h(percent: pct5h ?? 100.0, isDark: isDark)
        let c7 = color7d(percent: pct7d ?? 100.0, isDark: isDark)
        let bothActive = has5h && has7d
        let seamMid = c5.mix(c7, t: 0.5)
        let rightSeamBlend = bothActive && frac5h > 0.92 && frac7d > 0.92

        let stepDeg = 3.0
        let overlapDeg = 0.65
        let sweep5h = frac5h * 180.0
        let sweep7d = frac7d * 180.0
        // 接缝过渡带按较短弧自适应缩放，避免低剩余量时整条短弧被混色吞没
        let leftBlendZone = min(14.0, max(5.0, min(sweep5h, sweep7d) * 0.35))

        // 上半 5h：锚定最左 180°，顺时针经 90° 向右延伸至 180° - frac5h * 180°（消耗时从右往左退缩）
        if has5h {
            let targetEnd = 180.0 - sweep5h
            var cur = 180.0
            while cur > targetEnd + 0.01 {
                let next = max(targetEnd, cur - stepDeg)
                let mid = (cur + next) * 0.5
                var segColor = c5

                if bothActive {
                    let dLeft = abs(180.0 - mid)
                    if dLeft < leftBlendZone {
                        let t = smoothstep(0.0, leftBlendZone, dLeft)
                        segColor = seamMid.mix(c5, t: t)
                    }
                    if rightSeamBlend && mid < 14.0 {
                        let t = smoothstep(0.0, 14.0, mid)
                        let rightMid = c5.mix(seamMid, t: 0.65)
                        segColor = rightMid.mix(segColor, t: t)
                    }
                }

                let startRad = CGFloat(min(180.0, cur + (cur < 180.0 ? overlapDeg : 0.0)) * .pi / 180.0)
                let endRad = CGFloat(max(targetEnd, next - (next > targetEnd ? overlapDeg : 0.0)) * .pi / 180.0)

                ctx.saveGState()
                ctx.setLineCap(.butt)
                ctx.setLineWidth(lineWidth)
                ctx.setStrokeColor(segColor.cgColor)
                ctx.addArc(center: center, radius: radius, startAngle: startRad, endAngle: endRad, clockwise: true)
                ctx.strokePath()
                ctx.restoreGState()

                cur = next
            }

            // 开放消耗端圆头端帽
            if !(frac5h > 0.992 && frac7d > 0.992) {
                let tipColor = (rightSeamBlend && targetEnd < 14.0)
                    ? c5.mix(seamMid, t: 0.65 * (1.0 - smoothstep(0.0, 14.0, targetEnd)))
                    : c5
                drawRoundCap(ctx: ctx, center: center, radius: radius, angleDeg: targetEnd, diameter: lineWidth, color: tipColor)
            }
            if !bothActive {
                drawRoundCap(ctx: ctx, center: center, radius: radius, angleDeg: 180.0, diameter: lineWidth, color: c5)
            }
        }

        // 下半 7d：锚定最左 180°，逆时针经 270° 向右延伸至 180° + frac7d * 180°（消耗时从右往左退缩）
        if has7d {
            let targetEnd = 180.0 + sweep7d
            var cur = 180.0
            while cur < targetEnd - 0.01 {
                let next = min(targetEnd, cur + stepDeg)
                let mid = (cur + next) * 0.5
                var segColor = c7

                if bothActive {
                    let dLeft = abs(mid - 180.0)
                    if dLeft < leftBlendZone {
                        let t = smoothstep(0.0, leftBlendZone, dLeft)
                        segColor = seamMid.mix(c7, t: t)
                    }
                    if rightSeamBlend {
                        let dRight = abs(360.0 - mid)
                        if dRight < 14.0 {
                            let t = smoothstep(0.0, 14.0, dRight)
                            let rightMid = c7.mix(seamMid, t: 0.65)
                            segColor = rightMid.mix(segColor, t: t)
                        }
                    }
                }

                let startRad = CGFloat(max(180.0, cur - (cur > 180.0 ? overlapDeg : 0.0)) * .pi / 180.0)
                let endRad = CGFloat(min(targetEnd, next + (next < targetEnd ? overlapDeg : 0.0)) * .pi / 180.0)

                ctx.saveGState()
                ctx.setLineCap(.butt)
                ctx.setLineWidth(lineWidth)
                ctx.setStrokeColor(segColor.cgColor)
                ctx.addArc(center: center, radius: radius, startAngle: startRad, endAngle: endRad, clockwise: false)
                ctx.strokePath()
                ctx.restoreGState()

                cur = next
            }

            if !(frac5h > 0.992 && frac7d > 0.992) {
                let dRight = abs(360.0 - targetEnd)
                let tipColor = (rightSeamBlend && dRight < 14.0)
                    ? c7.mix(seamMid, t: 0.65 * (1.0 - smoothstep(0.0, 14.0, dRight)))
                    : c7
                drawRoundCap(ctx: ctx, center: center, radius: radius, angleDeg: targetEnd, diameter: lineWidth, color: tipColor)
            }
            if !bothActive {
                drawRoundCap(ctx: ctx, center: center, radius: radius, angleDeg: 180.0, diameter: lineWidth, color: c7)
            }
        }

        // 左侧 9 点接缝微补一粒中点色，消除上下半圆对接时的 subpixel 缝隙
        if bothActive {
            drawRoundCap(ctx: ctx, center: center, radius: radius, angleDeg: 180.0, diameter: lineWidth * 0.96, color: seamMid)
        }
    }

    // MARK: - B · 270° 开口表盘环（底部 76° 开口，展示 5h/7d 中更紧缺周期及对应色系）

    private static func drawOpenGauge(ctx: CGContext, metrics: RingMetrics, isDark: Bool) {
        let center = CGPoint(x: 9.0, y: 9.0)
        let radius: CGFloat = 6.5
        let lineWidth: CGFloat = 2.45
        let startDeg = 232.0
        let totalSweep = 284.0
        let endTrackDeg = startDeg - totalSweep // -52°

        // 开口轨道
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(lineWidth)
        ctx.setStrokeColor(trackColor(isDark: isDark).cgColor)
        ctx.addArc(
            center: center,
            radius: radius,
            startAngle: CGFloat(startDeg * .pi / 180.0),
            endAngle: CGFloat(endTrackDeg * .pi / 180.0),
            clockwise: true
        )
        ctx.strokePath()
        ctx.restoreGState()

        // 选择当前更紧缺的周期及其对应色系
        let chosen: (pct: Double, color: RGBA)?
        switch (metrics.pct5h, metrics.pct7d) {
        case let (p5?, p7?):
            if p5 <= p7 {
                chosen = (p5, color5h(percent: p5, isDark: isDark))
            } else {
                chosen = (p7, color7d(percent: p7, isDark: isDark))
            }
        case let (p5?, nil):
            chosen = (p5, color5h(percent: p5, isDark: isDark))
        case let (nil, p7?):
            chosen = (p7, color7d(percent: p7, isDark: isDark))
        case (nil, nil):
            chosen = nil
        }

        guard let chosen else { return }
        let frac = max(0.0, min(1.0, chosen.pct / 100.0))
        guard frac > 0.004 else { return }

        let activeEndDeg = startDeg - totalSweep * frac
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(lineWidth)
        ctx.setStrokeColor(chosen.color.cgColor)
        ctx.addArc(
            center: center,
            radius: radius,
            startAngle: CGFloat(startDeg * .pi / 180.0),
            endAngle: CGFloat(activeEndDeg * .pi / 180.0),
            clockwise: true
        )
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: - C · 并排双小环（左 5h · 右 7d，独立色系）

    private static func drawTwinRings(ctx: CGContext, metrics: RingMetrics, isDark: Bool) {
        let radius: CGFloat = 5.3
        let lineWidth: CGFloat = 2.1

        drawSingleRing(
            ctx: ctx,
            center: CGPoint(x: 8.0, y: 9.0),
            radius: radius,
            lineWidth: lineWidth,
            percent: metrics.pct5h,
            color: metrics.pct5h.map { color5h(percent: $0, isDark: isDark) },
            isDark: isDark
        )
        drawSingleRing(
            ctx: ctx,
            center: CGPoint(x: 24.0, y: 9.0),
            radius: radius,
            lineWidth: lineWidth,
            percent: metrics.pct7d,
            color: metrics.pct7d.map { color7d(percent: $0, isDark: isDark) },
            isDark: isDark
        )
    }

    // MARK: - D · 圆环 + 底部微条（上环 5h · 下方微条 7d，视觉体量均衡匹配圆环）

    private static func drawRingPlusBar(ctx: CGContext, metrics: RingMetrics, isDark: Bool) {
        // 上方圆环：中心 (9, 11.4)，半径 4.4，线宽 2.0（外径 10.8pt，占 y = 6.0...16.8）
        drawSingleRing(
            ctx: ctx,
            center: CGPoint(x: 9.0, y: 11.4),
            radius: 4.4,
            lineWidth: 2.0,
            percent: metrics.pct5h,
            color: metrics.pct5h.map { color5h(percent: $0, isDark: isDark) },
            isDark: isDark
        )

        // 下方直条：宽 9.2pt（约圆环外径的 85%，视觉大小感受均衡不显宽笨），高 2.3pt，y = 1.45...3.75
        let barWidth: CGFloat = 9.2
        let barHeight: CGFloat = 2.3
        let barRect = CGRect(
            x: (18.0 - barWidth) * 0.5,
            y: 1.45,
            width: barWidth,
            height: barHeight
        )
        let corner = barHeight * 0.5
        let trackPath = CGPath(roundedRect: barRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        ctx.saveGState()
        ctx.addPath(trackPath)
        ctx.setFillColor(trackColor(isDark: isDark).cgColor)
        ctx.fillPath()

        if let pct7d = metrics.pct7d {
            let frac = max(0.0, min(1.0, pct7d / 100.0))
            if frac > 0.004 {
                ctx.addPath(trackPath)
                ctx.clip()
                let fillWidth = max(barHeight, barWidth * CGFloat(frac))
                let fillRect = CGRect(x: barRect.minX, y: barRect.minY, width: fillWidth, height: barHeight)
                let fillPath = CGPath(roundedRect: fillRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
                ctx.addPath(fillPath)
                ctx.setFillColor(color7d(percent: pct7d, isDark: isDark).cgColor)
                ctx.fillPath()
            }
        }
        ctx.restoreGState()
    }

    // MARK: - 通用绘制辅助

    private static func drawSingleRing(
        ctx: CGContext,
        center: CGPoint,
        radius: CGFloat,
        lineWidth: CGFloat,
        percent: Double?,
        color: RGBA?,
        isDark: Bool
    ) {
        ctx.saveGState()
        ctx.setLineWidth(lineWidth)
        ctx.setStrokeColor(trackColor(isDark: isDark).cgColor)
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        if let percent, let color {
            let frac = max(0.0, min(1.0, percent / 100.0))
            if frac > 0.004 {
                let startAngle = CGFloat.pi / 2.0 // 12 点
                let endAngle = startAngle - CGFloat(frac * 2.0 * .pi)
                ctx.setLineCap(.round)
                ctx.setLineWidth(lineWidth)
                ctx.setStrokeColor(color.cgColor)
                ctx.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    private static func drawRoundCap(
        ctx: CGContext,
        center: CGPoint,
        radius: CGFloat,
        angleDeg: Double,
        diameter: CGFloat,
        color: RGBA
    ) {
        let rad = CGFloat(angleDeg * .pi / 180.0)
        let pt = CGPoint(x: center.x + cos(rad) * radius, y: center.y + sin(rad) * radius)
        let half = diameter * 0.5
        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: CGRect(x: pt.x - half, y: pt.y - half, width: diameter, height: diameter))
        ctx.restoreGState()
    }
}
