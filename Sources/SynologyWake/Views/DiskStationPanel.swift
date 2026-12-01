import AppKit
import DiskStationCore
import SwiftUI

@MainActor
struct DiskStationPanel: View {
    static let width: CGFloat = 392

    private enum LocalNetworkAccess {
        case checking, available, unavailable
    }

    private struct AddressLookup: Equatable {
        let url: URL
        let attempt: Int
    }

    @Bindable var connection: DiskStationConnection

    @AppStorage("dsmServer") private var server = ""
    @AppStorage("dsmAccount") private var account = ""
    @AppStorage("diskStationMAC") private var macAddress = ""
    @AppStorage("wakeBroadcast") private var broadcastAddress = "255.255.255.255"
    @FocusState private var serverFocused: Bool
    @State private var localNetworkAccess = LocalNetworkAccess.checking
    @State private var accessCheck = 0
    @State private var onlineServer: URL?
    @State private var verifiedIPServer: URL?
    @State private var failedIPServer: URL?
    @State private var lookupAttempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if connection.isSignedIn {
                downloadControls
                if let error = connection.accountError {
                    feedback(error)
                }
            } else if localNetworkAccess == .available {
                diskStationControls
            } else {
                localNetworkControls
            }

            HStack {
                Spacer()
                Button("Quit", systemImage: "power") { NSApplication.shared.terminate(nil) }
                    .font(.caption)
                    .buttonStyle(.borderless)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(16)
        .frame(width: Self.width)
        .task(id: accessCheck) {
            await checkLocalNetworkAccess()
        }
        .task(id: statusServer) { [statusServer] in
            await monitorStatus(at: statusServer)
        }
        .task(id: addressLookup) { [addressLookup] in
            await discoverServer(addressLookup)
        }
        .task(id: login) { [login] in
            await connection.loadSavedPassword(for: login)
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            Image(systemName: "externaldrive.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.blue)
                .frame(width: 36, height: 36)
                .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            Text("Synology Wake")
                .font(.system(size: 17, weight: .semibold))
            Spacer(minLength: 0)
            if isOnline {
                statusPill("Online", symbol: "circle.fill", color: .green)
            }
            if connection.isSignedIn {
                Menu {
                    Button("Sign Out") {
                        Task { await connection.signOut() }
                    }
                    .disabled(connection.isBusy || connection.downloads.isWorking)
                } label: {
                    statusPill("Signed in", symbol: "checkmark.circle.fill", color: .blue)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
    }

    private var downloadControls: some View {
        @Bindable var downloads = connection.downloads
        return card("Download Station", symbol: "arrow.down.circle") {
            HStack {
                TextField("Download link", text: $downloads.link, prompt: Text("Paste a download link"))
                    .onSubmit { Task { await downloads.submit() } }
                Button("Send") { Task { await downloads.submit() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!downloads.canSubmit || connection.isBusy)
            }
            if downloads.showDestination {
                field("Destination folder") {
                    TextField("Destination folder", text: $downloads.destination, prompt: Text("SharedFolder or SharedFolder/Subfolder"))
                        .onSubmit { Task { await downloads.submit() } }
                }
            }
            if downloads.requiresCode {
                HStack {
                    SecureField("Download Station one-time code", text: $downloads.code)
                    if downloads.link.isEmpty {
                        Button("Reconnect") { Task { await downloads.reconnect() } }
                            .disabled(downloads.code.isEmpty || downloads.isWorking)
                    }
                }
            }
            if let status = downloads.status {
                Label(status, systemImage: "arrow.down.circle")
                    .font(.caption.weight(.medium))
            }
            if let error = downloads.error { feedback(error) }
        }
    }

    private func statusPill(_ title: LocalizedStringKey, symbol: String, color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .imageScale(.small)
                .foregroundStyle(color)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.14), in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }

    private func card<Content: View>(
        _ title: LocalizedStringKey,
        symbol: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(.primary.opacity(0.09))
                .allowsHitTesting(false)
        }
    }

    private func field<Content: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var localNetworkControls: some View {
        card("Local Network Access", symbol: "network") {
            if localNetworkAccess == .checking {
                ProgressView("Checking local network access…")
                    .controlSize(.small)
            } else {
                Text("Allow Synology Wake in the macOS prompt. If you previously declined, go to System Settings → Privacy & Security → Local Network.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("If access is already allowed, check your Wi-Fi or Ethernet connection.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Check Again") { accessCheck += 1 }
            }
        }
    }

    @ViewBuilder
    private var diskStationControls: some View {
        card("Wake on LAN", symbol: "bolt") {
            HStack(alignment: .top, spacing: 10) {
                field("MAC address") {
                    TextField("MAC address", text: $macAddress, prompt: Text("AA:BB:CC:DD:EE:FF"))
                        .font(.system(.callout, design: .monospaced))
                }
                field("Broadcast IPv4") {
                    TextField("Broadcast IPv4", text: $broadcastAddress)
                        .font(.system(.callout, design: .monospaced))
                }
            }
            if !isOnline {
                Button("Wake DiskStation", systemImage: "bolt.fill") {
                    connection.wake(macAddress: macAddress, broadcastAddress: broadcastAddress)
                }
                .buttonStyle(.borderedProminent)
                .disabled(macAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let status = connection.wakeStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                if let error = connection.wakeError {
                    feedback(error)
                }
            }
        }

        card("DSM account", symbol: "person.crop.circle") {
            VStack(alignment: .leading, spacing: 9) {
                field("Server") {
                    TextField("Server", text: $server, prompt: Text("DiskStation IP or HTTPS URL"))
                        .font(.system(.footnote, design: .monospaced))
                        .focused($serverFocused)
                }
                if let lookup = addressLookup {
                    if failedIPServer == lookup.url {
                        feedback("Couldn’t verify a DSM login address for this IP. Check that DSM is awake or enter its trusted HTTPS hostname.")
                        Button("Check Again") { lookupAttempt += 1 }
                    } else {
                        ProgressView("Verifying DSM address…")
                            .controlSize(.small)
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    field("Account") {
                        TextField("Account", text: $account)
                    }
                    field("Password") {
                        SecureField("Password", text: password)
                            .disabled(login == nil)
                    }
                }
                HStack(alignment: .bottom, spacing: 10) {
                    field("One-time code") {
                        SecureField("One-time code", text: $connection.code, prompt: Text("Optional"))
                    }
                    Button("Sign In", action: signIn)
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSignIn)
                }
            }
            .onSubmit(signIn)
            .disabled(connection.isBusy)
            if connection.isBusy {
                ProgressView().controlSize(.small).accessibilityLabel("Contacting DSM")
            }
            if let error = connection.accountError ?? connection.keychainReadError {
                feedback(error)
            }
        }
    }

    private func feedback(_ message: String) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func checkLocalNetworkAccess() async {
        guard #available(macOS 15, *) else {
            localNetworkAccess = .available
            return
        }

        localNetworkAccess = .checking
        // macOS can reject the initial check while the permission prompt is open.
        for attempt in 0..<25 {
            guard !Task.isCancelled else { return }
            if (try? WakeOnLAN.checkBroadcastAccess()) != nil {
                localNetworkAccess = .available
                return
            }
            localNetworkAccess = .unavailable
            if attempt < 24 {
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private var canSignIn: Bool {
        !connection.isBusy && !connection.password(for: login).isEmpty
    }

    private var login: DSMKeychain.Login? {
        guard !connection.isSignedIn, unverifiedIPServer == nil, let url = statusServer else { return nil }
        return DSMKeychain.Login(server: url, account: account)
    }

    private var password: Binding<String> {
        let login = login
        return Binding(
            get: { connection.password(for: login) },
            set: { connection.setPassword($0, for: login) }
        )
    }

    private var statusServer: URL? {
        guard localNetworkAccess == .available else { return nil }
        return try? DSMClient.loginURL(for: server)
    }

    private var isOnline: Bool {
        onlineServer != nil && onlineServer == statusServer
    }

    private var unverifiedIPServer: URL? {
        guard let url = statusServer, DSMAddressDiscovery.isIPAddress(url), verifiedIPServer != url else {
            return nil
        }
        return url
    }

    private var addressLookup: AddressLookup? {
        guard !serverFocused, !connection.isSignedIn, let url = unverifiedIPServer else { return nil }
        return AddressLookup(url: url, attempt: lookupAttempt)
    }

    private func monitorStatus(at url: URL?) async {
        guard !Task.isCancelled else { return }
        onlineServer = nil
        guard let url else { return }

        // Let address edits settle before attempting a connection.
        try? await Task.sleep(for: .milliseconds(350))
        await DSMReachability.monitor(at: url) { reachable in
            onlineServer = reachable ? url : nil
        }
    }

    private func discoverServer(_ lookup: AddressLookup?) async {
        guard let lookup, !Task.isCancelled else { return }
        failedIPServer = nil
        let verified = await DSMAddressDiscovery.verifiedURL(for: lookup.url)
        guard !Task.isCancelled, addressLookup == lookup else { return }
        guard let verified else {
            failedIPServer = lookup.url
            return
        }
        verifiedIPServer = lookup.url
        server = verified.absoluteString
    }

    private func signIn() {
        if unverifiedIPServer != nil {
            serverFocused = false
            return
        }
        guard canSignIn, let login else { return }
        Task { await connection.signIn(login) }
    }
}
