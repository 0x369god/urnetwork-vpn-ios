import SwiftUI

struct ContentView: View {
    @EnvironmentObject var vpn: VPNManager
    @State private var showSettings = false

    private let gold = Color(red: 0.98, green: 0.80, blue: 0.08)
    private let green = Color(red: 0.29, green: 0.87, blue: 0.50)
    private let bg = Color(red: 0.04, green: 0.05, blue: 0.07)
    private let card = Color(red: 0.08, green: 0.10, blue: 0.14)

    private var ringColor: Color {
        switch vpn.state {
        case .connected: return green
        case .connecting: return .gray
        default: return gold
        }
    }
    private var statusText: String {
        switch vpn.state {
        case .disconnected: return "● Disconnected"
        case .connecting(let s): return "● \(s)"
        case .connected: return "● Connected"
        case .failed: return "● Failed"
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.07, blue: 0.09), bg],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            ScrollView {
                VStack(spacing: 18) {
                    HStack {
                        Spacer()
                        Button { showSettings = true } label: {
                            Image(systemName: "gearshape.fill")
                                .foregroundColor(.gray)
                                .padding(10)
                                .background(card).cornerRadius(12)
                        }
                    }
                    Text("URNETWORK").font(.headline).kerning(6).foregroundColor(gold)
                    Text("Residential VPN").font(.largeTitle.bold()).foregroundColor(.white)
                    Text("Private exit, anywhere").foregroundColor(.gray)

                    Text(statusText)
                        .font(.subheadline.bold())
                        .foregroundColor(vpn.isConnected ? green : (vpn.isBusy ? gold : .red))
                        .padding(.horizontal, 16).padding(.vertical, 7)
                        .background(card).clipShape(Capsule())

                    Button {
                        Task {
                            if vpn.isConnected || vpn.isBusy { await vpn.disconnect() }
                            else { await vpn.connect() }
                        }
                    } label: {
                        VStack(spacing: 10) {
                            Image(systemName: "power")
                                .font(.system(size: 54, weight: .semibold))
                            Text(vpn.isConnected ? "DISCONNECT" : (vpn.isBusy ? "CANCEL" : "CONNECT"))
                                .font(.caption.bold()).kerning(3)
                        }
                        .foregroundColor(ringColor)
                        .frame(width: 180, height: 180)
                        .background(Circle().fill(card))
                        .overlay(Circle().stroke(ringColor, lineWidth: 2))
                        .shadow(color: ringColor.opacity(0.35), radius: 24)
                    }

                    VStack(spacing: 4) {
                        Text(vpn.exit.ip).font(.title2.bold()).foregroundColor(.white)
                        if !vpn.exit.placeLine.isEmpty {
                            Text("\(vpn.exit.placeLine) · \(vpn.exit.isp) · \(vpn.exit.kindLabel)")
                                .font(.footnote).foregroundColor(.gray)
                                .multilineTextAlignment(.center)
                        } else {
                            Text("Tap connect to get a residential exit")
                                .font(.footnote).foregroundColor(.gray)
                        }
                        if !vpn.exit.timezoneId.isEmpty {
                            Text("Exit timezone: \(vpn.exit.timezoneId) · Device: \(TimeZone.current.identifier)")
                                .font(.caption2).foregroundColor(.gray)
                        }
                        Text(vpn.hasKey ? "🔑 API key saved" : "⚠ No API key — open Settings")
                            .font(.caption).foregroundColor(vpn.hasKey ? green : gold)
                    }

                    if case .failed(let msg) = vpn.state {
                        VStack(spacing: 10) {
                            Text(msg).font(.footnote).foregroundColor(.red)
                                .multilineTextAlignment(.center)
                            if vpn.slotBusy {
                                Button("Force takeover") { Task { await vpn.connect(forceTakeover: true) } }
                                    .font(.footnote.bold()).foregroundColor(.black)
                                    .padding(.horizontal, 16).padding(.vertical, 9)
                                    .background(gold).cornerRadius(10)
                            }
                        }
                        .padding(14).background(card).cornerRadius(14)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("EXIT COUNTRY").font(.caption.bold()).kerning(2).foregroundColor(.gray)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                            ForEach(Countries.all, id: \.label) { c in
                                Button(c.label) { vpn.country = c.code }
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                                    .foregroundColor(vpn.country == c.code ? .black : .white)
                                    .background(vpn.country == c.code ? gold : card)
                                    .cornerRadius(12)
                                    .disabled(vpn.isConnected || vpn.isBusy)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        stat(vpn.balanceGiB.map { String(format: "%.2f GiB", $0) } ?? "—", "Left today")
                        stat(vpn.exit.kindLabel, "Exit type")
                        stat("Free", "Plan")
                    }

                    if vpn.isConnected {
                        HStack(spacing: 10) {
                            Button("Re-check exit") { Task { await vpn.recheck() } }
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(card).foregroundColor(.white).cornerRadius(12)
                            Button("New IP") { Task { await vpn.newIP() } }
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(card).foregroundColor(.white).cornerRadius(12)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(vpn.logLines.suffix(8).enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption2.monospaced()).foregroundColor(.gray)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).background(card).cornerRadius(14)
                }
                .padding(24)
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(vpn) }
        .preferredColorScheme(.dark)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.subheadline.bold()).foregroundColor(.white)
            Text(label).font(.caption2).foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 13)
        .background(card).cornerRadius(14)
    }
}
