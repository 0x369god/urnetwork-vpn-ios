import Foundation
import Network

/// Parsed https://<token>.bringyour.com:port proxy URL.
/// Endpoint IP is resolved and pinned BEFORE the tunnel routes apply,
/// so DNS inside the tunnel can never loop the relay into itself
/// (the exact bug fixed on Windows/Android).
struct ProxyEndpoint {
    let host: String
    let port: UInt16
    /// All endpoint IPv4s resolved and pinned before tunnel routes apply.
    /// Anti-censorship ladder (client-side only): if one endpoint IP is
    /// blocked/unreachable, the relay tries the next pinned IP. The
    /// endpoint hostname:port is fixed by the API, so no alternate port
    /// or protocol can be invented here.
    let pinnedIPs: [String]
    var pinnedIP: String? { pinnedIPs.first }

    init?(urlString: String) {
        guard let url = URL(string: urlString), let host = url.host else { return nil }
        self.host = host
        self.port = UInt16(url.port ?? 443)
        self.pinnedIPs = Self.resolveIPv4s(host)
    }

    static func resolveIPv4s(_ host: String) -> [String] {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM,
                             ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil,
                             ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(res) }
        var out: [String] = []
        var node: UnsafeMutablePointer<addrinfo>? = first
        while let cur = node {
            var addr = cur.pointee.ai_addr.pointee
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            let sa = withUnsafePointer(to: &addr) {
                UnsafeRawPointer($0).assumingMemoryBound(to: sockaddr_in.self)
            }
            var inAddr = sa.pointee.sin_addr
            if inet_ntop(AF_INET, &inAddr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                let ip = String(cString: buf)
                // Never pin hev mapdns fake (100.64.0.0/10) or TUN
                // (198.18.0.0/15) addresses.
                let parts = ip.split(separator: ".").compactMap { Int($0) }
                let fake = parts.count == 4
                    && ((parts[0] == 100 && (parts[1] & 0xc0) == 0x40)
                        || (parts[0] == 198 && (parts[1] & 0xfe) == 0x12))
                if !fake && !out.contains(ip) { out.append(ip) }
            }
            node = cur.pointee.ai_next
        }
        return out
    }
}

/// Minimal SOCKS5 server on 127.0.0.1:10808. Each CONNECT opens a TLS
/// connection to the pinned proxy endpoint (SNI = real hostname) and
/// issues HTTP CONNECT, then pipes bytes both ways.
final class SocksRelay {
    static let port: UInt16 = 10808
    private let endpoint: ProxyEndpoint
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "socks-relay")

    init(endpoint: ProxyEndpoint) { self.endpoint = endpoint }

    func start(completion: @escaping (Result<Void, Error>) -> Void) {
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(
                host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
            let listener = try NWListener(using: params)
            self.listener = listener
            listener.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: completion(.success(()))
                case .failed(let e): completion(.failure(e))
                default: break
                }
            }
            listener.start(queue: queue)
        } catch {
            completion(.failure(error))
        }
    }

    func stop() { listener?.cancel(); listener = nil }

    // MARK: - SOCKS5 handshake

    private func handle(_ client: NWConnection) {
        client.start(queue: queue)
        readExact(client, 2) { [weak self] head in
            guard let self, let head, head[0] == 0x05 else { client.cancel(); return }
            let nMethods = Int(head[1])
            self.readExact(client, nMethods) { _ in
                client.send(content: Data([0x05, 0x00]), completion: .contentProcessed { _ in })
                self.readExact(client, 4) { req in
                    guard let req, req[1] == 0x01 else { // CONNECT only
                        self.reply(client, code: 0x07); return
                    }
                    self.readAddress(client, atyp: req[3]) { target in
                        guard let (host, port) = target else {
                            self.reply(client, code: 0x08); return
                        }
                        self.connectUpstream(client: client, host: host, port: port)
                    }
                }
            }
        }
    }

    private func readAddress(_ c: NWConnection, atyp: UInt8,
                             done: @escaping ((String, UInt16)?) -> Void) {
        switch atyp {
        case 0x01: // IPv4
            readExact(c, 6) { d in
                guard let d else { done(nil); return }
                let ip = d[0..<4].map(String.init).joined(separator: ".")
                done((ip, UInt16(d[4]) << 8 | UInt16(d[5])))
            }
        case 0x03: // domain
            readExact(c, 1) { len in
                guard let len else { done(nil); return }
                self.readExact(c, Int(len[0]) + 2) { d in
                    guard let d else { done(nil); return }
                    let host = String(bytes: d.dropLast(2), encoding: .utf8) ?? ""
                    done((host, UInt16(d[d.count - 2]) << 8 | UInt16(d[d.count - 1])))
                }
            }
        case 0x04: // IPv6 — not forwarded (TCP proxy is IPv4); refuse cleanly
            readExact(c, 18) { _ in done(nil) }
        default:
            done(nil)
        }
    }

    private func reply(_ c: NWConnection, code: UInt8) {
        c.send(content: Data([0x05, code, 0x00, 0x01, 0, 0, 0, 0, 0, 0]),
               completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: - Upstream TLS CONNECT

    private func connectUpstream(client: NWConnection, host: String, port: UInt16,
                                 ipIndex: Int = 0) {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, endpoint.host)
        let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        let targetHost = ipIndex < endpoint.pinnedIPs.count
            ? endpoint.pinnedIPs[ipIndex] : endpoint.host
        let upstream = NWConnection(
            host: NWEndpoint.Host(targetHost),
            port: NWEndpoint.Port(rawValue: endpoint.port)!,
            using: params)
        upstream.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let req = "CONNECT \(host):\(port) HTTP/1.1\r\nHost: \(host):\(port)\r\nProxy-Connection: Keep-Alive\r\n\r\n"
                upstream.send(content: Data(req.utf8), completion: .contentProcessed { _ in
                    self.readHTTPHead(upstream) { ok in
                        if ok {
                            client.send(content: Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]),
                                        completion: .contentProcessed { _ in })
                            self.pipe(client, upstream)
                            self.pipe(upstream, client)
                        } else {
                            self.reply(client, code: 0x05)
                            upstream.cancel()
                        }
                    }
                })
            case .failed:
                // Anti-censorship: try the next pinned endpoint IP
                // before giving up on this connection.
                if ipIndex + 1 < self.endpoint.pinnedIPs.count {
                    self.connectUpstream(client: client, host: host,
                                         port: port, ipIndex: ipIndex + 1)
                } else {
                    self.reply(client, code: 0x05)
                }
            case .cancelled:
                break
            default: break
            }
        }
        upstream.start(queue: queue)
    }

    private func readHTTPHead(_ c: NWConnection, done: @escaping (Bool) -> Void) {
        var buf = Data()
        func step() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
                if let data { buf.append(data) }
                if let range = buf.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(bytes: buf[..<range.lowerBound], encoding: .utf8) ?? ""
                    // NOTE: bytes after the head would need replay into the pipe;
                    // the proxy sends none before the client speaks, in practice.
                    done(head.contains(" 200"))
                    return
                }
                if isComplete || error != nil || buf.count > 16384 { done(false); return }
                step()
            }
        }
        step()
    }

    private func pipe(_ from: NWConnection, _ to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            if let data, !data.isEmpty {
                to.send(content: data, completion: .contentProcessed { _ in })
            }
            if isComplete || error != nil {
                from.cancel(); to.cancel(); return
            }
            self?.pipe(from, to)
        }
    }

    private func readExact(_ c: NWConnection, _ n: Int, done: @escaping (Data?) -> Void) {
        var buf = Data()
        func step() {
            if buf.count >= n { done(Data(buf.prefix(n))); return }
            c.receive(minimumIncompleteLength: 1, maximumLength: n - buf.count) { data, _, isComplete, error in
                if let data { buf.append(data) }
                if buf.count >= n { done(Data(buf.prefix(n))); return }
                if isComplete || error != nil { done(nil); return }
                step()
            }
        }
        step()
    }
}
