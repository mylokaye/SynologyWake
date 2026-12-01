import SwiftUI

@main
@MainActor
struct SynologyWakeApp: App {
    @State private var connection = DiskStationConnection()

    var body: some Scene {
        MenuBarExtra("Synology Wake", systemImage: "externaldrive") {
            DiskStationPanel(connection: connection)
        }
        .menuBarExtraStyle(.window)
    }
}
