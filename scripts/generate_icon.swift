#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_png_path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size = 1024

guard let bitmap = NSBitmapImageRep(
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
) else {
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

let fullRect = NSRect(x: 0, y: 0, width: size, height: size)
NSColor.clear.setFill()
fullRect.fill()

// macOS squircle background
let insetRect = fullRect.insetBy(dx: 80, dy: 80)
let bgPath = NSBezierPath(roundedRect: insetRect, xRadius: 196, yRadius: 196)
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.18, alpha: 1.0),
    NSColor(calibratedRed: 0.11, green: 0.19, blue: 0.28, alpha: 1.0)
])
gradient?.draw(in: bgPath, angle: -55)

// Subtle border
NSColor(calibratedWhite: 1.0, alpha: 0.14).setStroke()
bgPath.lineWidth = 8
bgPath.stroke()

// Memory chip frame
let chipRect = NSRect(x: 292, y: 292, width: 440, height: 440)
let chipPath = NSBezierPath(roundedRect: chipRect, xRadius: 72, yRadius: 72)
NSColor(calibratedRed: 0.16, green: 0.82, blue: 0.54, alpha: 0.18).setFill()
chipPath.fill()
NSColor(calibratedRed: 0.22, green: 0.88, blue: 0.58, alpha: 0.95).setStroke()
chipPath.lineWidth = 22
chipPath.stroke()

// Chip pins (top, bottom, left, right)
let pinOffsets: [CGFloat] = [370, 482, 594]
NSColor(calibratedRed: 0.22, green: 0.88, blue: 0.58, alpha: 0.9).setFill()
for offset in pinOffsets {
    NSBezierPath(roundedRect: NSRect(x: offset, y: 748, width: 38, height: 58), xRadius: 12, yRadius: 12).fill()
    NSBezierPath(roundedRect: NSRect(x: offset, y: 218, width: 38, height: 58), xRadius: 12, yRadius: 12).fill()
    NSBezierPath(roundedRect: NSRect(x: 218, y: offset, width: 58, height: 38), xRadius: 12, yRadius: 12).fill()
    NSBezierPath(roundedRect: NSRect(x: 748, y: offset, width: 58, height: 38), xRadius: 12, yRadius: 12).fill()
}

// Inner RAM + Swap bars
let bar1 = NSBezierPath(roundedRect: NSRect(x: 360, y: 540, width: 304, height: 52), xRadius: 26, yRadius: 26)
NSColor(calibratedRed: 0.24, green: 0.89, blue: 0.60, alpha: 1.0).setFill()
bar1.fill()

let bar2 = NSBezierPath(roundedRect: NSRect(x: 360, y: 432, width: 210, height: 52), xRadius: 26, yRadius: 26)
NSColor(calibratedRed: 0.65, green: 0.44, blue: 0.98, alpha: 1.0).setFill()
bar2.fill()

NSGraphicsContext.restoreGraphicsState()

guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outputPath))
