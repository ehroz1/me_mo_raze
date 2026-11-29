#if os(macOS)
import AppKit
import MeMoRazeCore
import SwiftUI

@MainActor
public struct MinimalistPopoverView: View {
    @ObservedObject var viewModel: AppViewModel

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 12) {
            headerSection
            gaugesSection
            quickActionsRow

            Divider().opacity(0.45)

            topConsumersSection

            if let banner = viewModel.activeBanner {
                compactBannerView(banner)
            }

            Divider().opacity(0.45)
            footerSection
        }
        .padding(14)
        .frame(width: 372)
        .background(VisualEffectBackground(material: .popover, blendingMode: .behindWindow))
    }

    private var headerSection: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(viewModel.system.pressureLevel.swiftUIColor)
                .frame(width: 9, height: 9)
                .shadow(color: viewModel.system.pressureLevel.swiftUIColor.opacity(0.6), radius: 4)

            Text("me_mo_raze")
                .font(.system(size: 14, weight: .semibold, design: .rounded))

            Text(viewModel.system.pressureLevel.titleRu)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(viewModel.system.pressureLevel.swiftUIColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(viewModel.system.pressureLevel.swiftUIColor.opacity(0.14))
                .clipShape(Capsule())

            Spacer()

            Button {
                viewModel.onOpenExtendedDashboard?()
            } label: {
                HStack(spacing: 4) {
                    Text("Расширенный")
                    Image(systemName: "arrow.up.right.square")
                }
                .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Открыть расширенное окно управления памятью и процессами")
        }
    }

    private var gaugesSection: some View {
        VStack(spacing: 10) {
            // RAM Gauge
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text("RAM")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    Text(ByteFormatter.format(viewModel.system.usedRAMBytes))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    Text("из \(ByteFormatter.format(viewModel.system.totalRAMBytes))")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("Доступно \(ByteFormatter.format(viewModel.system.availableRAMBytes))")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundColor(.secondary)
                }

                SegmentedRAMBar(snapshot: viewModel.system)
                    .frame(height: 7)
            }

            // Swap Gauge
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text("SWAP")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    Text(ByteFormatter.format(viewModel.system.swapUsedBytes))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    if viewModel.system.swapTotalBytes > 0 {
                        Text("из \(ByteFormatter.format(viewModel.system.swapTotalBytes))")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if viewModel.system.isSwapThrashing {
                        Label(ByteFormatter.formatRate(viewModel.system.totalSwapThroughputPerSec), systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(.red)
                    } else {
                        Text(viewModel.system.swapUsedBytes > 0 ? "Спящий обмен" : "Чисто")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(viewModel.system.isSwapThrashing ? Color.red : Color.purple.opacity(0.85))
                            .frame(width: max(0, geo.size.width * CGFloat(viewModel.system.swapUsagePercent / 100.0)))
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var quickActionsRow: some View {
        HStack(spacing: 8) {
            Button {
                viewModel.smartQuickUnloadIdle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "leaf.fill")
                        .foregroundColor(.green)
                    Text("Разгрузить фоновые")
                        .lineLimit(1)
                }
                .font(.system(size: 11.5, weight: .medium))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .help("Перевести неактивные тяжёлые приложения в фоновый режим экономии RAM")

            Button {
                viewModel.purgeSystemCache()
            } label: {
                HStack(spacing: 5) {
                    if viewModel.isBusySystemOp {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "sparkles")
                            .foregroundColor(.blue)
                    }
                    Text("Очистить кэш")
                        .lineLimit(1)
                }
                .font(.system(size: 11.5, weight: .medium))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(viewModel.isBusySystemOp)
            .help("Сбросить неактивный файловый кэш macOS (/usr/sbin/purge)")
        }
    }

    private var topConsumersSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Топ по памяти")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text("RAM · Подкачка")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            let items = viewModel.topMinimalistGroups
            if items.isEmpty {
                Text("Загрузка списка приложений...")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
            } else {
                ForEach(items) { group in
                    MinimalistAppRow(group: group, viewModel: viewModel)
                }
            }
        }
    }

    private func compactBannerView(_ banner: ActionReport) -> some View {
        HStack(spacing: 7) {
            Image(systemName: banner.success ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundColor(banner.success ? .green : .orange)
                .font(.system(size: 12))
            Text(banner.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background((banner.success ? Color.green : Color.orange).opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var footerSection: some View {
        HStack {
            Button {
                viewModel.onOpenExtendedDashboard?()
            } label: {
                Text("Все приложения (\(viewModel.allGroups.count))")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundColor(.accentColor)

            Spacer()

            Button {
                viewModel.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
            .help("Обновить данные сейчас")

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Text("Выход")
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
            .padding(.leading, 8)
        }
    }
}

@MainActor
private struct MinimalistAppRow: View {
    let group: AppGroup
    @ObservedObject var viewModel: AppViewModel
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: AppIconCache.shared.icon(for: group))
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(group.displayName)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    if group.processCount > 1 {
                        Text("×\(group.processCount)")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    if group.isSuspended {
                        Image(systemName: "snowflake")
                            .font(.system(size: 9.5))
                            .foregroundColor(.cyan)
                    } else if group.isBackgroundThrottled {
                        Image(systemName: "leaf.fill")
                            .font(.system(size: 9.5))
                            .foregroundColor(.green)
                    }
                    if group.isWhitelisted || group.isSystemProtected {
                        Image(systemName: "shield.fill")
                            .font(.system(size: 9.5))
                            .foregroundColor(.blue)
                    }
                }
            }

            Spacer(minLength: 4)

            if isHovered && group.canModifySafety {
                HStack(spacing: 4) {
                    Button {
                        viewModel.unloadOrRestore(group: group)
                    } label: {
                        Image(systemName: group.isBackgroundThrottled ? "bolt.fill" : "leaf")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(group.isBackgroundThrottled ? "Вернуть обычный приоритет" : "Выгрузить неактивную память")

                    Button {
                        viewModel.toggleSuspend(group: group)
                    } label: {
                        Image(systemName: group.isSuspended ? "play.fill" : "pause.fill")
                            .font(.system(size: 10.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(group.isSuspended ? "Разморозить приложение" : "Заморозить фоновое приложение")

                    Button {
                        viewModel.quitGracefully(group: group)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.red)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Мягко завершить (~ \(ByteFormatter.format(group.footprintBytes)))")
                }
            } else {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(ByteFormatter.format(group.ramBytes))
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    if group.swapBytes > 0 {
                        Text("Swap \(ByteFormatter.format(group.swapBytes))")
                            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                            .foregroundColor(.purple)
                    } else if group.compressedBytes >= 16 * 1024 * 1024 {
                        Text("Сжато \(ByteFormatter.format(group.compressedBytes))")
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(isHovered ? Color.primary.opacity(0.06) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

public struct SegmentedRAMBar: View {
    public let snapshot: SystemMemorySnapshot

    public init(snapshot: SystemMemorySnapshot) {
        self.snapshot = snapshot
    }

    public var body: some View {
        GeometryReader { geo in
            let total = Double(max(1, snapshot.totalRAMBytes))
            let w = geo.size.width
            let appW = w * CGFloat(min(1.0, Double(snapshot.appRAMBytes) / total))
            let wiredW = w * CGFloat(min(1.0, Double(snapshot.wiredRAMBytes) / total))
            let cmprsW = w * CGFloat(min(1.0, Double(snapshot.compressedRAMBytes) / total))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))

                HStack(spacing: 1) {
                    Rectangle()
                        .fill(Color.blue)
                        .frame(width: max(0, appW))
                    Rectangle()
                        .fill(Color.orange)
                        .frame(width: max(0, wiredW))
                    Rectangle()
                        .fill(Color.teal)
                        .frame(width: max(0, cmprsW))
                }
                .clipShape(Capsule())
            }
        }
    }
}
#endif
