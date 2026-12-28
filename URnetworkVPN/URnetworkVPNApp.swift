import SwiftUI

@main
struct URnetworkVPNApp: App {
    @StateObject private var vpn = VPNManager()
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(vpn) }
    }
}
