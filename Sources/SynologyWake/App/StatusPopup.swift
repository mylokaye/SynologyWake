import AppKit
import MBPopup
import SwiftUI

@MainActor
final class StatusPopup: NSObject {
    private let connection: DiskStationConnection
    private let contentController: ContentController
    private let popup: MBPopupController
    private var hostingController: NSHostingController<DiskStationPanel>?

    init(connection: DiskStationConnection) {
        self.connection = connection
        let container = NSView(frame: NSRect(x: 0, y: 0, width: DiskStationPanel.width, height: 280))
        contentController = ContentController()
        contentController.view = container
        popup = MBPopupController(contentView: container)
        super.init()

        popup.statusItem.length = NSStatusItem.squareLength
        if let button = popup.statusItem.button {
            button.image = NSImage(systemSymbolName: "externaldrive", accessibilityDescription: "Synology Wake")
            button.image?.isTemplate = true
            button.setAccessibilityLabel("Synology Wake")
            button.toolTip = "Synology Wake"
            #if compiler(>=6.4)
            if #unavailable(macOS 27) {
                button.target = self
                button.action = #selector(togglePopup)
            }
            #else
            button.target = self
            button.action = #selector(togglePopup)
            #endif
        }

        popup.alignment = .centered
        popup.arrowSize = CGSize(width: 16, height: 9)
        popup.backgroundView.cornerRadius = 16
        popup.contentInset = 1
        popup.panel.animationBehavior = .none
        contentController.onHeightChange = { [weak self] in self?.resize(to: $0) }
        popup.willOpenPopup = { [weak self] _ in self?.attachContent() }
        popup.willClosePopup = { [weak self] in self?.detachContent() }
    }

    @objc private func togglePopup() {
        popup.togglePopup()
    }

    private func attachContent() {
        guard hostingController == nil else { return }
        let host = NSHostingController(rootView: DiskStationPanel(connection: connection))
        host.sizingOptions = [.preferredContentSize]
        host.safeAreaRegions = []
        hostingController = host
        contentController.addChild(host)

        let view = host.view
        let container = contentController.view
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        resize(to: host.sizeThatFits(in: CGSize(width: DiskStationPanel.width, height: .greatestFiniteMagnitude)).height)
    }

    private func detachContent() {
        hostingController?.view.removeFromSuperview()
        hostingController?.removeFromParent()
        hostingController = nil
    }

    private func resize(to height: CGFloat) {
        let height = ceil(height)
        let contentHeight = popup.panel.frame.height - popup.arrowSize.height - popup.contentInset * 2
        guard height.isFinite, height > 0, abs(contentHeight - height) > 0.5 else {
            return
        }
        popup.resizePopup(width: DiskStationPanel.width, height: height)
    }

    private final class ContentController: NSViewController {
        var onHeightChange: ((CGFloat) -> Void)?

        override func preferredContentSizeDidChange(for container: NSViewController) {
            super.preferredContentSizeDidChange(for: container)
            onHeightChange?(container.preferredContentSize.height)
        }
    }
}
