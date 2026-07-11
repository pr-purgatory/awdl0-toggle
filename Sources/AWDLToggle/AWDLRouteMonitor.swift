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
    private let queue = DispatchQueue(label: "com.awdl.monitor", qos: .utility)
    private let lock = NSLock()

    private init() {
        setup()
    }

    // MARK: - Setup

    private func setup() {
        // Get interface index
        interfaceIndex = UInt32(if_nametoindex(interfaceName))
        if interfaceIndex == 0 {
            NSLog("[AWDL] Warning: awdl0 interface not found")
            return
        }

        // Create AF_ROUTE socket to monitor interface changes
        routeSocket = socket(AF_ROUTE, SOCK_RAW, 0)
        if routeSocket < 0 {
            NSLog("[AWDL] Error creating AF_ROUTE socket: \(String(cString: strerror(errno)))")
            return
        }

        // Set non-blocking
        let flags = fcntl(routeSocket, F_GETFL, 0)
        if fcntl(routeSocket, F_SETFL, flags | O_NONBLOCK) < 0 {
            NSLog("[AWDL] Error setting O_NONBLOCK: \(String(cString: strerror(errno)))")
            return
        }

        // Create dispatch source for the route socket
        routeSource = DispatchSource.makeReadSource(fileDescriptor: routeSocket, queue: queue)
        routeSource?.setEventHandler { [weak self] in
            self?.handleRouteMessage()
        }
        routeSource?.resume()

        NSLog("[AWDL] Monitor initialized, awdl0 index: \(interfaceIndex)")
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

        buffer.withUnsafeBufferPointer { ptr in
            let rtMsg = ptr.baseAddress!.withMemoryRebound(
                to: rt_msghdr.self,
                capacity: 1
            ) {
                $0.pointee
            }

            // We only care about interface info messages
            guard rtMsg.rtm_type == RTM_IFINFO else { return }

            // Cast to if_msghdr to get interface index and flags
            let ifMsg = ptr.baseAddress!.withMemoryRebound(
                to: if_msghdr.self,
                capacity: 1
            ) {
                $0.pointee
            }

            // Check if this is our interface
            guard ifMsg.ifm_index == Int32(interfaceIndex) else { return }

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

    /// Brings awdl0 down using sudo ifconfig (requires sudoers NOPASSWD rule)
    func bringAWDLDown() {
        bringAWDLDownViaSudo()
    }

    /// Brings awdl0 up using sudo ifconfig (requires sudoers NOPASSWD rule)
    func bringAWDLUp() {
        bringAWDLViaSudo(state: "up")
    }

    /// Checks if awdl0 is currently in the UP state
    func awdl0IsCurrentlyUp() -> Bool {
        let task = Process()
        task.launchPath = "/sbin/ifconfig"
        task.arguments = [interfaceName]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()

        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            return false
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""

        return output.contains("UP") && output.contains("active")
    }

    // MARK: - Private

    private func bringAWDLDownViaSudo() {
        runSudoIfconfig(state: "down")
    }

    private func bringAWDLViaSudo(state: String) {
        runSudoIfconfig(state: state)
    }

    private func runSudoIfconfig(state: String) {
        let task = Process()
        task.launchPath = "/usr/bin/sudo"
        task.arguments = ["-n", "/sbin/ifconfig", interfaceName, state]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe

        do {
            try task.run()
            task.waitUntilExit()

            if task.terminationStatus != 0 {
                let errorData = pipe.fileHandleForReading.readDataToEndOfFile()
                let errorMsg = String(data: errorData, encoding: .utf8) ?? "unknown"
                NSLog("[AWDL] sudo ifconfig \(interfaceName) \(state) failed (exit=\(task.terminationStatus)): \(errorMsg)")
            } else {
                NSLog("[AWDL] sudo ifconfig \(interfaceName) \(state) succeeded")
            }
        } catch {
            NSLog("[AWDL] Failed to run sudo ifconfig: \(error)")
        }
    }
}