#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: generate_icon.swift <output_icns_path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]

let specs: [(typeCode: String, pixels: Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("icp6", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )
    guard let rep else { return nil }
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let bounds = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = s * 0.08
    let cardRect = bounds.insetBy(dx: inset, dy: inset)
    let cornerRadius = s * 0.21

    // 深灰黑克制底色 + 微弱顶底明度过渡
    let outerPath = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)
    let bgGradient = NSGradient(
        starting: NSColor(calibratedWhite: 0.16, alpha: 1.0),
        ending: NSColor(calibratedWhite: 0.09, alpha: 1.0)
    )
    bgGradient?.draw(in: outerPath, angle: -90)

    // 细内边框
    NSColor(calibratedWhite: 1.0, alpha: 0.12).setStroke()
    outerPath.lineWidth = max(1.0, s * 0.015)
    outerPath.stroke()

    // 极简三格工作区几何符号
    let inner = cardRect.insetBy(dx: cardRect.width * 0.20, dy: cardRect.height * 0.22)
    let gap = inner.width * 0.10
    let leftW = inner.width * 0.34
    let rightW = inner.width - leftW - gap
    let topH = inner.height * 0.48
    let bottomH = inner.height - topH - gap

    let leftRect = NSRect(x: inner.minX, y: inner.minY, width: leftW, height: inner.height)
    let topRightRect = NSRect(x: inner.minX + leftW + gap, y: inner.minY + bottomH + gap, width: rightW, height: topH)
    let bottomRightRect = NSRect(x: inner.minX + leftW + gap, y: inner.minY, width: rightW, height: bottomH)

    let r = max(2.0, s * 0.045)
    NSColor(calibratedWhite: 0.88, alpha: 0.92).setFill()
    NSBezierPath(roundedRect: leftRect, xRadius: r, yRadius: r).fill()

    NSColor(calibratedRed: 0.34, green: 0.62, blue: 0.98, alpha: 0.95).setFill()
    NSBezierPath(roundedRect: topRightRect, xRadius: r, yRadius: r).fill()

    NSColor(calibratedWhite: 0.56, alpha: 0.90).setFill()
    NSBezierPath(roundedRect: bottomRightRect, xRadius: r, yRadius: r).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func appendUInt32BigEndian(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

var bodyData = Data()
for spec in specs {
    guard let png = renderIcon(size: spec.pixels) else {
        fputs("Failed to render \(spec.typeCode)\n", stderr)
        exit(1)
    }
    let chunkSize = UInt32(8 + png.count)
    bodyData.append(contentsOf: spec.typeCode.utf8.prefix(4))
    appendUInt32BigEndian(&bodyData, chunkSize)
    bodyData.append(png)
}

var icnsData = Data()
icnsData.append(contentsOf: "icns".utf8)
appendUInt32BigEndian(&icnsData, UInt32(8 + bodyData.count))
icnsData.append(bodyData)

try icnsData.write(to: URL(fileURLWithPath: outputPath))
