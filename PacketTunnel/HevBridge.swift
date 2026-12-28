import Foundation
import NetworkExtension

/// Bridge to hev-socks5-tunnel (tun2socks) iOS framework.
///
/// The official project builds `HevSocks5Tunnel.xcframework` on a Mac via
/// `./build-apple.sh` (github.com/heiher/hev-socks5-tunnel). The GitHub
/// Actions workflow in this repo does that automatically and links it
/// weakly, so the project also compiles without it — in that case start()
/// fails with a clear error instead of faking a working tunnel.
enum HevBridge {
    static func start(packetFlow: NEPacketTunnelFlow, socksPort: UInt16,
                      completion: @escaping (Error?) -> Void) {
        #if canImport(HevSocks5Tunnel)
        let config = """
        tunnel:
          name: utun
          mtu: 8500
          ipv4: 198.18.0.1
        socks5:
          port: \(socksPort)
          address: 127.0.0.1
          udp: 'tcp'
        mapdns:
          address: 198.18.0.2
          port: 53
          network: 100.64.0.0
          netmask: 255.192.0.0
          cache-size: 10000
        misc:
          task-stack-size: 24576
          tcp-buffer-size: 4096
          max-session-count: 512
          log-level: warn
        """
        let dir = FileManager.default.temporaryDirectory
        let path = dir.appendingPathComponent("hev.yaml").path
        do { try config.write(toFile: path, atomically: true, encoding: .utf8) }
        catch { completion(error); return }

        // iOS does not expose the utun fd publicly; this KVC path is the
        // long-standing approach used by Tun2SocksKit and similar apps.
        guard let fd = packetFlow.value(forKeyPath: "socket.fileDescriptor") as? Int32 else {
            completion(NSError(domain: "URnetwork", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Could not obtain tunnel file descriptor"]))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let rc = hev_socks5_tunnel_main_from_file(path, fd)
            if rc != 0 {
                completion(NSError(domain: "URnetwork", code: Int(rc), userInfo: [
                    NSLocalizedDescriptionKey: "hev-socks5-tunnel exited with code \(rc)"]))
            }
        }
        // hev runs its own loop; report success once started.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { completion(nil) }
        #else
        completion(NSError(domain: "URnetwork", code: 3, userInfo: [
            NSLocalizedDescriptionKey:
                "HevSocks5Tunnel.xcframework is not linked in this build. " +
                "Build via the GitHub Actions workflow or scripts/fetch-hev.sh on a Mac."]))
        #endif
    }

    static func stop() {
        #if canImport(HevSocks5Tunnel)
        hev_socks5_tunnel_quit()
        #endif
    }
}

#if canImport(HevSocks5Tunnel)
import HevSocks5Tunnel
#endif
