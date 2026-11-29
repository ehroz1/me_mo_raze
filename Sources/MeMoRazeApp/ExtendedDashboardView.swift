#if os(macOS)
import AppKit
import MeMoRazeCore
import SwiftUI

@MainActor
public struct ExtendedDashboardView: View {
    @ObservedObject var viewModel: AppViewModel

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 14) {
                topActionHeader
                dashboardCardsSection
                filterAndSearchToolbar
                processTableSection
            }
            .padding(18)

            if !viewModel.selectedGroupIDs.isEmpty {
                batchFloatingBar
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(minWidth: 880, minHeight: 580)
        .sheet(isPresented: $viewModel.showSettingsSheet) {
            SettingsSheetView(viewModel: viewModel)
        }
        .alert(
            "Принудительно завершить дерево процессов?",
            isPresented: Binding(
                get: { viewModel.pendingForceKillGroup != nil },
                set: { if !$0 { viewModel.pendingForceKillGroup = nil } }
            )
        ) {
            Button("Отмена", role: .cancel) {
                viewModel.pendingForceKillGroup = nil
            }
            Button("Убить дерево (SIGKILL)", role: .destructive) {
                viewModel.confirmForceKillSingle()
            }
        } message: {
            if let grp = viewModel.pendingForceKillGroup {
                Text("Приложение «\(grp.displayName)» и все его дочерние процессы (\(grp.processCount) шт.) будут мгновенно уничтожены без сохранения открытых данных.\nОжидается освобождение ~\(ByteFormatter.format(grp.ramBytes)) RAM и ~\(ByteFormatter.format(grp.swapBytes)) Swap.")
            }
        }
        .alert(
            "Принудительно завершить выбранные приложения?",
            isPresented: $viewModel.confirmBatchForceKill
        ) {
            Button("Отмена", role: .cancel) {}
            Button("Убить выбранные (\(viewModel.selectedGroups.count))", role: .destructive) {
                viewModel.runBatch(.forceKillTree)
            }
        } message: {
            Text("Выбранные приложения и их дочерние процессы будут немедленно завершены без сохранения несохранённых файлов.\nОсвободится ~\(ByteFormatter.format(viewModel.selectedEstimatedRAMBytes)) RAM и ~\(ByteFormatter.format(viewModel.selectedEstimatedSwapBytes)) Swap.")
        }
    }

    // MARK: - Top Header

    private var topActionHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(viewModel.system.pressureLevel.swiftUIColor.opacity(0.16))
                        .frame(width: 32, height: 32)
                    Image(systemName: "memorychip.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(viewModel.system.pressureLevel.swiftUIColor)
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 7) {
                        Text("me_mo_raze")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        Text(viewModel.system.pressureLevel.titleRu)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(viewModel.system.pressureLevel.swiftUIColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(viewModel.system.pressureLevel.swiftUIColor.opacity(0.15))
                            .clipShape(Capsule())
                    }
                    Text(viewModel.system.pressureLevel.subtitleRu)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            if let banner = viewModel.activeBanner {
                HStack(spacing: 7) {
                    Image(systemName: banner.success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundColor(banner.success ? .green : .orange)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(banner.title)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(banner.details)
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background((banner.success ? Color.green : Color.orange).opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .frame(maxWidth: 340)
            }

            HStack(spacing: 8) {
                Button {
                    viewModel.smartQuickUnloadIdle()
                } label: {
                    Label("Разгрузить фоновые", systemImage: "leaf.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)

                Button {
                    viewModel.purgeSystemCache()
                } label: {
                    Label("Очистить кэш ОС", systemImage: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isBusySystemOp)

                Button {
                    viewModel.reclaimSwap()
                } label: {
                    Label("Разгрузить Swap", systemImage: "arrow.left.arrow.right.circle")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isBusySystemOp)

                Button {
                    viewModel.showSettingsSheet = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                .help("Настройки трея, уведомлений и белого списка")

                Button {
                    viewModel.onSwitchToMinimalistPopover?()
                } label: {
                    Label("Мини-режим", systemImage: "menubar.rectangle")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .help("Свернуть расширенное окно и открыть минималистичный вид в меню-баре")
            }
        }
    }

    // MARK: - 3 Dashboard Cards

    private var dashboardCardsSection: some View {
        HStack(spacing: 12) {
            ramCard
            swapCard
            historyCard
        }
        .frame(height: 138)
    }

    private var ramCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Оперативная память (RAM)", systemImage: "memorychip")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(String(format: "%.0f%%", viewModel.system.ramUsagePercent))
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundColor(viewModel.system.pressureLevel.swiftUIColor)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(ByteFormatter.format(viewModel.system.usedRAMBytes))
                    .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                Text("из \(ByteFormatter.format(viewModel.system.totalRAMBytes))")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundColor(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("Доступно")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Text(ByteFormatter.format(viewModel.system.availableRAMBytes))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundColor(.green)
                }
            }

            SegmentedRAMBar(snapshot: viewModel.system)
                .frame(height: 8)

            HStack(spacing: 10) {
                legendDot(color: .blue, label: "Прил.", value: ByteFormatter.format(viewModel.system.appRAMBytes))
                legendDot(color: .orange, label: "Wired", value: ByteFormatter.format(viewModel.system.wiredRAMBytes))
                legendDot(color: .teal, label: "Сжато", value: ByteFormatter.format(viewModel.system.compressedRAMBytes))
                legendDot(color: .secondary.opacity(0.45), label: "Кэш", value: ByteFormatter.format(viewModel.system.cachedFilesBytes))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var swapCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Диск подкачки (Swap)", systemImage: "internaldrive")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                if viewModel.system.swapEncrypted {
                    Text("Зашифрован")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(Capsule())
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(ByteFormatter.format(viewModel.system.swapUsedBytes))
                    .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundColor(viewModel.system.swapUsedBytes > 0 ? .purple : .primary)
                Text("из \(ByteFormatter.format(viewModel.system.swapTotalBytes))")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundColor(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("Свободно в Swap")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Text(ByteFormatter.format(viewModel.system.swapFreeBytes))
                        .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(viewModel.system.isSwapThrashing ? Color.red : Color.purple)
                        .frame(width: max(0, geo.size.width * CGFloat(viewModel.system.swapUsagePercent / 100.0)))
                }
            }
            .frame(height: 8)

            HStack {
                Text("Чтение: \(ByteFormatter.formatRate(viewModel.system.swapInBytesPerSec))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundColor(.secondary)
                Text("·")
                    .foregroundColor(.secondary)
                Text("Запись: \(ByteFormatter.formatRate(viewModel.system.swapOutBytesPerSec))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundColor(.secondary)
                Spacer()
                Text(viewModel.system.isSwapThrashing ? "Активный обмен!" : "Норма I/O")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(viewModel.system.isSwapThrashing ? .red : .secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Динамика RAM и Swap", systemImage: "waveform.path.ecg")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Circle().fill(viewModel.system.pressureLevel.swiftUIColor).frame(width: 6, height: 6)
                        Text("RAM %").font(.system(size: 10)).foregroundColor(.secondary)
                    }
                    HStack(spacing: 4) {
                        Circle().fill(Color.purple).frame(width: 6, height: 6)
                        Text("Swap").font(.system(size: 10)).foregroundColor(.secondary)
                    }
                }
            }

            LiveMemoryHistoryChart(
                points: viewModel.history,
                maxSwapBytes: max(viewModel.system.swapTotalBytes, 1024 * 1024 * 1024)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12)
        .frame(width: 265)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func legendDot(color: Color, label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(label): \(value)")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
    }

    // MARK: - Search & Filter Toolbar

    private var filterAndSearchToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .font(.system(size: 12))
                TextField("Поиск приложения, процесса или PID...", text: $viewModel.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !viewModel.searchQuery.isEmpty {
                    Button {
                        viewModel.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(width: 255)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(AppFilterScope.allCases, id: \.self) { scope in
                        let active = (viewModel.filterScope == scope)
                        Button {
                            viewModel.filterScope = scope
                        } label: {
                            Text(scope.titleRu)
                                .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.04))
                                .foregroundColor(active ? .accentColor : .primary)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer()

            Text("Найдено: \(viewModel.filteredGroups.count)")
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundColor(.secondary)
        }
    }

    // MARK: - Grouped Process Table

    private var processTableSection: some View {
        VStack(spacing: 0) {
            tableHeaderRow
            Divider()

            let groups = viewModel.filteredGroups
            if groups.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.system(size: 26))
                        .foregroundColor(.secondary)
                    Text("Нет процессов, подходящих под выбранный фильтр")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(groups) { group in
                            ExtendedAppGroupRow(group: group, viewModel: viewModel)
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.bottom, viewModel.selectedGroupIDs.isEmpty ? 4 : 64)
                }
            }
        }
        .background(Color.primary.opacity(0.025))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private var tableHeaderRow: some View {
        HStack(spacing: 8) {
            Button {
                if viewModel.selectedGroupIDs.isEmpty {
                    viewModel.selectAllVisibleActionable()
                } else {
                    viewModel.clearSelection()
                }
            } label: {
                Image(systemName: viewModel.selectedGroupIDs.isEmpty ? "square" : "checkmark.square.fill")
                    .foregroundColor(viewModel.selectedGroupIDs.isEmpty ? .secondary : .accentColor)
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .frame(width: 24)
            .help("Выбрать все доступные приложения в списке / сбросить выбор")

            sortableHeaderButton("Приложение / Процессы", field: .name, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            sortableHeaderButton("В RAM", field: .ram, alignment: .trailing)
                .frame(width: 96, alignment: .trailing)

            sortableHeaderButton("Swap / Сжато", field: .swap, alignment: .trailing)
                .frame(width: 112, alignment: .trailing)

            sortableHeaderButton("Всего (%)", field: .total, alignment: .trailing)
                .frame(width: 112, alignment: .trailing)

            sortableHeaderButton("CPU", field: .cpu, alignment: .trailing)
                .frame(width: 64, alignment: .trailing)

            Text("Управление")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
                .frame(width: 176, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
    }

    private func sortableHeaderButton(_ title: String, field: AppSortField, alignment: Alignment) -> some View {
        let isCurrent = (viewModel.sortField == field)
        return Button {
            viewModel.selectSort(field)
        } label: {
            HStack(spacing: 3) {
                if alignment == .trailing { Spacer(minLength: 0) }
                Text(title)
                    .font(.system(size: 11, weight: isCurrent ? .bold : .semibold))
                    .foregroundColor(isCurrent ? .primary : .secondary)
                if isCurrent {
                    Image(systemName: viewModel.sortDescending ? "chevron.down" : "chevron.up")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.accentColor)
                }
                if alignment == .leading { Spacer(minLength: 0) }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Floating Batch Action Bar

    private var batchFloatingBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Выбрано приложений: \(viewModel.selectedGroups.count)")
                    .font(.system(size: 12.5, weight: .bold))
                Text("Потенциал освобождения: ~\(ByteFormatter.format(viewModel.selectedEstimatedRAMBytes)) RAM и ~\(ByteFormatter.format(viewModel.selectedEstimatedSwapBytes)) Swap")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button {
                viewModel.runBatch(.unload)
            } label: {
                Label("Выгрузить", systemImage: "leaf.fill")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)

            Button {
                viewModel.runBatch(.freeze)
            } label: {
                Label("Заморозить", systemImage: "snowflake")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)

            Button {
                viewModel.runBatch(.gracefulQuit)
            } label: {
                Label("Завершить мягко", systemImage: "xmark.circle")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderedProminent)

            Button(role: .destructive) {
                viewModel.confirmBatchForceKill = true
            } label: {
                Label("Убить деревья", systemImage: "bolt.fill")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)

            Button {
                viewModel.clearSelection()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
            .help("Снять выделение")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: Color.black.opacity(0.18), radius: 12, y: 4)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }
}

// MARK: - Individual App Group Row + Expandable Child PIDs

@MainActor
private struct ExtendedAppGroupRow: View {
    let group: AppGroup
    @ObservedObject var viewModel: AppViewModel

    private var isExpanded: Bool {
        viewModel.expandedGroupIDs.contains(group.id)
    }

    private var isSelected: Bool {
        viewModel.selectedGroupIDs.contains(group.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                // Selection Checkbox
                Button {
                    viewModel.toggleSelection(group)
                } label: {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .foregroundColor(
                            !group.canModifySafety
                                ? Color.secondary.opacity(0.25)
                                : (isSelected ? Color.accentColor : Color.secondary)
                        )
                        .font(.system(size: 13))
                }
                .buttonStyle(.plain)
                .disabled(!group.canModifySafety)
                .frame(width: 24)

                // Expand Chevron + Icon + Name + Badges
                HStack(spacing: 7) {
                    Button {
                        viewModel.toggleExpanded(group.id)
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 14, height: 14)
                    }
                    .buttonStyle(.plain)

                    Image(nsImage: AppIconCache.shared.icon(for: group))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(group.displayName)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)

                            if group.processCount > 1 {
                                Text("\(group.processCount) проц.")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.06))
                                    .clipShape(Capsule())
                            }

                            if group.isSuspended {
                                statusBadge("Заморожен", color: .cyan)
                            } else if group.isPartiallySuspended {
                                statusBadge("Частично стоп", color: .cyan)
                            } else if group.isBackgroundThrottled {
                                statusBadge("Разгружен", color: .green)
                            }

                            if group.isSystemProtected {
                                statusBadge("Система", color: .secondary)
                            } else if group.isWhitelisted {
                                statusBadge("Не трогать", color: .blue)
                            }
                        }

                        Text(group.bundleIdentifier ?? "PID \(group.leaderPID) · \(group.category.titleRu)")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // RAM Column
                VStack(alignment: .trailing, spacing: 1) {
                    Text(ByteFormatter.format(group.ramBytes))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    Text("RSS \(ByteFormatter.format(group.residentBytes))")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundColor(.secondary)
                }
                .frame(width: 96, alignment: .trailing)

                // Swap / Compressed Column
                VStack(alignment: .trailing, spacing: 1) {
                    Text(ByteFormatter.format(group.swapBytes))
                        .font(.system(size: 12, weight: group.swapBytes > 0 ? .semibold : .regular).monospacedDigit())
                        .foregroundColor(group.swapBytes > 0 ? .purple : .secondary)
                    if group.compressedBytes > 0 {
                        Text("Сжато \(ByteFormatter.format(group.compressedBytes))")
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundColor(.teal)
                    }
                }
                .frame(width: 112, alignment: .trailing)

                // Total + Share % Column
                VStack(alignment: .trailing, spacing: 1) {
                    Text(ByteFormatter.format(group.totalMemoryBytes))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                    Text(String(format: "%.1f%% ОЗУ", group.sharePercent(of: viewModel.system.totalRAMBytes)))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundColor(.secondary)
                }
                .frame(width: 112, alignment: .trailing)

                // CPU Column
                Text(String(format: "%.1f%%", group.cpuPercent))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundColor(group.cpuPercent >= 25.0 ? .orange : .secondary)
                    .frame(width: 64, alignment: .trailing)

                // Action Buttons Column
                HStack(spacing: 4) {
                    // Whitelist Pin Button
                    Button {
                        viewModel.toggleWhitelist(for: group)
                    } label: {
                        Image(systemName: (group.isWhitelisted || group.isSystemProtected) ? "shield.fill" : "shield")
                            .foregroundColor(
                                group.isSystemProtected
                                    ? .secondary
                                    : (group.isWhitelisted ? .blue : .secondary)
                            )
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(group.isSystemProtected)
                    .help(group.isSystemProtected ? "Защищённый процесс macOS" : (group.isWhitelisted ? "Убрать из списка «Не трогать»" : "Добавить в белый список «Не трогать»"))

                    // Unload / Trim Button
                    Button {
                        viewModel.unloadOrRestore(group: group)
                    } label: {
                        Image(systemName: group.isBackgroundThrottled ? "bolt.fill" : "leaf")
                            .foregroundColor(group.isBackgroundThrottled ? .green : .primary)
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!group.canModifySafety)
                    .help(group.isBackgroundThrottled ? "Вернуть обычный приоритет памяти и CPU" : "Выгрузить неактивную память (Darwin Background QoS)")

                    // Freeze / Resume Button
                    Button {
                        viewModel.toggleSuspend(group: group)
                    } label: {
                        Image(systemName: group.isSuspended ? "play.fill" : "snowflake")
                            .foregroundColor(group.isSuspended ? .green : .cyan)
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(group.isSystemProtected || (group.isWhitelisted && !group.isSuspended))
                    .help(group.isSuspended ? "Разморозить приложение (SIGCONT)" : "Заморозить фоновое приложение (SIGSTOP)")

                    // Graceful Quit Button
                    Button {
                        viewModel.quitGracefully(group: group)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!group.canModifySafety)
                    .help("Мягко закрыть приложение (освободится ~\(ByteFormatter.format(group.ramBytes)) RAM и ~\(ByteFormatter.format(group.swapBytes)) Swap)")

                    // Force Kill Tree Button
                    Button {
                        viewModel.requestForceKill(group: group)
                    } label: {
                        Image(systemName: "bolt.slash.fill")
                            .foregroundColor(.red)
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!group.canModifySafety)
                    .help("Принудительно убить приложение и всё дерево дочерних процессов (SIGKILL)")
                }
                .frame(width: 176, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? Color.accentColor.opacity(0.08) : Color.clear)

            // Expanded Child Processes Tree
            if isExpanded {
                VStack(spacing: 2) {
                    ForEach(group.processes) { proc in
                        HStack(spacing: 8) {
                            Spacer().frame(width: 48)
                            Text("PID \(proc.pid)")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundColor(.secondary)
                                .frame(width: 66, alignment: .leading)

                            Text(proc.name)
                                .font(.system(size: 11))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if proc.isSuspended {
                                Text("СТОП")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.cyan)
                            }

                            Text(ByteFormatter.format(proc.ramBytes))
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundColor(.secondary)
                                .frame(width: 96, alignment: .trailing)

                            Text(proc.swapBytes > 0 ? ByteFormatter.format(proc.swapBytes) : (proc.compressedBytes > 0 ? "сж. \(ByteFormatter.format(proc.compressedBytes))" : "0 МБ"))
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundColor(proc.swapBytes > 0 ? .purple : .secondary)
                                .frame(width: 112, alignment: .trailing)

                            Text(ByteFormatter.format(proc.footprintBytes))
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundColor(.secondary)
                                .frame(width: 112, alignment: .trailing)

                            Text(String(format: "%.1f%%", proc.cpuPercent))
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundColor(.secondary)
                                .frame(width: 64, alignment: .trailing)

                            Spacer().frame(width: 176)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.025))
                    }
                }
            }

            Divider().opacity(0.35)
        }
    }

    private func statusBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.14))
            .clipShape(Capsule())
    }
}

// MARK: - Settings Sheet

@MainActor
public struct SettingsSheetView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Настройки me_mo_raze")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Button("Готово") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                Text("Отображение в меню-баре (трее)")
                    .font(.system(size: 12.5, weight: .semibold))

                Picker("Формат индикатора:", selection: $viewModel.menuBarStyle) {
                    ForEach(MenuBarDisplayStyle.allCases, id: \.self) { style in
                        Text(style.titleRu).tag(style)
                    }
                }
                .pickerStyle(.radioGroup)

                HStack {
                    Text("Частота обновления:")
                        .font(.system(size: 12.5))
                    Picker("", selection: $viewModel.refreshIntervalSeconds) {
                        Text("1 сек").tag(1.0)
                        Text("2 сек (рекомендуется)").tag(2.0)
                        Text("5 сек (макс. экономия)").tag(5.0)
                    }
                    .frame(width: 220)
                }

                Toggle(
                    "Запускать автоматически при входе в macOS",
                    isOn: Binding(
                        get: { viewModel.launchAtLoginEnabled },
                        set: { _ in viewModel.toggleLaunchAtLogin() }
                    )
                )
                .font(.system(size: 12.5))
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Toggle("Уведомлять при критической нехватке памяти", isOn: $viewModel.notificationsEnabled)
                    .font(.system(size: 12.5, weight: .semibold))

                if viewModel.notificationsEnabled {
                    HStack {
                        Text("Порог загрузки RAM: \(Int(viewModel.ramAlertPercent))%")
                            .font(.system(size: 12).monospacedDigit())
                            .frame(width: 190, alignment: .leading)
                        Slider(value: $viewModel.ramAlertPercent, in: 65...95, step: 5)
                    }

                    HStack {
                        Text("Порог Swap:")
                            .font(.system(size: 12))
                        Picker("", selection: $viewModel.swapAlertMB) {
                            Text("1 ГБ").tag(1024)
                            Text("2 ГБ").tag(2048)
                            Text("4 ГБ").tag(4096)
                            Text("8 ГБ").tag(8192)
                        }
                        .frame(width: 140)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Белый список «Не трогать» (\(viewModel.whitelistedIDs.count))")
                    .font(.system(size: 12.5, weight: .semibold))

                let whitelistedGroups = viewModel.allGroups.filter(\.isWhitelisted)
                if whitelistedGroups.isEmpty {
                    Text("Нажмите на значок щита в списке приложений, чтобы защитить важные программы от закрытия и выгрузки.")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                } else {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(whitelistedGroups) { grp in
                                HStack {
                                    Text(grp.displayName)
                                        .font(.system(size: 12, weight: .medium))
                                    Spacer()
                                    Button("Убрать защиту") {
                                        viewModel.toggleWhitelist(for: grp)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .frame(maxHeight: 110)
                }
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
#endif
