import Foundation

/// URnetwork API client — same endpoints/format as the Android/Windows apps.
enum APIError: LocalizedError {
    case badKey, slotBusy, plan, network(String), other(String)
    var errorDescription: String? {
        switch self {
        case .badKey: return "API key refused. Check the key in Settings or create a new one at ur.io/app/account/api-keys."
        case .slotBusy: return "Free slot is busy: another device is using the only hosted proxy. Disconnect it, or tap Force takeover."
        case .plan: return "Account needs a plan or top-up (HTTP 402)."
        case .network(let m): return "Cannot reach api.bringyour.com: \(m)"
        case .other(let m): return m
        }
    }
}

struct ProxyInfo {
    let clientId: String
    let httpsProxyURL: String
}

struct APIClient {
    static let base = URL(string: "https://api.bringyour.com")!
    let key: String

    private func call(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        var req = URLRequest(url: Self.base.appendingPathComponent(path))
        req.httpMethod = method
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("urnetwork-vpn-ios/1.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 60
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch { throw APIError.network(error.localizedDescription) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw APIError.badKey }
        if code == 402 { throw APIError.plan }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.other("Bad API answer (HTTP \(code))")
        }
        return obj
    }

    func balanceGiB() async throws -> Double {
        let res = try await call("GET", "/subscription/balance")
        let bytes = (res["balance_byte_count"] as? NSNumber)?.doubleValue ?? 0
        return bytes / 1_073_741_824.0
    }

    func createProxy(countryCode: String?, locationId: String?) async throws -> ProxyInfo {
        let state: [String: Any]
        if let locationId, !locationId.isEmpty {
            state = ["location": ["connect_location_id": ["location_id": locationId]]]
        } else if let countryCode, !countryCode.isEmpty {
            state = ["country_code": countryCode]
        } else {
            state = ["location": ["connect_location_id": ["best_available": true]]]
        }
        let body: [String: Any] = [
            "description": "urnetwork-vpn",
            "device_spec": "urnetwork-vpn-ios/1.0",
            "proxy_config": ["initial_device_state": state],
        ]
        let res = try await call("POST", "/network/auth-client", body: body)
        if let err = res["error"] as? [String: Any] {
            if (err["upgrade_required"] as? Bool) == true || (err["client_limit_exceeded"] as? Bool) == true {
                throw APIError.slotBusy
            }
            throw APIError.other((err["message"] as? String) ?? "The API refused the proxy.")
        }
        guard let p = res["proxy_config_result"] as? [String: Any],
              let url = p["https_proxy_url"] as? String, !url.isEmpty else {
            throw APIError.other("The API created no proxy.")
        }
        let clientId = (p["client_id"] as? String) ?? (res["client_id"] as? String) ?? ""
        return ProxyInfo(clientId: clientId, httpsProxyURL: url)
    }

    func removeProxy(clientId: String) async {
        guard !clientId.isEmpty else { return }
        _ = try? await call("POST", "/network/remove-client", body: ["client_id": clientId])
    }

    /// Force takeover of the single free slot. Returns removed count.
    func removeAllProxies() async throws -> Int {
        let res = try await call("GET", "/network/proxies")
        var n = 0
        for c in (res["clients"] as? [[String: Any]]) ?? [] {
            if let id = c["client_id"] as? String, !id.isEmpty {
                await removeProxy(clientId: id); n += 1
            }
        }
        return n
    }
}
