
import AppKit
import Combine
import SwiftUI

private enum RecordingDetailLayout {
    static let width = CGFloat(760)
    static let minHeight = CGFloat(360)
    static let editorMinHeight = CGFloat(288)
    static let horizontalInset = CGFloat(16)
    static let topInset = CGFloat(12)
    static let bottomInset = CGFloat(16)
}

struct RecordingDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var recordingController: RecordingController

    let session: AudioCapture

    @State private var draftNotes: String
    @State private var focusRequestTask: Task<Void, Never>?
    @StateObject private var keyboardMonitor = RecordingDetailKeyboardMonitor()
    @FocusState private var isNotesEditorFocused: Bool

    init(session: AudioCapture) {
        self.session = session
        _draftNotes = State(initialValue: session.userNotes ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 8) {
                    HistoryKeyboardKeyLabel(title: "Esc", systemImage: "escape")

                    Text("to cancel")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)

                Spacer(minLength: 12)

                if isCommandPressed {
                    HStack(spacing: 8) {
                        HistoryKeyboardKeyLabel(title: "Return", systemImage: "arrowshape.turn.up.left.fill")

                        Text("to save")
                            .foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    .fixedSize(horizontal: true, vertical: false)
                } else {
                    Button {
                        saveAndClose()
                    } label: {
                        Label("Save", systemImage: "square.and.arrow.down.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            if let lastErrorMessage = recordingController.lastErrorMessage {
                RecordingNoticeView(message: lastErrorMessage)
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $draftNotes)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: .infinity, minHeight: RecordingDetailLayout.editorMinHeight, alignment: .topLeading)
                    .padding(14)
                    .background(notesBackground)
                    .overlay(notesBorder)
                    .focused($isNotesEditorFocused)

                if shouldShowPlaceholder {
                    Text("Add notes")
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 22)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.horizontal, RecordingDetailLayout.horizontalInset)
        .padding(.top, RecordingDetailLayout.topInset)
        .padding(.bottom, RecordingDetailLayout.bottomInset)
        .frame(width: RecordingDetailLayout.width, alignment: .topLeading)
        .frame(minHeight: RecordingDetailLayout.minHeight, alignment: .topLeading)
        .background(.regularMaterial)
        .background(Color.clear)
        .interactiveDismissDisabled()
        .onAppear(perform: prepareEditor)
        .onChange(of: keyboardMonitor.commandReturnTrigger) { _, trigger in
            guard trigger > 0 else { return }
            saveAndClose()
        }
        .onExitCommand(perform: cancelAndClose)
    }

    private var notesBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color.primary.opacity(0.045))
    }

    private var notesBorder: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(
                isNotesEditorFocused ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08),
                lineWidth: isNotesEditorFocused ? 1.5 : 1
            )
    }

    private var shouldShowPlaceholder: Bool {
        draftNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isNotesEditorFocused
    }

    private var isCommandPressed: Bool {
        keyboardMonitor.isCommandPressed || ModifierKeyObserver.currentCommandPressed
    }

    private func prepareEditor() {
        recordingController.clearLastErrorMessage()
        requestEditorFocus()
    }

    private func saveAndClose() {
        if recordingController.saveUserNotes(draftNotes, for: session) {
            focusRequestTask?.cancel()
            draftNotes = session.userNotes ?? ""
            dismiss()
        } else {
            requestEditorFocus()
        }
    }

    private func cancelAndClose() {
        focusRequestTask?.cancel()
        recordingController.clearLastErrorMessage()
        draftNotes = session.userNotes ?? ""
        isNotesEditorFocused = false
        dismiss()
    }

    private func requestEditorFocus() {
        focusRequestTask?.cancel()
        focusRequestTask = Task { @MainActor in
            isNotesEditorFocused = false
            await Task.yield()
            isNotesEditorFocused = true

            try? await Task.sleep(for: .milliseconds(80))
            if !Task.isCancelled, !isNotesEditorFocused {
                isNotesEditorFocused = true
            }
        }
    }
}

@MainActor
final class RecordingDetailKeyboardMonitor: ObservableObject {
    @Published private(set) var isCommandPressed = ModifierKeyObserver.currentCommandPressed
    @Published private(set) var commandReturnTrigger = 0

    private var localMonitor: Any?

    init() {
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.flagsChanged, .keyDown, .keyUp]
        ) { [weak self] event in
            guard let self else { return event }

            isCommandPressed = event.modifierFlags.contains(.command)

            if event.type == .keyDown,
               isCommandPressed,
               Self.isReturnKeyEvent(event)
            {
                commandReturnTrigger += 1
                return nil
            }

            return event
        }
    }

    deinit {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
    }

    private static func isReturnKeyEvent(_ event: NSEvent) -> Bool {
        event.keyCode == 36 || event.keyCode == 76
    }
}
