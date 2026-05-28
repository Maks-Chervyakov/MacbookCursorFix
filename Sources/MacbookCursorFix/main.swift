import AppKit
import ApplicationServices
import CoreGraphics
import CursorMappingCore
import Foundation

private struct CursorMapperStatus: Sendable {
    let enabled: Bool
    let detail: String
    let pairDescription: String?
    let needsPermission: Bool
    let mode: CursorBridgeMode
}

private final class CursorMapper: @unchecked Sendable {
    private static let modeDefaultsKey = "CursorBridgeMode"

    private var mapper: CursorPercentageMapper?
    private var pair: DisplayPair?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var edgePollTimer: Timer?
    private var rearmGate = CursorRearmGate()
    private var lastWarpTime: TimeInterval = 0
    private var mode: CursorBridgeMode
    private var requestedAccessibilityPromptThisRun = false

    private(set) var enabled = false
    var onStatusChange: ((CursorMapperStatus) -> Void)?

    init() {
        let storedMode = UserDefaults.standard.string(forKey: Self.modeDefaultsKey)
            .flatMap(CursorBridgeMode.init(rawValue:))
        mode = storedMode ?? .comfort
    }

    func setEnabled(_ shouldEnable: Bool, promptIfNeeded: Bool = false) {
        enabled = shouldEnable

        if shouldEnable {
            start(promptIfNeeded: promptIfNeeded)
        } else {
            stopEventTap()
            publish(detail: "Disabled", needsPermission: false)
        }
    }

    func setMode(_ nextMode: CursorBridgeMode) {
        guard mode != nextMode else { return }

        mode = nextMode
        UserDefaults.standard.set(nextMode.rawValue, forKey: Self.modeDefaultsKey)
        rearmGate.reset()

        if enabled {
            start(promptIfNeeded: false)
        } else {
            loadDisplayPair()
            publish(detail: "Disabled", needsPermission: false)
        }
    }

    func refreshDisplays() {
        loadDisplayPair()
        rearmGate.reset()

        if enabled {
            start(promptIfNeeded: false)
        } else {
            publish(detail: "Disabled", needsPermission: false)
        }
    }

    func requestAccessibilityPermission() {
        guard !AXIsProcessTrusted() else {
            if enabled {
                start(promptIfNeeded: false)
            } else {
                publish(detail: "Disabled", needsPermission: false)
            }
            return
        }

        requestedAccessibilityPromptThisRun = true
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        publish(detail: "Permission needed", needsPermission: true)
    }

    private func start(promptIfNeeded: Bool) {
        stopEventTap()
        loadDisplayPair()
        rearmGate.reset()

        guard mapper != nil else {
            publish(detail: "Display pair unavailable", needsPermission: false)
            return
        }

        startEdgePolling()

        guard ensureAccessibilityPermission(promptIfNeeded: promptIfNeeded) else {
            publish(detail: "Permission needed", needsPermission: true)
            return
        }

        guard let tap = createEventTap() else {
            publish(detail: "Permission needed", needsPermission: true)
            return
        }

        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)

        if let runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            publish(detail: "Active", needsPermission: false)
        } else {
            eventTap = nil
            publish(detail: "Event tap unavailable", needsPermission: false)
        }
    }

    private func stopEventTap() {
        edgePollTimer?.invalidate()
        edgePollTimer = nil

        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }

        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
        }

        runLoopSource = nil
        eventTap = nil
    }

    private func loadDisplayPair() {
        let displays = currentDisplays()
        pair = DisplayPairResolver.chooseBuiltInRightOfExternal(from: displays)
        mapper = pair.map { CursorPercentageMapper(pair: $0, configuration: CursorMappingConfiguration(mode: mode)) }
    }

    private func currentDisplays() -> [DisplayBounds] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)

        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)

        let names = screenNamesByDisplayID()

        return ids.map { id in
            DisplayBounds(
                id: id,
                name: names[id] ?? "Display \(id)",
                isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                frame: CGDisplayBounds(id)
            )
        }
    }

    private func screenNamesByDisplayID() -> [CGDirectDisplayID: String] {
        var names: [CGDirectDisplayID: String] = [:]

        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }

            names[CGDirectDisplayID(number.uint32Value)] = screen.localizedName
        }

        return names
    }

    private func ensureAccessibilityPermission(promptIfNeeded: Bool) -> Bool {
        if AXIsProcessTrusted() {
            return true
        }

        guard promptIfNeeded, !requestedAccessibilityPromptThisRun else {
            return false
        }

        requestedAccessibilityPromptThisRun = true
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private func createEventTap() -> CFMachPort? {
        let mask = [
            CGEventType.mouseMoved,
            .leftMouseDragged,
            .rightMouseDragged,
            .otherMouseDragged
        ].reduce(CGEventMask(0)) { result, type in
            result | (CGEventMask(1) << Int(type.rawValue))
        }

        return CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: cursorEventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return
        }

        guard type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged || type == .otherMouseDragged else {
            return
        }

        guard let mapper, let pair else { return }

        let location = event.location
        let deltaX = CGFloat(event.getDoubleValueField(.mouseEventDeltaX))
        rearmGate.observe(at: location, pair: pair, configuration: mapper.configuration)

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastWarpTime >= mapper.configuration.cooldown else { return }

        guard let warp = mapper.warpTarget(for: location, deltaX: deltaX) else { return }
        guard rearmGate.allows(warp.direction, at: location, pair: pair, configuration: mapper.configuration) else {
            return
        }

        lastWarpTime = now
        rearmGate.record(warp)
        CGWarpMouseCursorPosition(warp.destination)
    }

    private func startEdgePolling() {
        edgePollTimer?.invalidate()
        edgePollTimer = Timer.scheduledTimer(withTimeInterval: 0.050, repeats: true) { [weak self] _ in
            self?.pollPinnedEdge()
        }
    }

    private func pollPinnedEdge() {
        guard let mapper, let pair else { return }
        guard let location = CGEvent(source: nil)?.location else { return }

        rearmGate.observe(at: location, pair: pair, configuration: mapper.configuration)

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastWarpTime >= mapper.configuration.cooldown else { return }
        guard let warp = mapper.warpTarget(for: location, deltaX: 0) else { return }
        guard rearmGate.allows(warp.direction, at: location, pair: pair, configuration: mapper.configuration) else {
            return
        }

        lastWarpTime = now
        rearmGate.record(warp)
        CGWarpMouseCursorPosition(warp.destination)
    }

    private func publish(detail: String, needsPermission: Bool) {
        let pairDescription = pair.map { "\($0.external.name) -> \($0.builtIn.name)" }
        let status = CursorMapperStatus(
            enabled: enabled,
            detail: detail,
            pairDescription: pairDescription,
            needsPermission: needsPermission,
            mode: mode
        )

        onStatusChange?(status)
    }
}

private func cursorEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }

    let mapper = Unmanaged<CursorMapper>.fromOpaque(userInfo).takeUnretainedValue()
    mapper.handle(type: type, event: event)
    return Unmanaged.passUnretained(event)
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let barItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let mapper = CursorMapper()

    private let enabledItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")
    private let statusItem = NSMenuItem(title: "Status: Starting", action: nil, keyEquivalent: "")
    private let pairItem = NSMenuItem(title: "Pair: Unknown", action: nil, keyEquivalent: "")
    private let modeRootItem = NSMenuItem(title: "Mode", action: nil, keyEquivalent: "")
    private let modeMenu = NSMenu()
    private let accessibilityItem = NSMenuItem(
        title: "Open Accessibility Settings",
        action: #selector(openAccessibilitySettings),
        keyEquivalent: ""
    )
    private let refreshItem = NSMenuItem(title: "Refresh Displays", action: #selector(refreshDisplays), keyEquivalent: "r")
    private let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMenu()

        mapper.onStatusChange = { [weak self] status in
            self?.render(status)
        }

        mapper.setEnabled(true, promptIfNeeded: true)
    }

    private func configureMenu() {
        setStatusIcon(systemName: "cursorarrow.motionlines", fallbackTitle: "C%")

        let menu = NSMenu()
        enabledItem.target = self
        accessibilityItem.target = self
        refreshItem.target = self
        quitItem.target = self

        statusItem.isEnabled = false
        pairItem.isEnabled = false
        configureModeMenu()

        menu.addItem(enabledItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(statusItem)
        menu.addItem(pairItem)
        menu.addItem(modeRootItem)
        menu.addItem(accessibilityItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(refreshItem)
        menu.addItem(quitItem)

        barItem.menu = menu
    }

    private func render(_ status: CursorMapperStatus) {
        enabledItem.state = status.enabled ? .on : .off
        statusItem.title = "Status: \(status.detail)"
        pairItem.title = "Pair: \(status.pairDescription ?? "Unavailable")"
        renderModeSelection(status.mode)

        if status.needsPermission {
            setStatusIcon(systemName: "exclamationmark.triangle", fallbackTitle: "C!")
        } else if status.enabled {
            setStatusIcon(systemName: "cursorarrow.motionlines", fallbackTitle: "C%")
        } else {
            setStatusIcon(systemName: "cursorarrow", fallbackTitle: "C-")
        }
    }

    private func configureModeMenu() {
        for mode in CursorBridgeMode.allCases {
            let item = NSMenuItem(title: mode.displayName, action: #selector(selectMode), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            modeMenu.addItem(item)
        }

        modeRootItem.submenu = modeMenu
    }

    private func renderModeSelection(_ selectedMode: CursorBridgeMode) {
        modeRootItem.title = "Mode: \(selectedMode.displayName)"

        for item in modeMenu.items {
            guard let rawValue = item.representedObject as? String else { continue }
            item.state = rawValue == selectedMode.rawValue ? .on : .off
        }
    }

    private func setStatusIcon(systemName: String, fallbackTitle: String) {
        guard let button = barItem.button else { return }

        if let image = NSImage(systemSymbolName: systemName, accessibilityDescription: fallbackTitle) {
            image.isTemplate = true
            button.image = image
            button.title = ""
        } else {
            button.image = nil
            button.title = fallbackTitle
        }
    }

    @objc private func toggleEnabled() {
        mapper.setEnabled(!mapper.enabled, promptIfNeeded: !mapper.enabled)
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = CursorBridgeMode(rawValue: rawValue) else {
            return
        }

        mapper.setMode(mode)
    }

    @objc private func refreshDisplays() {
        mapper.refreshDisplays()
    }

    @objc private func openAccessibilitySettings() {
        mapper.requestAccessibilityPermission()

        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: "/System/Applications/System Settings.app"),
                configuration: NSWorkspace.OpenConfiguration()
            )
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

private let app = NSApplication.shared
private let delegate = AppDelegate()
app.delegate = delegate
app.run()
