// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation
public import RemoteDesktopCore
import Synchronization

/// A connected UDP socket as a ``DatagramChannel``.
///
/// Plain BSD sockets rather than Network.framework: the media path needs a fixed local port shared
/// with nothing else, a large receive buffer, and arrival times taken as the datagram is read.
public final class UDPDatagramChannel: DatagramChannel {
    public let localPort: UInt16
    /// The receive buffer the kernel granted, in bytes. It can be less than was asked for.
    public let receiveBufferSize: Int
    /// The interface the socket is limited to, when the pin succeeded. `nil` when none was asked
    /// for, or the name was not an interface.
    let pinnedInterface: String?
    /// `AF_INET` or `AF_INET6`: the family the socket was connected with.
    let addressFamily: Int32

    private struct State {
        var descriptor: Int32
        var source: (any DispatchSourceRead)?
        var isClosed = false
        var onClose: (@Sendable (TransportError?) -> Void)?
        var survivedErrors = 0
        var errorsByCode: [Int32: Int] = [:]
    }

    private let queue: DispatchQueue
    private let state: Mutex<State>
    private let receivedOnce = Mutex(false)

    private init(descriptor: Int32, localPort: UInt16, receiveBufferSize: Int, pinnedInterface: String?, addressFamily: Int32) {
        self.localPort = localPort
        self.receiveBufferSize = receiveBufferSize
        self.pinnedInterface = pinnedInterface
        self.addressFamily = addressFamily
        queue = DispatchQueue(label: "llc.turing.Marionette.udp.\(localPort)", qos: .userInteractive)
        state = Mutex(State(descriptor: descriptor))
    }

    /// Errors from receiving or sending that the channel carried on through.
    public var survivedErrors: Int { state.withLock { $0.survivedErrors } }

    deinit {
        close()
    }

    /// Opens a socket to `host`, bound and connected as `options` ask. `interfaceName` limits the
    /// socket to that interface (`IP_BOUND_IF` / `IPV6_BOUND_IF`), the one the TCP connection is on.
    /// `preferredFamily` (`AF_INET` or `AF_INET6`) is how a hostname is resolved when the TCP
    /// connection already has one; a numeric address does not go through name lookup at all.
    public static func open(
        host: String, options: DatagramOptions, interfaceName: String? = nil, preferredFamily: Int32? = nil
    ) throws -> UDPDatagramChannel {
        // getaddrinfo on a NAT64 network synthesizes an IPv6 address for an IPv4 literal, and the
        // socket then never matches the IPv4 datagrams the peer sends. A literal is written into a
        // sockaddr of its own family instead.
        if let literal = literalAddress(host, port: options.remotePort) {
            return try open(literal, options: options, interfaceName: interfaceName)
        }
        var lastError = TransportError.unreachable(detail: String(localized: "no usable address for \(host)", bundle: #bundle))
        let families = preferredFamily.map { [$0, AF_UNSPEC] } ?? [AF_UNSPEC]
        var tried: Set<Int32> = []
        for family in families where tried.insert(family).inserted {
            let found: [PeerAddress]
            do {
                found = try lookup(host, port: options.remotePort, family: family)
            } catch let error as TransportError {
                lastError = error
                continue
            }
            for address in found {
                do {
                    return try open(address, options: options, interfaceName: interfaceName)
                } catch let error as TransportError {
                    lastError = error
                }
            }
        }
        throw lastError
    }

    /// A numeric host as a socket address, or `nil` when `host` is a name. An IPv6 scope (`%en0`
    /// or `%12`) becomes `sin6_scope_id`.
    static func literalAddress(_ host: String, port: UInt16) -> PeerAddress? {
        let (address, scope) = splitScope(host)
        if scope == nil {
            var v4 = in_addr()
            if address.withCString({ inet_pton(AF_INET, $0, &v4) }) == 1 {
                var sock = sockaddr_in()
                sock.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                sock.sin_family = sa_family_t(AF_INET)
                sock.sin_port = port.bigEndian
                sock.sin_addr = v4
                return PeerAddress(sock)
            }
        }
        let bare = address.hasPrefix("[") && address.hasSuffix("]") ? String(address.dropFirst().dropLast()) : address
        var v6 = in6_addr()
        guard bare.withCString({ inet_pton(AF_INET6, $0, &v6) }) == 1 else { return nil }
        var sock = sockaddr_in6()
        sock.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        sock.sin6_family = sa_family_t(AF_INET6)
        sock.sin6_port = port.bigEndian
        sock.sin6_addr = v6
        if let scope {
            let index = UInt32(scope) ?? if_nametoindex(scope)
            guard index != 0 else { return nil }
            sock.sin6_scope_id = index
        }
        return PeerAddress(sock)
    }

    /// `host` split at the first `%` when it is an IPv6 address. An IPv4 address has no scope.
    private static func splitScope(_ host: String) -> (address: String, scope: String?) {
        guard host.contains(":"), let percent = host.firstIndex(of: "%") else { return (host, nil) }
        return (String(host[..<percent]), String(host[host.index(after: percent)...]))
    }

    private static func lookup(_ host: String, port: UInt16, family: Int32) throws -> [PeerAddress] {
        var hints = addrinfo()
        hints.ai_family = family
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP
        hints.ai_flags = AI_NUMERICSERV
        var results: UnsafeMutablePointer<addrinfo>?
        let lookup = getaddrinfo(host, String(port), &hints, &results)
        if lookup == EAI_NONAME || lookup == EAI_FAMILY || lookup == EAI_ADDRFAMILY { return [] }
        guard lookup == 0, let results else {
            throw TransportError.unreachable(detail: String(localized: "name lookup failed: \(String(cString: gai_strerror(lookup)))", bundle: #bundle))
        }
        defer { freeaddrinfo(results) }
        var found: [PeerAddress] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = results
        while let info = cursor {
            let length = socklen_t(info.pointee.ai_addrlen)
            if let pointer = info.pointee.ai_addr, Int(length) <= MemoryLayout<sockaddr_storage>.size {
                var storage = sockaddr_storage()
                withUnsafeMutableBytes(of: &storage) { destination in
                    destination.baseAddress?.copyMemory(from: pointer, byteCount: Int(length))
                }
                found.append(PeerAddress(storage: storage, length: length, family: info.pointee.ai_family))
            }
            cursor = info.pointee.ai_next
        }
        return found
    }

    private static func open(_ peer: PeerAddress, options: DatagramOptions, interfaceName: String?) throws -> UDPDatagramChannel {
        let descriptor = socket(peer.family, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else { throw TransportError.other(detail: "socket: \(errnoText())") }
        var succeeded = false
        defer { if !succeeded { Darwin.close(descriptor) } }

        var one: Int32 = 1
        // Sessions to two Macs bind the same fixed ports. For connected unicast UDP on Darwin,
        // SO_REUSEADDR suffices: the kernel delivers by peer, and only a second socket to the same
        // Mac is refused, at connect.
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        if let wanted = options.receiveBufferSize {
            // The kernel refuses more than its maximum: step down in small steps until it agrees.
            var size = Int32(clamping: wanted)
            while size >= 64 * 1024,
                  setsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size)) != 0 {
                size -= size / 8
            }
        }
        var granted: Int32 = 0
        var grantedLength = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &granted, &grantedLength)
        // Before bind and connect. A datagram socket follows the default route, which is not always
        // the interface the TCP connection is on.
        let pinned = pin(descriptor, to: interfaceName, family: peer.family)

        if let localPort = options.localPort {
            let bound: Int32
            if peer.family == AF_INET6 {
                var address = sockaddr_in6()
                address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                address.sin6_family = sa_family_t(AF_INET6)
                address.sin6_port = localPort.bigEndian
                address.sin6_addr = in6addr_any
                bound = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
                }
            } else {
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = localPort.bigEndian
                address.sin_addr = in_addr(s_addr: INADDR_ANY)
                bound = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
            }
            guard bound == 0 else {
                throw errno == EADDRINUSE
                    ? TransportError.addressInUse(port: localPort)
                    : TransportError.other(detail: "bind: \(errnoText())")
            }
        }

        var destination = peer
        guard withUnsafePointer(to: &destination.storage, { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, destination.length) }
        }) == 0 else {
            // With SO_REUSEADDR the bind succeeds; a duplicate local-and-remote pair fails here.
            if errno == EADDRINUSE, let localPort = options.localPort {
                throw TransportError.addressInUse(port: localPort)
            }
            throw TransportError.unreachable(detail: "connect: \(errnoText())")
        }
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw TransportError.other(detail: "fcntl: \(errnoText())")
        }

        var storage = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let named = withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard named == 0 else { throw TransportError.other(detail: "getsockname: \(errnoText())") }
        let family = storage.ss_family
        let port: UInt16 = withUnsafePointer(to: &storage) { pointer in
            if family == sa_family_t(AF_INET6) {
                pointer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin6_port) }
            } else {
                pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin_port) }
            }
        }
        succeeded = true
        let asked = options.receiveBufferSize.map { "\($0)" } ?? String(localized: "the default", bundle: #bundle)
        let interface = pinned ?? "the default route"
        transportLog.notice("UDP \(port) \(Self.familyName(peer.family), privacy: .public) to \(Endpoint(host: peer.numericHost, port: options.remotePort), privacy: .private) on \(interface, privacy: .public): receive buffer \(granted) bytes, asked for \(asked, privacy: .public)")
        return UDPDatagramChannel(
            descriptor: descriptor, localPort: port, receiveBufferSize: Int(granted), pinnedInterface: pinned, addressFamily: peer.family
        )
    }

    /// `AF_INET` or `AF_INET6`, for the device console.
    static func familyName(_ family: Int32) -> String {
        switch family {
        case AF_INET: "AF_INET"
        case AF_INET6: "AF_INET6"
        default: "family \(family)"
        }
    }

    /// Limits `descriptor` to `name` (`IP_BOUND_IF` or `IPV6_BOUND_IF`). Returns the name when the
    /// pin is in place, or `nil` when none was asked for or the interface cannot be used.
    private static func pin(_ descriptor: Int32, to name: String?, family: Int32) -> String? {
        guard let name else { return nil }
        let index = if_nametoindex(name)
        guard index != 0 else {
            transportLog.error("UDP: \(name, privacy: .public) is not an interface; leaving the socket on the default route")
            return nil
        }
        var indexValue = UInt32(index)
        let result: Int32 = if family == AF_INET6 {
            setsockopt(descriptor, IPPROTO_IPV6, IPV6_BOUND_IF, &indexValue, socklen_t(MemoryLayout<UInt32>.size))
        } else {
            setsockopt(descriptor, IPPROTO_IP, IP_BOUND_IF, &indexValue, socklen_t(MemoryLayout<UInt32>.size))
        }
        guard result == 0 else {
            transportLog.error("UDP: pinning to \(name, privacy: .public) failed: \(errnoText(), privacy: .public)")
            return nil
        }
        return name
    }

    /// Whether a failed `recv` or `send` means the socket itself is gone, rather than trouble on
    /// the path. On a connected UDP socket, ICMP errors for earlier datagrams come back through
    /// later calls; one of them, spoofed or from a routing blip, must not end the session (the
    /// media watchdog decides when the path is dead). iOS reports `ENOTCONN` for a socket it
    /// reclaimed while the app was suspended; `EPIPE` follows a shutdown.
    static func meansSocketIsGone(_ code: Int32) -> Bool {
        [EBADF, ENOTSOCK, ENOTCONN, EPIPE, EINVAL].contains(code)
    }

    /// Counts an error the channel carries on through, logging the first of each kind and then
    /// each time its count doubles.
    private func survive(_ code: Int32, during operation: String) {
        let count = state.withLock { state in
            state.survivedErrors += 1
            state.errorsByCode[code, default: 0] += 1
            return state.errorsByCode[code, default: 0]
        }
        if count & (count - 1) == 0 {
            let interface = self.pinnedInterface ?? "the default route"
            transportLog.error("UDP \(self.localPort) on \(interface, privacy: .public): \(operation, privacy: .public) failed with \(String(cString: strerror(code)), privacy: .public) (\(count) so far); carrying on")
        }
    }

    public func start(
        onReceive: @escaping @Sendable (Datagram) -> Void,
        onClose: @escaping @Sendable (TransportError?) -> Void
    ) {
        let descriptor: Int32? = state.withLock { state in
            guard !state.isClosed, state.source == nil else { return nil }
            state.onClose = onClose
            return state.descriptor
        }
        guard let descriptor else {
            onClose(.closed)
            return
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in
            withUnsafeTemporaryAllocation(byteCount: 65_536, alignment: 16) { buffer in
                // Each error reported is a separate one; still, yield the queue after a run of them.
                var errorsInARow = 0
                while true {
                    let count = recv(descriptor, buffer.baseAddress, buffer.count, 0)
                    if count >= 0 {
                        errorsInARow = 0
                        if count > 0 {
                            self?.noteFirstDatagram(count)
                            onReceive(Datagram(payload: Data(bytes: buffer.baseAddress!, count: count), receivedAt: .now))
                        }
                        continue
                    }
                    let code = errno
                    if code == EAGAIN || code == EWOULDBLOCK {
                        return
                    } else if code == EINTR {
                        continue
                    } else if Self.meansSocketIsGone(code) {
                        self?.shutDown(error: .other(detail: "recv: \(String(cString: strerror(code)))"))
                        return
                    } else {
                        self?.survive(code, during: "recv")
                        errorsInARow += 1
                        if errorsInARow >= 16 { return }
                    }
                }
            }
        }
        source.setCancelHandler {
            Darwin.close(descriptor)
        }
        state.withLock { $0.source = source }
        source.resume()
    }

    private func noteFirstDatagram(_ count: Int) {
        let first = receivedOnce.withLock { received in
            if received { return false }
            received = true
            return true
        }
        guard first else { return }
        let interface = pinnedInterface ?? "the default route"
        transportLog.notice("UDP \(self.localPort) \(Self.familyName(self.addressFamily), privacy: .public) on \(interface, privacy: .public): first datagram, \(count) bytes")
    }

    public func send(_ payload: Data) {
        let descriptor: Int32? = state.withLock { $0.isClosed ? nil : $0.descriptor }
        guard let descriptor else { return }
        let sent = payload.withUnsafeBytes { bytes in
            Darwin.send(descriptor, bytes.baseAddress, bytes.count, 0)
        }
        guard sent < 0 else { return }
        let code = errno
        if Self.meansSocketIsGone(code) {
            shutDown(error: .other(detail: "send: \(String(cString: strerror(code)))"))
        } else if code != EAGAIN, code != EWOULDBLOCK {
            // A full send buffer drops the datagram, as UDP may.
            survive(code, during: "send")
        }
    }

    public func close() {
        shutDown(error: nil)
    }

    private func shutDown(error: TransportError?) {
        let (source, descriptor, onClose): ((any DispatchSourceRead)?, Int32?, (@Sendable (TransportError?) -> Void)?) = state.withLock { state in
            guard !state.isClosed else { return (nil, nil, nil) }
            state.isClosed = true
            defer {
                state.source = nil
                state.onClose = nil
            }
            return (state.source, state.descriptor, state.onClose)
        }
        if let source {
            // The cancel handler closes the descriptor once no event handler is running.
            source.cancel()
        } else if let descriptor {
            Darwin.close(descriptor)
        }
        if let onClose {
            queue.async { onClose(error) }
        }
    }
}

/// One peer address, either parsed from a numeric literal or copied out of a name lookup.
struct PeerAddress {
    var storage: sockaddr_storage
    var length: socklen_t
    var family: Int32

    init(_ address: sockaddr_in) {
        self.init(storage: Self.bytes(of: address), length: socklen_t(MemoryLayout<sockaddr_in>.size), family: AF_INET)
    }

    init(_ address: sockaddr_in6) {
        self.init(storage: Self.bytes(of: address), length: socklen_t(MemoryLayout<sockaddr_in6>.size), family: AF_INET6)
    }

    init(storage: sockaddr_storage, length: socklen_t, family: Int32) {
        self.storage = storage
        self.length = length
        self.family = family
    }

    /// The address in numbers, for a log line. The scope of a link-local address is not included.
    var numericHost: String {
        var copy = storage
        var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = withUnsafePointer(to: &copy) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getnameinfo($0, length, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) }
        }
        guard result == 0 else { return "?" }
        return text.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    private static func bytes<T>(of address: T) -> sockaddr_storage {
        var storage = sockaddr_storage()
        withUnsafeBytes(of: address) { source in
            withUnsafeMutableBytes(of: &storage) { $0.copyMemory(from: source) }
        }
        return storage
    }
}

private func errnoText() -> String {
    String(cString: strerror(errno))
}
