import Foundation
import AppKit
import ServiceManagement

// MARK: - AWDL State

enum AWDLState: String {
    case on = "AWDL On"
    case off = "AWDL Off"
}

// MARK: - Auto-Off Mode

enum AutoOffMode: String {
    case off = "Off"
    case moonlight = "Moonlight"
}

// MARK: - AppDelegate

class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem!
    private var monitor: AWDLRouteMonitor!
    private var currentMode: AWDLState = .on

    // Auto-off feature
    private var autoOffMode: AutoOffMode = .off
    private var autoOffTimer: DispatchSourceTimer?
    private let autoOffQueue = DispatchQueue(label: "com.awdl.autooff", qos: .utility)
    private let moonlightPath = "/Applications/Moonlight.app"
    private var manualOverride: Bool = false  // True if user manually toggled while auto-off was active

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Create status bar item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        // Create the route monitor
        monitor = AWDLRouteMonitor.shared

        // Check initial awdl0 state
        if monitor.awdl0IsCurrentlyUp() {
            currentMode = .on
        }

        updateIcon()
        updateMenu()
    }

    // MARK: - Toggle Action

    @objc func toggleAWDL() {
        manualOverride = true
        if currentMode == .on {
            setAWDLOff()
        } else {
            setAWDLOn()
        }
    }

    private func setAWDLOn() {
        currentMode = .on
        monitor.stopSuppressing()
        monitor.bringAWDLUp()
        updateIcon()
        updateMenu()
    }

    private func setAWDLOff() {
        currentMode = .off
        monitor.startSuppressing()
        monitor.bringAWDLDown()
        updateIcon()
        updateMenu()
    }

    // MARK: - Auto-Off Menu Actions

    @objc func cycleAutoOffMode() {
        switch autoOffMode {
        case .off:
            autoOffMode = .moonlight
            startAutoOffMonitor()
        case .moonlight:
            autoOffMode = .off
            stopAutoOffMonitor()
        }
        // Clear manual override when changing auto-off mode
        manualOverride = false
        updateMenu()
    }

    @objc func toggleLaunchAtLogin() {
        if isLaunchAtLoginEnabled() {
            disableLaunchAtLogin()
        } else {
            enableLaunchAtLogin()
        }
        updateMenu()
    }

    @objc func quit() {
        stopAutoOffMonitor()
        monitor.stopSuppressing()
        monitor.bringAWDLUp()
        NSApplication.shared.terminate(self)
    }

    // MARK: - Auto-Off Monitor

    private func startAutoOffMonitor() {
        NSLog("[AWDL] Auto-off monitor started (Moonlight)")
        // Check immediately
        checkAutoOff()
        // Then poll every 2 seconds
        let timer = DispatchSource.makeTimerSource(queue: autoOffQueue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            self?.checkAutoOff()
        }
        timer.resume()
        autoOffTimer = timer
    }

    private func stopAutoOffMonitor() {
        autoOffTimer?.cancel()
        autoOffTimer = nil
        NSLog("[AWDL] Auto-off monitor stopped")
        // If we were auto-off, restore awdl0
        if autoOffMode == .off && currentMode == .off && !manualOverride {
            DispatchQueue.main.async { [weak self] in
                self?.setAWDLOn()
            }
        }
    }

    private func checkAutoOff() {
        let moonlightRunning = isAppRunning(at: moonlightPath)

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }

            if moonlightRunning && self.currentMode == .on {
                // Moonlight just started — turn AWDL off
                NSLog("[AWDL] Moonlight detected, auto-disabling AWDL")
                self.manualOverride = false
                self.setAWDLOff()
            } else if !moonlightRunning && self.currentMode == .off && !self.manualOverride {
                // Moonlight closed — turn AWDL back on
                NSLog("[AWDL] Moonlight not running, auto-enabling AWDL")
                self.setAWDLOn()
            }
        }
    }

    private func isAppRunning(at path: String) -> Bool {
        let bundle = Bundle(path: path)
        let bundleId = bundle?.bundleIdentifier ?? ""
        if bundleId.isEmpty { return false }

        for app in NSWorkspace.shared.runningApplications {
            if app.bundleIdentifier == bundleId {
                return true
            }
        }
        return false
    }

    // MARK: - Menu

    private func updateMenu() {
        let menu = NSMenu()

        // Single toggle item — click to flip state
        let toggleItem = NSMenuItem(
            title: currentMode == .on ? "Turn AWDL Off" : "Turn AWDL On",
            action: #selector(toggleAWDL),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        menu.addItem(NSMenuItem.separator())

        // Auto-off mode submenu
        let autoOffItem = NSMenuItem(
            title: "Auto-Off When",
            action: nil,
            keyEquivalent: ""
        )
        let autoOffMenu = NSMenu()
        let offItem = NSMenuItem(
            title: "Off",
            action: #selector(cycleAutoOffMode),
            keyEquivalent: ""
        )
        offItem.target = self
        offItem.state = (autoOffMode == .off) ? .on : .off
        autoOffMenu.addItem(offItem)

        let moonlightItem = NSMenuItem(
            title: "Moonlight Running",
            action: #selector(cycleAutoOffMode),
            keyEquivalent: ""
        )
        moonlightItem.target = self
        moonlightItem.state = (autoOffMode == .moonlight) ? .on : .off
        autoOffMenu.addItem(moonlightItem)

        autoOffItem.submenu = autoOffMenu
        menu.addItem(autoOffItem)

        menu.addItem(NSMenuItem.separator())

        // Status
        let statusMenuItem = NSMenuItem(
            title: monitor.awdl0IsCurrentlyUp() ? "awdl0: active" : "awdl0: inactive",
            action: nil,
            keyEquivalent: ""
        )
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        if currentMode == .off && monitor.isSuppressing {
            let suppressingItem = NSMenuItem(
                title: "watchdog: active",
                action: nil,
                keyEquivalent: ""
            )
            suppressingItem.isEnabled = false
            menu.addItem(suppressingItem)
        }

        if autoOffMode != .off {
            let autoStatusItem = NSMenuItem(
                title: "auto-off: \(autoOffMode.rawValue)",
                action: nil,
                keyEquivalent: ""
            )
            autoStatusItem.isEnabled = false
            menu.addItem(autoStatusItem)
        }

        menu.addItem(NSMenuItem.separator())

        // Launch at login
        let loginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = isLaunchAtLoginEnabled() ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(NSMenuItem.separator())

        // Quit
        let quitItem = NSMenuItem(
            title: "Quit",
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - Icon

    private func updateIcon() {
        if let button = statusItem.button {
            let symbolName = currentMode == .on
                ? "antenna.radiowaves.left.and.right"
                : "antenna.radiowaves.left.and.right.slash"
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "AWDL Toggle")
                ?? NSImage(systemSymbolName: "antenna.radiowaves.left.and.right", accessibilityDescription: "AWDL Toggle")
            button.image = image?.withSymbolConfiguration(config)
            button.image?.isTemplate = true
        }
    }

    // MARK: - Launch at Login

    private func isLaunchAtLoginEnabled() -> Bool {
        if #available(macOS 13.0, *) {
            let service = SMAppService.mainApp
            return service.status == .enabled
        }
        return false
    }

    private func enableLaunchAtLogin() {
        if #available(macOS 13.0, *) {
            do {
                try SMAppService.mainApp.register()
            } catch {
                NSLog("Failed to register launch at login: \(error)")
            }
        }
    }

    private func disableLaunchAtLogin() {
        if #available(macOS 13.0, *) {
            do {
                try SMAppService.mainApp.unregister()
            } catch {
                NSLog("Failed to unregister launch at login: \(error)")
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopAutoOffMonitor()
        monitor.stopSuppressing()
        monitor.bringAWDLUp()
    }
}