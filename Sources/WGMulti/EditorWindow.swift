import AppKit
import SwiftUI
import WGCore

/// State of the editor window. The text holds the private key: it lives only here,
/// is never logged nor written to disk, and is dropped when the window closes.
@MainActor
final class EditorModel: ObservableObject {
    @Published var name: String
    @Published var text: String
    @Published var saveError: String?
    @Published var saving = false
    /// The tunnel's name on disk (changes if a rename succeeded but the replace failed).
    private(set) var oldName: String
    /// The config as exported, to know whether the content changed.
    let original: Data
    /// Current tunnel names, for the name clash check.
    var existing: [String]

    var onSave: (EditorModel) -> Void = { _ in }
    var onCancel: () -> Void = {}

    init(name: String, text: String, existing: [String]) {
        self.name = name
        self.text = text
        self.oldName = name
        self.original = Data(text.utf8)
        self.existing = existing
    }

    var problem: String? {
        ConfEditor.problem(oldName: oldName, newName: name, text: text, existing: existing)
    }

    func renamed(to newName: String) { oldName = newName }

    func clear() {
        text = ""
        name = ""
        saveError = nil
    }
}

struct EditorView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.tr("editor.name"))
                TextField(L10n.tr("editor.name_placeholder"), text: $model.name)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .frame(maxWidth: 220)
                Spacer()
            }
            ConfTextView(text: $model.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .border(Color(nsColor: .separatorColor))
            if let message = model.saveError ?? model.problem {
                // No fixedSize: measured at zero width it wraps one letter per line,
                // a minimum height taller than the screen.
                Text(message)
                    .foregroundStyle(.red)
                    .lineLimit(1...3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                if model.saving { ProgressView().controlSize(.small) }
                Spacer()
                Button(L10n.tr("common.cancel")) { model.onCancel() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.saving)
                Button(L10n.tr("editor.save")) { model.onSave(model) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.problem != nil || model.saving)
            }
        }
        .padding(16)
        .onChange(of: model.text) { _, _ in model.saveError = nil }
        .onChange(of: model.name) { _, _ in model.saveError = nil }
    }
}

/// Plain-text, monospaced editor with every automatic substitution off: smart quotes
/// or dashes would silently corrupt keys.
struct ConfTextView: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.string = text
        view.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private let text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }
}

/// The editor's window, opened from the menu-bar app (accessory: activate first).
@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    let model: EditorModel
    private let window: NSWindow
    var onClose: () -> Void = {}

    init(model: EditorModel) {
        self.model = model
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.initialSize),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = Self.title(model.oldName)
        window.isReleasedWhenClosed = false
        // The window owns its size: with the default sizing options SwiftUI would drive
        // the window's min/max size from the content and resize it as the text changes.
        let hosting = NSHostingController(rootView: EditorView(model: model))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(Self.initialSize)
        window.contentMinSize = Self.minSize
        window.delegate = self
        window.center()
    }

    static let initialSize = NSSize(width: 560, height: 480)
    static let minSize = NSSize(width: 480, height: 320)

    private static func title(_ name: String) -> String { L10n.tr("editor.title", name) }

    /// After a rename that went through while the replace failed.
    func renamed(to name: String) {
        model.renamed(to: name)
        window.title = Self.title(name)
    }

    func show() { bringToFront() }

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

    func close() { window.close() }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !model.saving }

    func windowWillClose(_ notification: Notification) {
        model.clear()
        onClose()
    }
}
