import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let iconsetDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data {
    let size = NSSize(width: pixelSize, height: pixelSize)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = size

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    let s = CGFloat(pixelSize)
    let pad = s * 0.08
    let rect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let radius = rect.width * 0.225

    // Dark macOS squircle card
    let cardPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.13, green: 0.14, blue: 0.16, alpha: 1.0),
        CGColor(red: 0.06, green: 0.065, blue: 0.075, alpha: 1.0)
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: s / 2, y: rect.maxY), end: CGPoint(x: s / 2, y: rect.minY), options: [])

    // Subtle dashed horizontal reference line
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(red: 0.19, green: 0.84, blue: 0.36, alpha: 0.25))
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.setLineDash(phase: 0, lengths: [s * 0.025, s * 0.022])
    let refY = rect.minY + rect.height * 0.64
    ctx.move(to: CGPoint(x: rect.minX + rect.width * 0.10, y: refY))
    ctx.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.10, y: refY))
    ctx.strokePath()
    ctx.restoreGState()

    // Helper to draw smooth S-curve plateau wave
    func drawWave(points normPts: [(CGFloat, CGFloat)], color: (CGFloat, CGFloat, CGFloat), fillAlphaTop: CGFloat, strokeAlpha: CGFloat) {
        let left = rect.minX + rect.width * 0.10
        let right = rect.maxX - rect.width * 0.10
        let bottom = rect.minY + rect.height * 0.18
        let height = rect.height * 0.56
        let pts = normPts.map { CGPoint(x: left + (right - left) * $0.0, y: bottom + height * $0.1) }

        let curve = CGMutablePath()
        curve.move(to: pts[0])
        for i in 0..<(pts.count - 1) {
            let p0 = pts[i]
            let p1 = pts[i + 1]
            let midX = (p0.x + p1.x) * 0.5
            curve.addCurve(to: p1, control1: CGPoint(x: midX, y: p0.y), control2: CGPoint(x: midX, y: p1.y))
        }

        let area = curve.mutableCopy()!
        area.addLine(to: CGPoint(x: pts.last!.x, y: bottom))
        area.addLine(to: CGPoint(x: pts.first!.x, y: bottom))
        area.closeSubpath()

        ctx.saveGState()
        ctx.addPath(area)
        ctx.clip()
        let gradColors = [
            CGColor(red: color.0, green: color.1, blue: color.2, alpha: fillAlphaTop),
            CGColor(red: color.0, green: color.1, blue: color.2, alpha: 0.04)
        ] as CFArray
        let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: gradColors, locations: [0.0, 1.0])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: bottom + height), end: CGPoint(x: 0, y: bottom), options: [])
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(curve)
        ctx.setStrokeColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: strokeAlpha))
        ctx.setLineWidth(max(1.5, s * 0.018))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Upload wave (light orange)
    drawWave(
        points: [(0.0, 0.05), (0.20, 0.07), (0.38, 0.36), (0.58, 0.42), (0.78, 0.38), (1.0, 0.40)],
        color: (1.0, 0.72, 0.36),
        fillAlphaTop: 0.40,
        strokeAlpha: 0.85
    )

    // Download wave (Apple green)
    drawWave(
        points: [(0.0, 0.04), (0.24, 0.06), (0.44, 0.72), (0.64, 0.82), (0.82, 0.76), (1.0, 0.80)],
        color: (0.19, 0.84, 0.36),
        fillAlphaTop: 0.50,
        strokeAlpha: 0.90
    )

    // Top-left indicator triangles (orange up, green down)
    let triSize = rect.width * 0.085
    let triX = rect.minX + rect.width * 0.14
    let triY1 = rect.maxY - rect.height * 0.18
    // Up triangle (orange)
    ctx.setFillColor(CGColor(red: 1.0, green: 0.72, blue: 0.36, alpha: 0.95))
    ctx.beginPath()
    ctx.move(to: CGPoint(x: triX + triSize * 0.5, y: triY1 + triSize * 0.85))
    ctx.addLine(to: CGPoint(x: triX, y: triY1))
    ctx.addLine(to: CGPoint(x: triX + triSize, y: triY1))
    ctx.closePath()
    ctx.fillPath()

    // Down triangle (green)
    let triX2 = triX + triSize * 1.45
    ctx.setFillColor(CGColor(red: 0.19, green: 0.84, blue: 0.36, alpha: 0.95))
    ctx.beginPath()
    ctx.move(to: CGPoint(x: triX2, y: triY1 + triSize * 0.85))
    ctx.addLine(to: CGPoint(x: triX2 + triSize, y: triY1 + triSize * 0.85))
    ctx.addLine(to: CGPoint(x: triX2 + triSize * 0.5, y: triY1))
    ctx.closePath()
    ctx.fillPath()

    ctx.restoreGState()

    // Subtle rim border
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    let data = renderIcon(pixelSize: px)
    try data.write(to: iconsetDir.appendingPathComponent(filename))
}
