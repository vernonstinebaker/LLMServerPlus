import Darwin
import Foundation

public enum ServerEndpointAvailability: Equatable, Sendable {
    case available
    case addressInUse
    case invalidAddress
}

public enum ServerPortProbe {
    public static func availability(host: String, port: Int) -> ServerEndpointAvailability {
        guard (1 ... 65535).contains(port) else {
            return .invalidAddress
        }

        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICSERV
        hints.ai_family = host.contains(":") ? AF_INET6 : AF_INET
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var addresses: UnsafeMutablePointer<addrinfo>?
        guard
            getaddrinfo(host, String(port), &hints, &addresses) == 0,
            let firstAddress = addresses else
        {
            return .invalidAddress
        }
        defer { freeaddrinfo(firstAddress) }

        var foundAddressInUse = false
        var current: UnsafeMutablePointer<addrinfo>? = firstAddress
        while let candidate = current {
            let info = candidate.pointee
            let descriptor = socket(info.ai_family, info.ai_socktype, info.ai_protocol)
            if descriptor >= 0 {
                var reuse: Int32 = 1
                _ = withUnsafePointer(to: &reuse) { pointer in
                    setsockopt(
                        descriptor,
                        SOL_SOCKET,
                        SO_REUSEADDR,
                        pointer,
                        socklen_t(MemoryLayout<Int32>.size)
                    )
                }
                let bindResult = Darwin.bind(descriptor, info.ai_addr, info.ai_addrlen)
                let bindError = errno
                close(descriptor)
                if bindResult == 0 {
                    return .available
                }
                if bindError == EADDRINUSE {
                    foundAddressInUse = true
                }
            }
            current = info.ai_next
        }
        return foundAddressInUse ? .addressInUse : .invalidAddress
    }
}
