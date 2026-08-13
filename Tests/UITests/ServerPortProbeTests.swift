import Foundation
import LLMServerCLI
import Testing

struct ServerPortProbeTests {
    @Test("invalid port returns invalidAddress")
    func invalidPort() {
        #expect(ServerPortProbe.availability(host: "127.0.0.1", port: 0) == .invalidAddress)
        #expect(ServerPortProbe.availability(host: "127.0.0.1", port: -1) == .invalidAddress)
        #expect(ServerPortProbe.availability(host: "127.0.0.1", port: 65_536) == .invalidAddress)
    }

    @Test("bound port returns addressInUse")
    func boundPort() throws {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        #expect(fd >= 0)
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.bind(fd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(bindResult == 0)
        #expect(listen(fd, 1) == 0)

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let getsockResult = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                getsockname(fd, sockaddrPtr, &addrLen)
            }
        }
        #expect(getsockResult == 0)

        let port = Int(UInt16(bigEndian: boundAddr.sin_port))
        #expect(port > 0)

        let result = ServerPortProbe.availability(host: "127.0.0.1", port: port)
        #expect(result == .addressInUse)
    }

    @Test("freed port returns available")
    func freedPort() throws {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        #expect(fd >= 0)

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.bind(fd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(bindResult == 0)

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                getsockname(fd, sockaddrPtr, &addrLen)
            }
        }
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))
        close(fd)

        let result = ServerPortProbe.availability(host: "127.0.0.1", port: port)
        #expect(result == .available)
    }
}
