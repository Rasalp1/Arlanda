import XCTest
import Darwin
@testable import ArlandaIPC

final class GridLayoutTests: XCTestCase {
    func testHorizontalUpToFour() {
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 0), [])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 1), [1])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 2), [2])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 3), [3])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 4), [4])
    }

    func testBalancedGridFiveAndAbove() {
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 5), [3, 2])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 6), [3, 3])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 7), [3, 3, 1])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 8), [3, 3, 2])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 9), [3, 3, 3])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 10), [4, 4, 2])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 11), [4, 4, 3])
        XCTAssertEqual(GridLayoutCalculator.rowDistribution(count: 12), [4, 4, 4])
    }

    func testAllCountsSumToTotal() {
        for n in 1...30 {
            let rows = GridLayoutCalculator.rowDistribution(count: n)
            XCTAssertEqual(rows.reduce(0, +), n)
            XCTAssertTrue(rows.allSatisfy { $0 > 0 })
        }
    }

    func testIPCRoundTrip() throws {
        let req = IPCRequest(command: .spawn, title: "Agent 1", cwd: "/tmp", cmd: "echo hi")
        let data = try JSONEncoder().encode(req)
        let decoded = try JSONDecoder().decode(IPCRequest.self, from: data)
        XCTAssertEqual(decoded.command, .spawn)
        XCTAssertEqual(decoded.title, "Agent 1")
        XCTAssertEqual(decoded.cwd, "/tmp")
        XCTAssertEqual(decoded.cmd, "echo hi")
    }

    func testIsListeningDistinguishesLiveFromStaleSocket() throws {
        let path = "/tmp/arlanda-test-\(UUID().uuidString.prefix(8)).sock"
        defer { unlink(path) }
        XCTAssertFalse(IPCSocketConfig.isListening(at: path))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path.utf8) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(listen(fd, 1), 0)
        XCTAssertTrue(IPCSocketConfig.isListening(at: path))

        close(fd) // leaves the file behind, as a crash would
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        XCTAssertFalse(IPCSocketConfig.isListening(at: path))
    }
}
