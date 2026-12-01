import AppKit
import SwiftUI

@MainActor
struct DiskStationPanel: View {
    @Bindable var connection: DiskStationConnection

    @AppStorage("dsmServer") private var server = ""
    @AppStorage("dsmAccount") private var account = ""
    @AppStorage("diskStationMAC") private var macAddress = ""
    @AppStorage("wakeBroadcast") private var broadcastAddress = "255.255.255.255"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Synology Wake", systemImage: "externaldrive")
                .font(.headline)

            GroupBox("Wake on LAN") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("MAC address", text: $macAddress, prompt: Text("AA:BB:CC:DD:EE:FF"))
                    TextField("Broadcast IPv4", text: $broadcastAddress)
                    Button("Wake DiskStation", systemImage: "bolt.fill") {
                        connection.wake(macAddress: macAddress, broadcastAddress: broadcastAddress)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(macAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let status = connection.wakeStatus {
                        Text(status).font(.caption).foregroundStyle(.secondary)
                    }
                    if let error = connection.wakeError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
                .padding(.vertical, 4)
            }

            GroupBox("DSM account") {
                VStack(alignment: .leading, spacing: 8) {
                    if connection.isSignedIn {
                        Label("Signed in as \(account)", systemImage: "checkmark.circle")
                        Button("Sign Out") {
                            Task { await connection.signOut() }
                        }
                        .disabled(connection.isBusy)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Server", text: $server, prompt: Text("https://nas.example.net:5001"))
                            TextField("Account", text: $account)
                            SecureField("Password", text: $connection.password)
                            SecureField("One-time code (optional)", text: $connection.code)
                            Button("Sign In", action: signIn)
                                .disabled(!canSignIn)
                        }
                        .onSubmit(signIn)
                        .disabled(connection.isBusy)
                    }
                    if connection.isBusy {
                        ProgressView().controlSize(.small).accessibilityLabel("Contacting DSM")
                    }
                    if let error = connection.accountError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
                .padding(.vertical, 4)
            }

            HStack {
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(14)
        .frame(width: 340)
    }

    private var canSignIn: Bool {
        !connection.isBusy
            && !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !connection.password.isEmpty
    }

    private func signIn() {
        guard canSignIn else { return }
        Task { await connection.signIn(server: server, account: account) }
    }
}
