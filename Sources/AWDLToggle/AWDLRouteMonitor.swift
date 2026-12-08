import Foundation
import Darwin
import AppKit

// MARK: - AWDL Route Monitor

/// Monitors the AF_ROUTE socket for awdl0 interface state changes.
/// When suppressing, immediately brings awdl0 back down the instant macOS re-enables it.
/// Uses a sudoers rule for passwordless ifconfig instead of a privileged helper daemon.
class AWDLRouteMonitor {

    static let shared = AWDLRouteMonitor()

    private let interfaceName = "awdl0"
    private var interfaceIndex: UInt32 = 0
    private var routeSocket: Int32 = -1
    private var ioctlSocket: Int32 = -1
    private var routeSource: DispatchSourceRead?
    private var suppressFlag = false
    private var cachedIsUp = false
    private var watching = false
    private let queue = DispatchQueue(label: "com.awdl.monitor", qos: .utility)
    /// Serial queue for every ifconfig/sudo subprocess, so they never block the main thread
    /// and always run in the order they were requested.
    private let commandQueue = DispatchQueue(label: "com.awdl.commands", qos: .userInitiated)
    private let lock = NSLock()

    /// Retry delay while waiting for awdl0 to appear (doubles up to `maxRetryDelay`).
    private var retryDelay: TimeInterval = 2
    private let maxRetryDelay: TimeInterval = 60

    /// Called on the main thread whenever the cached awdl0 state may have changed.
    var onStateChange: (() -> Void)?

    private init() {
        queue.async { [weak self] in
            self?.setupOrScheduleRetry()
        }
    }

    // MARK: - Setup

    /// Tries to start the watcher. If awdl0 doesn't exist yet (e.g. Wi-Fi still coming up
    /// at login), tries again later with backoff instead of giving up for the app's lifetime.
    private func setupOrScheduleRetry() {
        if setup() {
            retryDelay = 2
            // Watcher is live: re-assert suppression in case it was requested before awdl0 existed.
            if isSuppressing {
                bringAWDLDownViaSudo()
            }
            refreshState()
            return
        }
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, maxRetryDelay)
        NSLog("[AWDL] Watcher not started; retrying in \(Int(delay))s")
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.setupOrScheduleRetry()
        }
    }

    /// Returns true once the route watcher is running. Must be called on `queue`.
    private func setup() -> Bool {
        if routeSource != nil { return true }

        // Get interface index
        let index = UInt32(if_nametoindex(interfaceName))
        if index == 0 {
            NSLog("[AWDL] Warning: awdl0 interface not found")
            return false
        }
        lock.lock()
        interfaceIndex = index
        lock.unlock()

        // Create AF_ROUTE socket to monitor interface changes
        routeSocket = socket(AF_ROUTE, SOCK_RAW, 0)
        if routeSocket < 0 {
            NSLog("[AWDL] Error creating AF_ROUTE socket: \(String(cString: strerror(errno)))")
            return false
        }

        // Set non-blocking
        let flags = fcntl(routeSocket, F_GETFL, 0)
        if fcntl(routeSocket, F_SETFL, flags | O_NONBLOCK) < 0 {
            NSLog("[AWDL] Error setting O_NONBLOCK: \(String(cString: strerror(errno)))")
            close(routeSocket)
            routeSocket = -1
            return false
        }

        // Create dispatch source for the route socket
        routeSource = DispatchSource.makeReadSource(fileDescriptor: routeSocket, queue: queue)
        routeSource?.setEventHandler { [weak self] in
            self?.handleRouteMessage()
        }
        routeSource?.resume()
        lock.lock()
        watching = true
        lock.unlock()

        NSLog("[AWDL] Monitor initialized, awdl0 index: \(index)")
        return true
    }

    // MARK: - Route Message Handling

    private func handleRouteMessage() {
        let bufferSize = 2048
        var buffer = [UInt8](repeating: 0, count: bufferSize)

        // Drain all pending messages
        while true {
            let len = read(routeSocket, &buffer, bufferSize)
            if len < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                }
                if errno == EINTR {
                    continue
                }
                NSLog("[AWDL] Error reading route socket: \(String(cString: strerror(errno)))")
                return
            }
            if len == 0 {
                break
            }

            // Parse the route message
            handleMessage(buffer: buffer, length: len)
        }
    }

    private func handleMessage(buffer: [UInt8], length: Int) {
        guard length >= MemoryLayout<rt_msghdr>.size else { return }

        let isOurInterface: Bool = buffer.withUnsafeBufferPointer { ptr in
            let rtMsg = ptr.baseAddress!.withMemoryRebound(
                to: rt_msghdr.self,
                capacity: 1
            ) {
                $0.pointee
            }

            // We only care about interface info messages
            guard rtMsg.rtm_type == RTM_IFINFO else { return false }

            // Cast to if_msghdr to get interface index and flags
            let ifMsg = ptr.baseAddress!.withMemoryRebound(
                to: if_msghdr.self,
                capacity: 1
            ) {
                $0.pointee
            }

            // Check if this is our interface
            guard ifMsg.ifm_index == Int32(interfaceIndex) else { return false }

            let flags = Int32(ifMsg.ifm_flags)

            if flags & IFF_UP != 0 {
                // awdl0 just came up!
                NSLog("[AWDL] awdl0 was brought UP (flags=0x\(String(flags, radix: 16)))")

                lock.lock()
                let shouldSuppress = suppressFlag
                lock.unlock()

                if shouldSuppress {
                    NSLog("[AWDL] Suppressing — bringing awdl0 back down immediately")
                    bringAWDLDownViaSudo()
                }
            } else {
                NSLog("[AWDL] awdl0 was brought DOWN (flags=0x\(String(flags, radix: 16)))")
            }
            return true
        }
        if isOurInterface {
            refreshState()
        }
    }

    // MARK: - Public API

    var isSuppressing: Bool {
        lock.lock()
        let val = suppressFlag
        lock.unlock()
        return val
    }

    func startSuppressing() {
        lock.lock()
        suppressFlag = true
        lock.unlock()
        NSLog("[AWDL] Suppression started")
    }

    func stopSuppressing() {
        lock.lock()
        suppressFlag = false
        lock.unlock()
        NSLog("[AWDL] Suppression stopped")
    }

    /// Whether the route watcher is running (false while waiting for awdl0 to appear).
    var isWatching: Bool {
        lock.lock()
        let val = watching
        lock.unlock()
        return val
    }

    /// Last known awdl0 state. Cheap; safe to read from the main thread.
    var isUp: Bool {
        lock.lock()
        let val = cachedIsUp
        lock.unlock()
        return val
    }

    /// Brings awdl0 down using sudo ifconfig (requires sudoers NOPASSWD rule). Non-blocking.
    func bringAWDLDown() {
        bringAWDLDownViaSudo()
    }

    /// Brings awdl0 up using sudo ifconfig (requires sudoers NOPASSWD rule).
    /// Non-blocking unless `wait` is true (used at quit, where the app would exit first).
    func bringAWDLUp(wait: Bool = false) {
        if wait {
            commandQueue.sync { self.runSudoIfconfig(state: "up") }
            refreshState()
        } else {
            bringAWDLViaSudo(state: "up")
        }
    }

    /// Re-reads awdl0 state off the main thread, updates `isUp`, then calls `completion`
    /// (and `onStateChange`) on the main thread.
    func refreshState(completion: ((Bool) -> Void)? = nil) {
        commandQueue.async { [weak self] in
            guard let self = self else { return }
            let up = self.awdl0IsCurrentlyUp()
            self.lock.lock()
            self.cachedIsUp = up
            self.lock.unlock()
            DispatchQueue.main.async {
                completion?(up)
                self.onStateChange?()
            }
        }
    }

    /// Checks if awdl0 is currently in the UP state. Blocks while ifconfig runs,
    /// so only call it off the main thread (use `isUp` / `refreshState` from the UI).
    private func awdl0IsCurrentlyUp() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/sbin/ifconfig")
        task.arguments = [interfaceName]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice

        do {
            try task.run()
        } catch {
            return false
        }
        // Read before waiting so a full pipe can't deadlock the child.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let output = String(data: data, encoding: .utf8) ?? ""

        return output.contains("UP") && output.contains("active")
    }

    // MARK: - Private

    private func bringAWDLDownViaSudo() {
        bringAWDLViaSudo(state: "down")
    }

    private func bringAWDLViaSudo(state: String) {
        commandQueue.async { [weak self] in
            self?.runSudoIfconfig(state: state)
            self?.refreshState()
        }
    }

    /// Runs synchronously. Only call on `commandQueue`.
    private func runSudoIfconfig(state: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        task.arguments = ["-n", "/sbin/ifconfig", interfaceName, state]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe

        do {
            try task.run()
            let outputData = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()

            if task.terminationStatus != 0 {
                let errorMsg = String(data: outputData, encoding: .utf8) ?? "unknown"
                NSLog("[AWDL] sudo ifconfig \(interfaceName) \(state) failed (exit=\(task.terminationStatus)): \(errorMsg)")
            } else {
                NSLog("[AWDL] sudo ifconfig \(interfaceName) \(state) succeeded")
            }
        } catch {
            NSLog("[AWDL] Failed to run sudo ifconfig: \(error)")
        }
    }
}