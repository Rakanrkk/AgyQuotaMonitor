import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_1024_png>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size: CGFloat = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

// 1. 深邃夜蓝圆角背景
let rect = CGRect(x: 40, y: 40, width: size - 80, height: size - 80)
let bgPath = CGPath(roundedRect: rect, cornerWidth: 215, cornerHeight: 215, transform: nil)
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

let bgColors = [
    CGColor(red: 0.06, green: 0.09, blue: 0.16, alpha: 1.0),
    CGColor(red: 0.09, green: 0.14, blue: 0.25, alpha: 1.0),
    CGColor(red: 0.12, green: 0.14, blue: 0.31, alpha: 1.0)
] as CFArray
if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: size),
        end: CGPoint(x: size, y: 0),
        options: []
    )
}
ctx.restoreGState()

// 内高光细描边
ctx.saveGState()
ctx.addPath(bgPath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
ctx.setLineWidth(8)
ctx.strokePath()
ctx.restoreGState()

// 2. 整圆柔和轨道
let center = CGPoint(x: size / 2, y: size / 2)
let radius: CGFloat = 296
let ringWidth: CGFloat = 86

ctx.saveGState()
ctx.setLineWidth(ringWidth)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.strokePath()
ctx.restoreGState()

// 3. 上半天青蓝 5h 弧（左侧 180° 向右延伸至 ~72%）与下半靛紫蓝 7d 弧（左侧 180° 向右延伸至 ~86%），左侧接缝平滑过渡
func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
    return t * t * (3.0 - 2.0 * t)
}

func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> CGColor {
    let c = max(0.0, min(1.0, t))
    return CGColor(
        red: a.0 + (b.0 - a.0) * c,
        green: a.1 + (b.1 - a.1) * c,
        blue: a.2 + (b.2 - a.2) * c,
        alpha: 1.0
    )
}

let skyBlue = (0.22, 0.74, 0.97)
let indigo = (0.49, 0.51, 0.96)
let seamMid = (
    (skyBlue.0 + indigo.0) * 0.5,
    (skyBlue.1 + indigo.1) * 0.5,
    (skyBlue.2 + indigo.2) * 0.5
)

let upperSweep = 180.0 * 0.72
let lowerSweep = 180.0 * 0.86
let step = 2.0

// 上半弧：180° -> 180° - upperSweep
var deg = 180.0
while deg > 180.0 - upperSweep {
    let segEnd = max(180.0 - upperSweep, deg - step)
    let mid = (deg + segEnd) * 0.5
    let dLeft = abs(180.0 - mid)
    let t = smoothstep(0.0, 26.0, dLeft)
    let color = mix(seamMid, skyBlue, t)

    ctx.saveGState()
    ctx.setLineCap(.butt)
    ctx.setLineWidth(ringWidth)
    ctx.setStrokeColor(color)
    ctx.addArc(
        center: center,
        radius: radius,
        startAngle: CGFloat((deg + 0.5) * .pi / 180.0),
        endAngle: CGFloat((segEnd - 0.5) * .pi / 180.0),
        clockwise: true
    )
    ctx.strokePath()
    ctx.restoreGState()
    deg = segEnd
}

// 下半弧：180° -> 180° + lowerSweep
deg = 180.0
while deg < 180.0 + lowerSweep {
    let segEnd = min(180.0 + lowerSweep, deg + step)
    let mid = (deg + segEnd) * 0.5
    let dLeft = abs(mid - 180.0)
    let t = smoothstep(0.0, 26.0, dLeft)
    let color = mix(seamMid, indigo, t)

    ctx.saveGState()
    ctx.setLineCap(.butt)
    ctx.setLineWidth(ringWidth)
    ctx.setStrokeColor(color)
    ctx.addArc(
        center: center,
        radius: radius,
        startAngle: CGFloat((deg - 0.5) * .pi / 180.0),
        endAngle: CGFloat((segEnd + 0.5) * .pi / 180.0),
        clockwise: false
    )
    ctx.strokePath()
    ctx.restoreGState()
    deg = segEnd
}

// 开放端圆帽
func drawCap(atAngleDeg angleDeg: Double, color: (Double, Double, Double)) {
    let rad = CGFloat(angleDeg * .pi / 180.0)
    let pt = CGPoint(x: center.x + cos(rad) * radius, y: center.y + sin(rad) * radius)
    let r = ringWidth / 2
    ctx.saveGState()
    ctx.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: ringWidth, height: ringWidth))
    ctx.restoreGState()
}

drawCap(atAngleDeg: 180.0 - upperSweep, color: skyBlue)
drawCap(atAngleDeg: 180.0 + lowerSweep, color: indigo)

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to make CGImage\n", stderr)
    exit(1)
}
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outputPath))
print("Generated icon PNG at \(outputPath)")
