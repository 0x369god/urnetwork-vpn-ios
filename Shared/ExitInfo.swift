import Foundation

struct ExitInfo: Equatable {
    var ip = "—"
    var city = ""
    var region = ""
    var country = ""
    var isp = ""
    var residential: Bool? = nil
    var timezoneId = ""

    var placeLine: String {
        [city, region, country].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    var kindLabel: String {
        switch residential {
        case true: return "Residential"
        case false: return "Datacenter"
        case nil: return "Unverified"
        }
    }
}

/// Exit check through the active tunnel (URLSession traffic goes via VPN
/// once the tunnel is up). ipwho.is free HTTPS, same source as Android.
enum ExitCheck {
    static func fetch() async throws -> ExitInfo {
        let url = URL(string: "https://ipwho.is/?fields=success,ip,country,region,city,connection,timezone")!
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (o["success"] as? Bool) != false else {
            throw APIError.other("Exit check failed")
        }
        var e = ExitInfo()
        e.ip = (o["ip"] as? String) ?? "—"
        e.city = (o["city"] as? String) ?? ""
        e.region = (o["region"] as? String) ?? ""
        e.country = (o["country"] as? String) ?? ""
        if let conn = o["connection"] as? [String: Any] {
            e.isp = (conn["isp"] as? String) ?? (conn["org"] as? String) ?? ""
            if let type = conn["type"] as? String {
                e.residential = type.lowercased() != "hosting"
            }
        }
        if let tz = o["timezone"] as? [String: Any] {
            e.timezoneId = (tz["id"] as? String) ?? ""
        }
        return e
    }
}

enum Countries {
    static let all: [(code: String, label: String, tz: String)] = [
        ("us", "US", "America/New_York"), ("de", "DE", "Europe/Berlin"),
        ("gb", "GB", "Europe/London"), ("fr", "FR", "Europe/Paris"),
        ("nl", "NL", "Europe/Amsterdam"), ("ca", "CA", "America/Toronto"),
        ("jp", "JP", "Asia/Tokyo"), ("au", "AU", "Australia/Sydney"),
        ("", "AUTO", ""),
    ]
}
