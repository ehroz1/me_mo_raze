#if os(macOS)
import AppKit
import MeMoRazeCore
import SwiftUI

public extension MemoryPressureLevel {
    var swiftUIColor: Color {
        switch self {
        case .normal:
            return Color(red: 0.18, green: 0.80, blue: 0.44)
        case .warning:
            return Color(red: 0.96, green: 0.65, blue: 0.14)
        case .critical:
            return Color(red: 0.94, green: 0.28, blue: 0.28)
        }
    }

    var nsColor: NSColor {
        switch self {
        case .normal:
            return NSColor.systemGreen
        case .warning:
            return NSColor.systemOrange
        case .critical:
            return NSColor.systemRed
        }
    }
}

@MainActor
public final class AppIconCache {
    public static let shared = AppIconCache()
    private var cache: [String: NSImage] = [:]

    private init() {}

    public func icon(for group: AppGroup) -> NSImage {
        let key = group.bundlePath ?? group.processes.first?.execPath ?? group.id
        if let cached = cache[key] {
            return cached
        }

        let img: NSImage
        if let bundlePath = group.bundlePath, FileManager.default.fileExists(atPath: bundlePath) {
            img = NSWorkspace.shared.icon(forFile: bundlePath)
        } else if let execPath = group.processes.first?.execPath,
                  !execPath.isEmpty,
                  FileManager.default.fileExists(atPath: execPath) {
            img = NSWorkspace.shared.icon(forFile: execPath)
        } else {
            img = NSImage(systemSymbolName: "gearshape.2.fill", accessibilityDescription: group.displayName)
                ?? NSWorkspace.shared.icon(forFile: "/bin/sh")
        }

        img.size = NSSize(width: 28, height: 28)
        if cache.count > 400 {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = img
        return img
    }
}

public struct VisualEffectBackground: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode

    public init(
        material: NSVisualEffectView.Material = .popover,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

public struct LiveMemoryHistoryChart: View {
    public let points: [MemoryHistoryPoint]
    public let maxSwapBytes: UInt64

    public init(points: [MemoryHistoryPoint], maxSwapBytes: UInt64) {
        self.points = points
        self.maxSwapBytes = maxSwapBytes
    }

    public var body: some View {
        GeometryReader { geo in
            let w = max(1.0, geo.size.width)
            let h = max(1.0, geo.size.height)

            ZStack {
                // Subtle horizontal grid lines (25%, 50%, 75%)
                Path { path in
                    for frac in [0.25, 0.5, 0.75] {
                        let y = h * frac
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: w, y: y))
                    }
                }
                .stroke(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                if points.count >= 2 {
                    // RAM Usage Area
                    Path { path in
                        let stepX = w / CGFloat(max(1, points.count - 1))
                        path.move(to: CGPoint(x: 0, y: h))
                        for (idx, pt) in points.enumerated() {
                            let x = CGFloat(idx) * stepX
                            let normalized = min(1.0, max(0.0, pt.ramPercent / 100.0))
                            let y = h - CGFloat(normalized) * (h - 4.0) - 2.0
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                        path.addLine(to: CGPoint(x: w, y: h))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [
                                (points.last?.pressure.swiftUIColor ?? .blue).opacity(0.32),
                                (points.last?.pressure.swiftUIColor ?? .blue).opacity(0.03)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    // RAM Usage Stroke
                    Path { path in
                        let stepX = w / CGFloat(max(1, points.count - 1))
                        for (idx, pt) in points.enumerated() {
                            let x = CGFloat(idx) * stepX
                            let normalized = min(1.0, max(0.0, pt.ramPercent / 100.0))
                            let y = h - CGFloat(normalized) * (h - 4.0) - 2.0
                            if idx == 0 {
                                path.move(to: CGPoint(x: x, y: y))
                            } else {
                                path.addLine(to: CGPoint(x: x, y: y))
                            }
                        }
                    }
                    .stroke(
                        points.last?.pressure.swiftUIColor ?? .blue,
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                    )

                    // Swap Usage Overlay Line (purple/indigo)
                    let swapScale = Double(max(maxSwapBytes, 1024 * 1024 * 1024))
                    Path { path in
                        let stepX = w / CGFloat(max(1, points.count - 1))
                        for (idx, pt) in points.enumerated() {
                            let x = CGFloat(idx) * stepX
                            let normalized = min(1.0, max(0.0, Double(pt.swapUsedBytes) / swapScale))
                            let y = h - CGFloat(normalized) * (h - 6.0) - 2.0
                            if idx == 0 {
                                path.move(to: CGPoint(x: x, y: y))
                            } else {
                                path.addLine(to: CGPoint(x: x, y: y))
                            }
                        }
                    }
                    .stroke(
                        Color.purple.opacity(0.85),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 2])
                    )
                } else {
                    Text("Сбор динамики памяти...")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
    }
}
#endif
