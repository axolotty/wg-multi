import AppKit
import SwiftUI
import WGCore

/// The table's selection (tunnel names), kept by the window controller.
@MainActor
final class ManageSelection: ObservableObject {
    @Published var names = Set<String>()
}

/// The « Gérer les tunnels » window: names, state, address and traffic only.
/// No configuration is read to fill it; actions go through the store's flows.
struct ManageView: View {
    @ObservedObject var store: TunnelStore
    @ObservedObject var selection: ManageSelection

    private var actions: ManageActions { ManageActions(rows: store.tunnels, selection: selection.names) }
    private var selected: [String] { ManageActions.selected(rows: store.tunnels, selection: selection.names) }
    private var ready: Bool { !store.busy && store.setup == .ok }

    var body: some View {
        VStack(spacing: 0) {
            Table(store.tunnels, selection: $selection.names) {
                TableColumn(L10n.tr("manage.column.name")) { Text($0.name).help(ManageActions.toggleHint) }
                TableColumn(L10n.tr("manage.column.state")) { Text($0.stateText).help(ManageActions.toggleHint) }
                    .width(min: 70, ideal: 80)
                TableColumn(L10n.tr("manage.column.address")) { Text($0.address ?? "") }
                TableColumn(L10n.tr("manage.column.traffic")) { Text($0.trafficText).monospacedDigit() }
                    .width(min: 120, ideal: 160)
            }
            // Double-click (or Return) on one row: the menu's toggle, with its
            // guards (busy, quitting), conflict checks and alerts. No menu items.
            .contextMenu(forSelectionType: String.self, menu: { _ in }, primaryAction: { names in
                if let name = ManageActions.toggleTarget(rows: store.tunnels, selection: names) {
                    store.toggle(name)
                }
            })
            Divider()
            HStack(spacing: 8) {
                Button(L10n.tr("manage.import")) { store.importConfigs() }
                    .disabled(!ready)
                if let help = actions.help {
                    Text(help)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if store.busy { ProgressView().controlSize(.small) }
                Button(L10n.tr("manage.edit")) { if let name = selected.first { store.edit(name) } }
                    .disabled(!ready || !actions.canEdit)
                    .help(actions.help ?? "")
                Button(L10n.tr("manage.export")) { if let name = selected.first { store.export(name) } }
                    .disabled(!ready || !actions.canExport)
                Button(L10n.tr("manage.delete")) { store.delete(selected) }
                    .disabled(!ready || !actions.canDelete)
                    .help(actions.help ?? "")
            }
            .padding(12)
        }
        .onChange(of: store.tunnels) { _, rows in
            // A deleted or renamed tunnel leaves the selection.
            if let kept = ManageActions.pruned(selection: selection.names, rows: rows) { selection.names = kept }
        }
    }
}

/// Owns the manager window; reused when the menu item is chosen again. While it
/// is open and visible, traffic is refreshed every 2 s (`helper status`, no password).
@MainActor
final class ManageWindowController: NSObject, NSWindowDelegate {
    private let store: TunnelStore
    private let window: NSWindow
    private var ticker: Task<Void, Never>?

    static let initialSize = NSSize(width: 640, height: 400)
    static let minSize = NSSize(width: 520, height: 240)

    init(store: TunnelStore) {
        self.store = store
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.initialSize),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = L10n.tr("manage.title")
        window.isReleasedWhenClosed = false
        // The window owns its size: with the default sizing options SwiftUI would
        // drive the window's size from the table's content and resize it on updates.
        let hosting = NSHostingController(rootView: ManageView(store: store, selection: ManageSelection()))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(Self.initialSize)
        window.contentMinSize = Self.minSize
        window.delegate = self
        window.center()
    }

    func show() {
        bringToFront()
        startTicker()
    }

    /// After a system prompt (Touch ID, password) the app is no longer active and
    /// the window sits behind other apps' windows: bring both back.
    /// Only for a window still on screen (possibly behind other apps): a closed
    /// window must stay closed.
    func bringToFrontIfOpen() {
        if window.isVisible { bringToFront() }
    }

    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func startTicker() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            await self?.store.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self else { return }
                // Not while an action runs (it refreshes itself) or the window is hidden.
                if !store.busy && window.occlusionState.contains(.visible) {
                    await store.refreshTraffic()
                }
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        ticker?.cancel()
        ticker = nil
    }
}
