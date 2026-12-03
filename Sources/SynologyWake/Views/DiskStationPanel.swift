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
    @AppStorage("automaticWakeBroadcast") private var automaticBroadcast = true
    @FocusState private var serverFocused: Bool
    @State private var localNetworkAccess = LocalNetworkAccess.checking
    @State private var accessCheck = 0
    @State private var onlineServer: URL?
    @State private var checkedServer: URL?
    @State private var editingWake = false
    @State private var editingFolder = false
    @State private var folderDraft = ""
    @State private var verifiedIPServer: URL?
    @State private var failedIPServer: URL?
    @State private var lookupAttempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !isOnline && (statusServer == nil || checkedServer == statusServer) {
                wakeControls
            }
            if !isOnline, let status = connection.wakeStatus {
                HStack {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                    if !connection.waitingForWake {
                        Button("Dismiss") { connection.clearWakeFeedback() }
                            .font(.caption).buttonStyle(.borderless)
                    }
                }
            }

            if connection.isSignedIn {
                if editingFolder {
                    folderSettings
                } else if isOnline {
                    downloadControls
                } else if checkedServer != statusServer {
                    ProgressView("Checking DiskStation…").controlSize(.small)
                }
                if let error = connection.accountError { feedback(error) }
            } else {
                accountControls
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
        .onChange(of: statusServer) { _, _ in connection.clearWakeFeedback() }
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
                statusPill("Online")
            }
            if connection.isSignedIn {
                Menu {
                    Button("Default Download Folder…") {
                        folderDraft = connection.downloads.defaultFolder
                        editingFolder = true
                    }
                    .disabled(connection.isBusy || connection.downloads.isWorking)
                    Divider()
                    Button("Sign Out") {
                        editingFolder = false
                        Task { await connection.signOut() }
                    }
                    .disabled(connection.isBusy || connection.downloads.isWorking)
                } label: {
                    statusPill("Signed in", showsMenu: true)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .accessibilityLabel("Signed in")
                .fixedSize()
            }
        }
    }

    private var folderSettings: some View {
        card("Default Download Folder", symbol: "folder") {
            TextField("Shared folder or subfolder", text: $folderDraft, prompt: Text("SharedFolder/Subfolder"))
                .onSubmit(saveFolder)
            Text("Leave blank to use Download Station’s default.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { editingFolder = false }
                Button("Save", action: saveFolder).primaryActionStyle()
            }
        }
    }

    private func saveFolder() {
        connection.downloads.setDefaultFolder(folderDraft)
        editingFolder = false
    }

    private var downloadControls: some View {
        @Bindable var downloads = connection.downloads
        let needsInput = downloads.showDestination || downloads.requiresCode
        return VStack(alignment: .leading, spacing: 8) {
            if !needsInput {
                HStack(spacing: 8) {
                    Button {
                        let board = NSPasteboard.general
                        let value = board.string(forType: .URL) ?? board.string(forType: .string)
                        Task { await downloads.paste(value) }
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .primaryActionStyle()
                    .disabled(!downloads.canPaste || connection.isBusy)
                    .help("Paste a link and send it to Download Station")
                    openDSMButton
                }
                .controlSize(.large)
            }
            if downloads.showDestination {
                field("Destination folder") {
                    TextField("Destination folder", text: $downloads.destination, prompt: Text("SharedFolder or SharedFolder/Subfolder"))
                        .onSubmit { Task { await downloads.submit() } }
                }
            }
            if downloads.requiresCode {
                SecureField("Download Station one-time code", text: $downloads.code)
                    .onSubmit { Task { await finishDownloadInput() } }
            }
            if needsInput {
                HStack {
                    if !downloads.link.isEmpty {
                        Button("Cancel") { downloads.cancelSubmission() }.disabled(downloads.isWorking)
                    }
                    Button(downloads.link.isEmpty ? "Reconnect" : "Continue") {
                        Task { await finishDownloadInput() }
                    }
                    .disabled(connection.isBusy || downloads.isWorking ||
                        (downloads.link.isEmpty ? downloads.code.isEmpty : !downloads.canSubmit))
                }
            }
            if let status = downloads.status {
                Label(status, systemImage: "arrow.down.circle")
                    .font(.caption.weight(.medium))
            }
            if let error = downloads.error { feedback(error) }
        }
    }

    @ViewBuilder
    private var openDSMButton: some View {
        if let url = statusServer {
            Link(destination: url) {
                Label("Open", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.bordered)
            .help("Open DSM in your default browser")
            .accessibilityLabel("Open DSM in browser")
        }
    }

    private func finishDownloadInput() async {
        let downloads = connection.downloads
        if downloads.link.isEmpty {
            await downloads.reconnect()
        } else {
            await downloads.submit()
        }
    }

    private func statusPill(_ title: LocalizedStringKey, showsMenu: Bool = false) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "circle.fill")
                .imageScale(.small)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(title)
            if showsMenu {
                Image(systemName: "chevron.down")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.green.opacity(0.14), in: Capsule())
        .contentShape(Capsule())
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
        VStack(alignment: .leading, spacing: 6) {
            Text("Allow Synology Wake in System Settings → Privacy & Security → Local Network. If access is already allowed, check your network connection.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Check Again") { accessCheck += 1 }
        }
    }

    private var wakeControls: some View {
        card("Wake on LAN", symbol: "bolt") {
            DisclosureGroup(macAddress.isEmpty ? "Set up Wake on LAN" : "Wake settings", isExpanded: $editingWake) {
                field("MAC address") {
                    TextField("MAC address", text: $macAddress, prompt: Text("AA:BB:CC:DD:EE:FF"))
                }
                Picker("Broadcast address", selection: $automaticBroadcast) {
                    Text("Automatic").tag(true)
                    Text("Manual").tag(false)
                }
                if !automaticBroadcast {
                    field("Broadcast IPv4") {
                        TextField("Broadcast IPv4", text: $broadcastAddress)
                    }
                }
            }
            if localNetworkAccess == .unavailable && (editingWake || !macAddress.isEmpty) {
                localNetworkControls
            } else if !macAddress.isEmpty && !connection.waitingForWake {
                Button("Wake DiskStation", systemImage: "bolt.fill") {
                    Task {
                        await connection.wake(macAddress: macAddress, broadcastAddress: automaticBroadcast ? nil : broadcastAddress, server: statusServer)
                        if connection.wakeError == nil { editingWake = false }
                    }
                }
                .primaryActionStyle()
                .disabled(localNetworkAccess != .available)
            }
            if let error = connection.wakeError { feedback(error) }
        }
    }

    private var accountControls: some View {
        card(isOnline ? "DSM account" : "DiskStation address", symbol: isOnline ? "person.crop.circle" : "externaldrive") {
            VStack(alignment: .leading, spacing: 9) {
                field("Server") {
                    TextField("Server", text: $server, prompt: Text("DiskStation IP or HTTPS URL"))
                        .font(.system(.footnote, design: .monospaced))
                        .focused($serverFocused)
                }
                if isOnline, serverFocused, unverifiedIPServer != nil {
                    Button("Verify Address") { serverFocused = false }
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
                if !serverFocused, !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, statusServer == nil {
                    feedback(DSMClient.ClientError.invalidServer.localizedDescription)
                }
                if let statusServer, !isOnline, !serverFocused, !connection.waitingForWake {
                    if checkedServer == statusServer {
                        Text("Waiting for the DSM port to respond.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ProgressView("Checking DiskStation…").controlSize(.small)
                    }
                }
                if loginServer != nil {
                    field("Account") {
                        TextField("Account", text: $account)
                    }
                    if let login {
                        field("Password") {
                            SecureField("Password", text: password)
                        }
                        if connection.codeLogin == login {
                            field("One-time code") {
                                SecureField("One-time code", text: $connection.code)
                            }
                        }
                    }
                    HStack {
                        if login != nil {
                            Button("Sign In", action: signIn)
                                .primaryActionStyle()
                                .disabled(!canSignIn)
                        }
                        openDSMButton
                    }
                }
            }
            .onSubmit(signIn)
            .disabled(connection.isBusy)
            if connection.isBusy {
                ProgressView().controlSize(.small).accessibilityLabel("Contacting DSM")
            }
            if loginServer != nil, let error = connection.accountError ?? connection.keychainReadError {
                feedback(error)
            }
        }
    }

    private func feedback(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.primary)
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
            && (connection.codeLogin != login || !connection.code.isEmpty)
    }

    private var loginServer: URL? {
        guard !connection.isSignedIn, isOnline, unverifiedIPServer == nil else { return nil }
        return onlineServer
    }

    private var login: DSMKeychain.Login? {
        guard let url = loginServer else { return nil }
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
        connection.signedInServer ?? (try? DSMClient.loginURL(for: server))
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
        guard isOnline, !serverFocused, !connection.isSignedIn, let url = unverifiedIPServer else { return nil }
        return AddressLookup(url: url, attempt: lookupAttempt)
    }

    private func monitorStatus(at url: URL?) async {
        guard !Task.isCancelled else { return }
        onlineServer = nil
        checkedServer = nil
        guard let url else { return }

        // Let address edits settle before attempting a connection.
        try? await Task.sleep(for: .milliseconds(350))
        await DSMReachability.monitor(at: url) { reachable in
            checkedServer = url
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
        if serverFocused {
            serverFocused = false
            return
        }
        guard canSignIn, let login else { return }
        Task { await connection.signIn(login) }
    }
}

private extension View {
    @ViewBuilder
    func primaryActionStyle() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
        #else
        buttonStyle(.borderedProminent)
        #endif
    }
}
