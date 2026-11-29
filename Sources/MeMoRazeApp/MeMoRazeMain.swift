import Foundation
import MeMoRazeCore

#if os(macOS)
import AppKit
import SwiftUI

@MainActor
final class StatusBarAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var extendedWindow: NSWindow?
    private var viewModel: AppViewModel!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupStandardKeyboardShortcutsMenu()

        viewModel = AppViewModel()
        viewModel.onSystemSnapshotUpdated = { [weak self] snapshot in
            self?.updateStatusItemAppearance(with: snapshot)
        }
        viewModel.onOpenExtendedDashboard = { [weak self] in
            self?.openExtendedWindow(showSettings: false)
        }
        viewModel.onSwitchToMinimalistPopover = { [weak self] in
            self?.extendedWindow?.orderOut(nil)
            self?.showPopover()
        }

        setupPopover()
        setupStatusItem()
        updateStatusItemAppearance(with: viewModel.system)

        if CommandLine.arguments.contains("--extended") {
            openExtendedWindow(showSettings: false)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func setupPopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: 372, height: 440)
        popover.contentViewController = NSHostingController(
            rootView: MinimalistPopoverView(viewModel: viewModel)
        )
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(handleStatusBarButton(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func updateStatusItemAppearance(with snapshot: SystemMemorySnapshot) {
        guard let button = statusItem?.button else { return }

        let dotImage = makeStatusDotImage(color: snapshot.pressureLevel.nsColor)
        button.image = dotImage

        let text = viewModel.formatMenuBarTitle(for: snapshot)
        if text.isEmpty {
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
        } else {
            button.imagePosition = .imageLeading
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .baselineOffset: -0.5
            ]
            button.attributedTitle = NSAttributedString(string: " \(text)", attributes: attrs)
        }
        button.toolTip = "me_mo_raze — RAM: \(ByteFormatter.format(snapshot.usedRAMBytes)) / \(ByteFormatter.format(snapshot.totalRAMBytes)) · Swap: \(ByteFormatter.format(snapshot.swapUsedBytes))"
    }

    private func makeStatusDotImage(color: NSColor) -> NSImage {
        let size = NSSize(width: 12, height: 12)
        let image = NSImage(size: size, flipped: false) { rect in
            color.withAlphaComponent(0.24).setFill()
            let outer = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            outer.fill()

            color.setFill()
            let inner = NSBezierPath(ovalIn: rect.insetBy(dx: 2.5, dy: 2.5))
            inner.fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    @objc private func handleStatusBarButton(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        let isRightClick = (event.type == .rightMouseUp) || event.modifierFlags.contains(.control)
        if isRightClick {
            presentContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        viewModel.refreshNow()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func presentContextMenu() {
        let menu = NSMenu()

        let miniItem = NSMenuItem(
            title: "Минималистичный вид",
            action: #selector(menuOpenMinimalist),
            keyEquivalent: ""
        )
        miniItem.target = self
        menu.addItem(miniItem)

        let extItem = NSMenuItem(
            title: "Расширенный дашборд...",
            action: #selector(menuOpenExtended),
            keyEquivalent: "e"
        )
        extItem.target = self
        menu.addItem(extItem)

        menu.addItem(.separator())

        let trimItem = NSMenuItem(
            title: "Разгрузить фоновые приложения",
            action: #selector(menuQuickUnload),
            keyEquivalent: ""
        )
        trimItem.target = self
        menu.addItem(trimItem)

        let purgeItem = NSMenuItem(
            title: "Очистить кэш ОС (purge)...",
            action: #selector(menuPurgeCache),
            keyEquivalent: ""
        )
        purgeItem.target = self
        menu.addItem(purgeItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "Настройки...",
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Выход из me_mo_raze",
            action: #selector(menuQuitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuOpenMinimalist() {
        showPopover()
    }

    @objc private func menuOpenExtended() {
        openExtendedWindow(showSettings: false)
    }

    @objc private func menuQuickUnload() {
        viewModel.smartQuickUnloadIdle()
    }

    @objc private func menuPurgeCache() {
        viewModel.purgeSystemCache()
    }

    @objc private func menuOpenSettings() {
        openExtendedWindow(showSettings: true)
    }

    @objc private func menuQuitApp() {
        NSApplication.shared.terminate(nil)
    }

    func openExtendedWindow(showSettings: Bool) {
        if popover.isShown {
            popover.performClose(nil)
        }

        if extendedWindow == nil {
            let hosting = NSHostingController(rootView: ExtendedDashboardView(viewModel: viewModel))
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "me_mo_raze — Контроль памяти и подкачки"
            win.contentViewController = hosting
            win.minSize = NSSize(width: 880, height: 580)
            win.isReleasedWhenClosed = false
            win.titlebarAppearsTransparent = false
            win.toolbarStyle = .unified
            win.center()
            extendedWindow = win
        }

        if showSettings {
            viewModel.showSettingsSheet = true
        }

        NSApp.activate(ignoringOtherApps: true)
        extendedWindow?.makeKeyAndOrderFront(nil)
    }

    private func setupStandardKeyboardShortcutsMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Расширенный дашборд", action: #selector(menuOpenExtended), keyEquivalent: "e")
        appMenu.addItem(withTitle: "Настройки...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Скрыть окно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Выход из me_mo_raze", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu so Cmd+A / Cmd+C / Cmd+V / Cmd+X work inside search TextField
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Правка")
        editMenu.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
#endif

@main
struct MeMoRazeMain {
    #if os(macOS)
    @MainActor
    private static var retainedDelegate: StatusBarAppDelegate?
    #endif

    static func main() {
        if CommandLine.arguments.contains("--dump-json") {
            runDiagnosticDump()
            return
        }

        #if os(macOS)
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = StatusBarAppDelegate()
            retainedDelegate = delegate
            app.delegate = delegate
            app.run()
        }
        #else
        print("me_mo_raze — это нативное приложение для меню-бара macOS. Запустите сборку на Mac (./scripts/build_app.sh).")
        #endif
    }

    private static func runDiagnosticDump() {
        let collector = MemoryCollector()
        let snap = collector.collectSnapshot(whitelistedIDs: [], throttledGroupIDs: [])
        let topApps = snap.groups.prefix(8).map { grp -> [String: Any] in
            [
                "name": grp.displayName,
                "processes": grp.processCount,
                "ram": ByteFormatter.format(grp.ramBytes),
                "swap": ByteFormatter.format(grp.swapBytes),
                "compressed": ByteFormatter.format(grp.compressedBytes),
                "footprint_bytes": grp.footprintBytes
            ]
        }
        let payload: [String: Any] = [
            "app": "me_mo_raze",
            "ram_total": ByteFormatter.format(snap.system.totalRAMBytes),
            "ram_used": ByteFormatter.format(snap.system.usedRAMBytes),
            "ram_available": ByteFormatter.format(snap.system.availableRAMBytes),
            "swap_used": ByteFormatter.format(snap.system.swapUsedBytes),
            "swap_total": ByteFormatter.format(snap.system.swapTotalBytes),
            "pressure": snap.system.pressureLevel.titleRu,
            "groups_count": snap.groups.count,
            "top_groups": topApps
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    }
}
