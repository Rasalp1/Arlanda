import Foundation
import Darwin
import ArlandaIPC

/// Lightweight local Unix domain socket server for the `arlanda` CLI.
final class IPCSocketServer: @unchecked Sendable {
    private let socketPath: String
    private let queue = DispatchQueue(label: "com.arlanda.ipc.server", qos: .userInitiated)
    private var serverFD: Int32 = -1
    private var isRunning = false
    private let handler: @Sendable (IPCRequest) async -> IPCResponse

    init(
        socketPath: String = IPCSocketConfig.socketPath,
        handler: @escaping @Sendable (IPCRequest) async -> IPCResponse
    ) {
        self.socketPath = socketPath
        self.handler = handler
    }

    func start() {
        queue.async { [weak self] in
            self?.runServer()
        }
    }

    func stop() {
        isRunning = false
        // Without a bound FD the socket file belongs to another instance.
        guard serverFD >= 0 else { return }
        Darwin.close(serverFD)
        serverFD = -1
        unlink(socketPath)
    }

    deinit {
        stop()
    }

    private func runServer() {
        guard !IPCSocketConfig.isListening(at: socketPath) else {
            NSLog("Arlanda: another instance already owns %@; CLI control is disabled here", socketPath)
            return
        }
        unlink(socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard socketPath.utf8.count < maxLen else {
            Darwin.close(fd)
            return
        }

        _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { cStr in
                strncpy(cStr, socketPath, maxLen - 1)
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(fd)
            return
        }

        // Restrict socket permissions to current user only
        chmod(socketPath, 0o600)

        guard Darwin.listen(fd, 16) == 0 else {
            Darwin.close(fd)
            unlink(socketPath)
            return
        }

        self.serverFD = fd
        self.isRunning = true

        while isRunning {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(fd, sockPtr, &clientLen)
                }
            }

            if clientFD < 0 {
                if !isRunning { break }
                continue
            }

            let handler = self.handler
            DispatchQueue.global(qos: .userInitiated).async {
                Self.handleClient(fd: clientFD, handler: handler)
            }
        }
    }

    private static func handleClient(
        fd: Int32,
        handler: @escaping @Sendable (IPCRequest) async -> IPCResponse
    ) {
        defer { Darwin.close(fd) }

        // Fails once the peer has disconnected; replying unprotected would SIGPIPE the whole app.
        var noSigPipe: Int32 = 1
        let canReply = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size)) == 0

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buffer.append(chunk, count: n)
            if chunk[0..<n].contains(0x0A) { // newline-delimited
                break
            }
            if buffer.count > 1_048_576 { break }
        }

        let response: IPCResponse
        do {
            let trimmed = String(decoding: buffer, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let jsonData = trimmed.data(using: .utf8), !jsonData.isEmpty else {
                throw NSError(domain: "ArlandaIPC", code: 1, userInfo: [NSLocalizedDescriptionKey: "Empty request"])
            }
            let request = try JSONDecoder().decode(IPCRequest.self, from: jsonData)
            let semaphore = DispatchSemaphore(value: 0)
            var result = IPCResponse(ok: false, error: "Internal error")
            Task {
                result = await handler(request)
                semaphore.signal()
            }
            semaphore.wait()
            response = result
        } catch {
            response = IPCResponse(ok: false, error: error.localizedDescription)
        }

        if canReply, var encoded = try? JSONEncoder().encode(response) {
            encoded.append(0x0A)
            encoded.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var written = 0
                while written < encoded.count {
                    let w = Darwin.write(fd, base.advanced(by: written), encoded.count - written)
                    if w <= 0 { break }
                    written += w
                }
            }
        }
    }
}
