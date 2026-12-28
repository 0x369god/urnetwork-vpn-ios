import Foundation
import NetworkExtension
import SwiftUI

@MainActor
final class VPNManager: ObservableObject {
    enum State { case disconnected, connecting(String), connected, failed(String) }

    @Published var state: State = .disconnected
    @Published var exit = ExitInfo()
    @Published var balanceGiB: Double? = nil
    @Published var logLines: [String] = []
    @Published var slotBusy = false

    @AppStorage("country") var country = "de"
    @AppStorage("residentialOnly") var residentialOnly = true

    private var manager: NETunnelProviderManager?
    private var currentClientId = ""
    private var cancelled = false

    var isConnected: Bool { if case .connected = state { return true }; return false }
    var isBusy: Bool { if case .connecting = state { return true }; return false }
    var hasKey: Bool { (Keychain.load() ?? "").isEmpty == false }

    func log(_ msg: String) {
        let t = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        logLines.append("\(t) \(msg)")
        if logLines.count > 200 { logLines.removeFirst(logLines.count - 200) }
    }

    // MARK: - Tunnel manager setup

    private func loadManager() async throws -> NETunnelProviderManager {
        if let manager { return manager }
        let all = try await NETunnelProviderManager.loadAllFromPreferences()
        let m = all.first ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = "com.urnetwork.vpn.PacketTunnel"
        proto.serverAddress = "URnetwork"
        m.protocolConfiguration = proto
        m.localizedDescription = "URnetwork VPN"
        m.isEnabled = true
        try await m.saveToPreferences()
        try await m.loadFromPreferences()
        manager = m
        return m
    }

    private func startTunnel(proxyURL: String) async throws {
        let m = try await loadManager()
        let proto = m.protocolConfiguration as! NETunnelProviderProtocol
        proto.providerConfiguration = ["httpsProxyURL": proxyURL]
        m.protocolConfiguration = proto
        try await m.saveToPreferences()
        try await m.loadFromPreferences()
        try m.connection.startVPNTunnel()
        // Wait until connected (or failed/timeout).
        for _ in 0..<60 {
            if cancelled { throw APIError.other("Cancelled") }
            switch m.connection.status {
            case .connected: return
            case .disconnected, .invalid:
                throw APIError.other("Tunnel failed to start. If iOS refused the VPN permission, screenshot the error — see README (entitlement limit).")
            default: try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        throw APIError.other("Tunnel start timed out.")
    }

    func disconnect() async {
        cancelled = true
        manager?.connection.stopVPNTunnel()
        if let key = Keychain.load(), !currentClientId.isEmpty {
            await APIClient(key: key).removeProxy(clientId: currentClientId)
            log("Hosted proxy removed, slot freed.")
        }
        currentClientId = ""
        exit = ExitInfo()
        state = .disconnected
    }

    // MARK: - Connect flow (strict residential, like Android v1.7)

    func connect(forceTakeover: Bool = false) async {
        guard let key = Keychain.load(), !key.isEmpty else {
            state = .failed("Save your API key in Settings first."); return
        }
        cancelled = false
        slotBusy = false
        let api = APIClient(key: key)
        do {
            state = .connecting("Checking account balance…")
            balanceGiB = try await api.balanceGiB()
            log(String(format: "Free plan, balance %.2f GiB", balanceGiB ?? 0))
            if forceTakeover {
                let n = try await api.removeAllProxies()
                log("Force takeover: removed \(n) existing proxy client(s).")
            }
            let maxTries = residentialOnly ? 15 : 1
            for attempt in 1...maxTries {
                if cancelled { state = .disconnected; return }
                state = .connecting(residentialOnly
                    ? "Finding residential exit (\(attempt)/\(maxTries))…"
                    : "Creating exit…")
                let proxy = try await api.createProxy(
                    countryCode: country.isEmpty ? nil : country, locationId: nil)
                currentClientId = proxy.clientId
                log("Hosted proxy created (attempt \(attempt)).")
                do {
                    try await startTunnel(proxyURL: proxy.httpsProxyURL)
                } catch {
                    await api.removeProxy(clientId: proxy.clientId)
                    throw error
                }
                // Exit check through the tunnel.
                var info: ExitInfo? = nil
                for _ in 0..<8 {
                    if let e = try? await ExitCheck.fetch() { info = e; break }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
                guard let info else {
                    manager?.connection.stopVPNTunnel()
                    await api.removeProxy(clientId: proxy.clientId)
                    if attempt == maxTries { throw APIError.other("Exit check failed after \(maxTries) tries.") }
                    continue
                }
                exit = info
                log("Exit \(info.ip) · \(info.placeLine) · \(info.isp) · \(info.kindLabel)")
                if residentialOnly && info.residential != true {
                    log("Rejected (\(info.kindLabel)); trying another exit…")
                    manager?.connection.stopVPNTunnel()
                    await api.removeProxy(clientId: proxy.clientId)
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    continue
                }
                state = .connected
                log("Connected. All traffic via tunnel.")
                return
            }
            state = .failed("No residential exit found in \(maxTries) tries. Try again or another country.")
        } catch let e as APIError {
            if case .slotBusy = e { slotBusy = true }
            state = .failed(e.localizedDescription)
            log("Failed: \(e.localizedDescription)")
        } catch {
            state = .failed(error.localizedDescription)
            log("Failed: \(error.localizedDescription)")
        }
    }

    func newIP() async {
        await disconnect()
        await connect()
    }

    func recheck() async {
        if let e = try? await ExitCheck.fetch() {
            exit = e
            log("Re-check: \(e.ip) · \(e.placeLine) · \(e.isp) · \(e.kindLabel)")
        } else {
            log("Re-check failed.")
        }
    }
}
