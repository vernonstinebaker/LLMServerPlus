import Darwin
import Foundation
import LLMServerCLI
import Testing

@Suite(.serialized)
struct ServerPortProbeTests {
    @Test("invalid port returns invalidAddress")
    func invalidPort() {
        #expect(ServerPortProbe.availability(host: "127.0.0.1", port: 0) == .invalidAddress)
        #expect(ServerPortProbe.availability(host: "127.0.0.1", port: -1) == .invalidAddress)
        #expect(ServerPortProbe.availability(host: "127.0.0.1", port: 65536) == .invalidAddress)
    }

    @Test("bound port returns addressInUse")
    func boundPort() {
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
    func freedPort() {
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
        _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                getsockname(fd, sockaddrPtr, &addrLen)
            }
        }
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))
        close(fd)

        let result = ServerPortProbe.availability(host: "127.0.0.1", port: port)
        #expect(result == .available)
    }

    @Test("TIME_WAIT port returns available because the server binds with SO_REUSEADDR")
    func timeWaitPortReturnsAvailable() {
        let listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        #expect(listener >= 0)
        var reuse: Int32 = 1
        _ = withUnsafePointer(to: &reuse) { pointer in
            setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, pointer, socklen_t(MemoryLayout<Int32>.size))
        }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.bind(listener, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(bindResult == 0)
        #expect(listen(listener, 1) == 0)

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                getsockname(listener, sockaddrPtr, &addrLen)
            }
        }
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))
        #expect(port > 0)

        let client = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        #expect(client >= 0)
        var dest = sockaddr_in()
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = boundAddr.sin_port
        dest.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connectResult = withUnsafePointer(to: &dest) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.connect(client, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(connectResult == 0)

        let accepted = accept(listener, nil, nil)
        #expect(accepted >= 0)
        close(client)
        if accepted >= 0 {
            close(accepted)
        }
        close(listener)

        let result = ServerPortProbe.availability(host: "127.0.0.1", port: port)
        #expect(result == .available)
    }

    @Test("listening socket with SO_REUSEADDR still reports addressInUse")
    func reuseAddrListenerReportsInUse() {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        #expect(fd >= 0)
        defer { close(fd) }

        var reuse: Int32 = 1
        _ = withUnsafePointer(to: &reuse) { pointer in
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, pointer, socklen_t(MemoryLayout<Int32>.size))
        }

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
        _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                getsockname(fd, sockaddrPtr, &addrLen)
            }
        }
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))
        #expect(port > 0)

        let result = ServerPortProbe.availability(host: "127.0.0.1", port: port)
        #expect(result == .addressInUse)
    }
}
