import Foundation
import AppKit
import ServiceManagement

// MARK: - AWDL State

enum AWDLState: String {
    case on = "AWDL On"
    case off = "AWDL Off"
}

// MARK: - AppDelegate

class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem!
    private var monitor: AWDLRouteMonitor!
    private var currentMode: AWDLState = .on

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Create status bar item with a fixed length for our drawn icon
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
        if currentMode == .on {
            currentMode = .off
            monitor.startSuppressing()
            monitor.bringAWDLDown()
        } else {
            currentMode = .on
            monitor.stopSuppressing()
            monitor.bringAWDLUp()
        }
        updateIcon()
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
        monitor.stopSuppressing()
        monitor.bringAWDLUp()
        NSApplication.shared.terminate(self)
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

    // MARK: - Icon (drawn programmatically — no SF Symbols, no emoji)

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
        monitor.stopSuppressing()
        monitor.bringAWDLUp()
    }
}