import Foundation
import MeMoRazeCore
import XCTest

final class MeMoRazeCoreTests: XCTestCase {
    func testByteFormatterAndTopParser() {
        XCTAssertEqual(ByteFormatter.format(0), "0 МБ")
        XCTAssertEqual(ByteFormatter.format(512 * 1024), "512 КБ")
        XCTAssertEqual(ByteFormatter.format(250 * 1024 * 1024), "250 МБ")
        XCTAssertEqual(ByteFormatter.format(2 * 1024 * 1024 * 1024), "2.00 ГБ")

        XCTAssertEqual(ByteFormatter.parseTopMemoryToken("0B"), 0)
        XCTAssertEqual(ByteFormatter.parseTopMemoryToken("512K+"), 512 * 1024)
        XCTAssertEqual(ByteFormatter.parseTopMemoryToken("140M-"), 140 * 1024 * 1024)
        XCTAssertEqual(ByteFormatter.parseTopMemoryToken("2G"), 2 * 1024 * 1024 * 1024)
    }

    func testOutermostAppBundleExtraction() {
        let chromeHelper = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/131.0/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        XCTAssertEqual(
            ProcessGrouper.extractOutermostAppBundle(from: chromeHelper),
            "/Applications/Google Chrome.app"
        )
        XCTAssertEqual(
            ProcessGrouper.appDisplayName(fromBundlePath: "/Applications/Google Chrome.app"),
            "Google Chrome"
        )
        XCTAssertNil(ProcessGrouper.extractOutermostAppBundle(from: "/usr/local/bin/node"))
    }

    func testProcessGroupingAndTerminalShellBoundary() {
        let chromeMain = ProcessItem(
            pid: 500, ppid: 1, uid: 501,
            name: "Google Chrome",
            execPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            appBundlePath: "/Applications/Google Chrome.app",
            ramBytes: 400 * 1024 * 1024,
            residentBytes: 450 * 1024 * 1024,
            compressedBytes: 100 * 1024 * 1024,
            swapBytes: 50 * 1024 * 1024,
            footprintBytes: 450 * 1024 * 1024,
            cpuPercent: 4.5,
            isSuspended: false,
            isBackgroundThrottled: false
        )
        let chromeRenderer = ProcessItem(
            pid: 501, ppid: 500, uid: 501,
            name: "Google Chrome Helper",
            execPath: "/Applications/Google Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper",
            appBundlePath: "/Applications/Google Chrome.app",
            ramBytes: 600 * 1024 * 1024,
            residentBytes: 620 * 1024 * 1024,
            compressedBytes: 200 * 1024 * 1024,
            swapBytes: 150 * 1024 * 1024,
            footprintBytes: 750 * 1024 * 1024,
            cpuPercent: 12.0,
            isSuspended: false,
            isBackgroundThrottled: false
        )
        let terminalApp = ProcessItem(
            pid: 700, ppid: 1, uid: 501,
            name: "Terminal",
            execPath: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
            appBundlePath: "/System/Applications/Utilities/Terminal.app",
            ramBytes: 80 * 1024 * 1024,
            residentBytes: 90 * 1024 * 1024,
            compressedBytes: 0,
            swapBytes: 0,
            footprintBytes: 80 * 1024 * 1024,
            cpuPercent: 0.5,
            isSuspended: false,
            isBackgroundThrottled: false
        )
        let zshShell = ProcessItem(
            pid: 701, ppid: 700, uid: 501,
            name: "zsh",
            execPath: "/bin/zsh",
            appBundlePath: nil,
            ramBytes: 8 * 1024 * 1024,
            residentBytes: 8 * 1024 * 1024,
            compressedBytes: 0,
            swapBytes: 0,
            footprintBytes: 8 * 1024 * 1024,
            cpuPercent: 0.0,
            isSuspended: false,
            isBackgroundThrottled: false
        )
        let nodeDev = ProcessItem(
            pid: 702, ppid: 701, uid: 501,
            name: "node",
            execPath: "/opt/homebrew/bin/node",
            appBundlePath: nil,
            ramBytes: 900 * 1024 * 1024,
            residentBytes: 900 * 1024 * 1024,
            compressedBytes: 0,
            swapBytes: 0,
            footprintBytes: 900 * 1024 * 1024,
            cpuPercent: 25.0,
            isSuspended: false,
            isBackgroundThrottled: false
        )
        let windowServer = ProcessItem(
            pid: 120, ppid: 1, uid: 88,
            name: "WindowServer",
            execPath: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer",
            appBundlePath: nil,
            ramBytes: 500 * 1024 * 1024,
            residentBytes: 500 * 1024 * 1024,
            compressedBytes: 0,
            swapBytes: 0,
            footprintBytes: 500 * 1024 * 1024,
            cpuPercent: 8.0,
            isSuspended: false,
            isBackgroundThrottled: false
        )

        let groups = ProcessGrouper.groupProcesses(
            [chromeMain, chromeRenderer, terminalApp, zshShell, nodeDev, windowServer],
            currentUID: 501,
            currentPID: 99999,
            whitelistedIDs: ["bundle:/System/Applications/Utilities/Terminal.app"],
            throttledGroupIDs: []
        )

        let chromeGroup = groups.first { $0.displayName == "Google Chrome" }
        XCTAssertNotNil(chromeGroup)
        XCTAssertEqual(chromeGroup?.processCount, 2)
        XCTAssertEqual(chromeGroup?.ramBytes, 1000 * 1024 * 1024)
        XCTAssertEqual(chromeGroup?.swapBytes, 200 * 1024 * 1024)
        XCTAssertEqual(chromeGroup?.canModifySafety, true)

        // Ensure node inside zsh is NOT merged into Terminal.app
        let nodeGroup = groups.first { $0.displayName == "node" }
        XCTAssertNotNil(nodeGroup)
        XCTAssertEqual(nodeGroup?.ramBytes, 900 * 1024 * 1024)

        // Ensure Terminal is whitelisted
        let termGroup = groups.first { $0.displayName == "Terminal" }
        XCTAssertEqual(termGroup?.isWhitelisted, true)
        XCTAssertEqual(termGroup?.canModifySafety, false)

        // Ensure WindowServer is protected
        let wsGroup = groups.first { $0.displayName == "WindowServer" }
        XCTAssertEqual(wsGroup?.isSystemProtected, true)
        XCTAssertEqual(wsGroup?.canModifySafety, false)
    }

    func testPostOrderProcessTreeCollection() {
        let p1 = ProcessItem(pid: 100, ppid: 1, uid: 501, name: "parent", execPath: "", appBundlePath: nil, ramBytes: 1, residentBytes: 1, compressedBytes: 0, swapBytes: 0, footprintBytes: 1, cpuPercent: 0, isSuspended: false, isBackgroundThrottled: false)
        let p2 = ProcessItem(pid: 101, ppid: 100, uid: 501, name: "child", execPath: "", appBundlePath: nil, ramBytes: 1, residentBytes: 1, compressedBytes: 0, swapBytes: 0, footprintBytes: 1, cpuPercent: 0, isSuspended: false, isBackgroundThrottled: false)
        let p3 = ProcessItem(pid: 102, ppid: 101, uid: 501, name: "grandchild", execPath: "", appBundlePath: nil, ramBytes: 1, residentBytes: 1, compressedBytes: 0, swapBytes: 0, footprintBytes: 1, cpuPercent: 0, isSuspended: false, isBackgroundThrottled: false)

        let ordered = ProcessGrouper.collectProcessTreePIDs(
            rootPIDs: [100],
            allProcesses: [p1, p2, p3],
            excludePID: 99999
        )
        // Grandchild first, then child, then parent
        XCTAssertEqual(ordered, [102, 101, 100])
    }

    func testTopOutputParsing() {
        let sample = """
        Processes: 412 total, 3 running, 409 sleeping, 2145 threads
        Load Avg: 2.14, 1.98, 1.87
        PID    CMPRS
        102    0B
        544    320M+
        891    2G-
        """
        let map = MemoryCollector.parseTopOutput(sample)
        XCTAssertNil(map[102])
        XCTAssertEqual(map[544], 320 * 1024 * 1024)
        XCTAssertEqual(map[891], 2 * 1024 * 1024 * 1024)
    }

    func testLiveMemoryCollectorSnapshot() {
        let collector = MemoryCollector()
        let snap = collector.collectSnapshot(whitelistedIDs: [], throttledGroupIDs: [])
        XCTAssertGreaterThan(snap.system.totalRAMBytes, 0)
        XCTAssertLessThanOrEqual(snap.system.availableRAMBytes, snap.system.totalRAMBytes)
        XCTAssertFalse(snap.groups.isEmpty)
    }
}
