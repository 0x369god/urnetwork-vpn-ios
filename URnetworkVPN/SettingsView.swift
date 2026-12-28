import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var vpn: VPNManager
    @Environment(\.dismiss) var dismiss
    @State private var keyField = ""
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Form {
                Section("API key") {
                    SecureField("urn_…", text: $keyField)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Save key") {
                        Keychain.save(keyField.trimmingCharacters(in: .whitespacesAndNewlines))
                        saved = true
                        vpn.log("API key saved to Keychain.")
                    }
                    if Keychain.load() != nil {
                        Button("Clear key", role: .destructive) {
                            Keychain.delete(); keyField = ""; saved = false
                        }
                    }
                    if saved { Text("Saved ✓").foregroundColor(.green) }
                    Text("Create a key at ur.io/app/account/api-keys. It stays in the iOS Keychain, never in the app files.")
                        .font(.caption).foregroundColor(.gray)
                }

                Section("Connection") {
                    Toggle("Residential only (strict)", isOn: $vpn.residentialOnly)
                    Text("Datacenter exits are rejected and recreated automatically, up to 15 tries.")
                        .font(.caption).foregroundColor(.gray)
                }

                Section("Timezone") {
                    Text("iOS does not let apps change the system timezone. Exit timezone is shown on the main screen; to match it, set Settings → General → Date & Time → Time Zone manually while connected.")
                        .font(.caption).foregroundColor(.gray)
                    LabeledContent("Device", value: TimeZone.current.identifier)
                    LabeledContent("Exit", value: vpn.exit.timezoneId.isEmpty ? "—" : vpn.exit.timezoneId)
                }

                Section("Log") {
                    ForEach(Array(vpn.logLines.suffix(30).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption2.monospaced())
                    }
                    Button("Copy log") {
                        UIPasteboard.general.string = vpn.logLines.joined(separator: "\n")
                    }
                }

                Section("About") {
                    Text("URnetwork VPN 1.0")
                    Text("ساخته‌شده توسط یونی")
                    Link("@mryoun", destination: URL(string: "https://t.me/mryoun")!)
                    Text("Free hosted-proxy grace ends 2027-01-25; after that UR Pro is required. UDP does not pass (TCP-only proxy; DNS handled).")
                        .font(.caption).foregroundColor(.gray)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { keyField = Keychain.load() ?? "" }
        }
        .preferredColorScheme(.dark)
    }
}
