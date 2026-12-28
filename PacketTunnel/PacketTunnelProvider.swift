import NetworkExtension
import os.log

/// Packet tunnel: local SOCKS5 relay (TLS CONNECT to the URnetwork hosted
/// proxy) + hev-socks5-tunnel forwarding TUN packets into that relay —
/// same architecture as Android/Windows.
///
/// HONEST BOUNDARY: packet forwarding needs HevSocks5Tunnel.xcframework
/// (built by scripts/fetch-hev.sh on a Mac, or by the GitHub workflow).
/// Without it the extension starts the relay, then fails with a clear
/// error instead of pretending traffic flows.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var relay: SocksRelay?
    private let log = OSLog(subsystem: "com.urnetwork.vpn", category: "tunnel")

    override func startTunnel(options: [String: NSObject]?,
                              completionHandler: @escaping (Error?) -> Void) {
        guard let proto = protocolConfiguration as? NETunnelProviderProtocol,
              let proxyURL = proto.providerConfiguration?["httpsProxyURL"] as? String,
              let endpoint = ProxyEndpoint(urlString: proxyURL) else {
            completionHandler(NSError(domain: "URnetwork", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Missing proxy endpoint"]))
            return
        }

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "198.18.0.1")
        let ipv4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.255.255.0"])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        // Keep the proxy endpoint itself out of the tunnel (loop protection).
        if !endpoint.pinnedIPs.isEmpty {
            ipv4.excludedRoutes = endpoint.pinnedIPs.map {
                NEIPv4Route(destinationAddress: $0, subnetMask: "255.255.255.255")
            }
        }
        settings.ipv4Settings = ipv4
        settings.dnsSettings = NEDNSSettings(servers: ["198.18.0.2"])
        settings.mtu = 8500

        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self else { return }
            if let error { completionHandler(error); return }
            let relay = SocksRelay(endpoint: endpoint)
            self.relay = relay
            relay.start { result in
                switch result {
                case .failure(let e):
                    completionHandler(e)
                case .success:
                    HevBridge.start(packetFlow: self.packetFlow,
                                    socksPort: SocksRelay.port) { hevError in
                        if let hevError {
                            os_log("hev unavailable: %{public}@", log: self.log, type: .error,
                                   hevError.localizedDescription)
                            completionHandler(hevError)
                        } else {
                            completionHandler(nil)
                        }
                    }
                }
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason,
                             completionHandler: @escaping () -> Void) {
        HevBridge.stop()
        relay?.stop()
        relay = nil
        completionHandler()
    }
}
