
import AppKit
import SwiftUI
import Translation

struct TranscriptBrowserStatus {
    let systemImage: String
    let title: String
    let message: String
    let tint: Color
}

enum TranscriptBrowserPresentation {
    case floatingCard
    case embeddedPanel
}

struct TranscriptBrowserView: View {
    private static let bottomAnchorID = "transcript-browser-bottom-anchor"

    let presentation: TranscriptBrowserPresentation
    let title: String
    let detailText: String?
    let status: TranscriptBrowserStatus?
    let segments: [LiveTranscriptSegment]
    let draftText: String?
    let showsAutoScrollToggle: Bool
    let showsEmbeddedControlsRow: Bool
    let autoScrollEnabled: Binding<Bool>
    let closeButtonHelp: String?
    let onClose: (() -> Void)?
    let accessory: AnyView

    @AppStorage(AppSettingsKeys.liveTranscriptTranslationEnabled)
    private var isTranslationEnabled = AppSettingsDefaults.liveTranscriptTranslationEnabled
    @AppStorage(AppSettingsKeys.speechLocaleIdentifier)
    private var speechLocaleIdentifier = Locale.autoupdatingCurrent.identifier
    @AppStorage(AppSettingsKeys.liveTranscriptTranslationTargetLanguageCode)
    private var translationTargetLanguageCode = AppSettingsDefaults.liveTranscriptTranslationTargetLanguageCode

    @State private var hoveredSegmentID: Int?
    @State private var pendingTranslationSegment: LiveTranscriptSegment?
    @State private var translationConfiguration: TranslationSession.Configuration?
    @State private var translatedTextBySegmentID: [Int: String] = [:]
    @State private var failedTranslationIDs: Set<Int> = []
    @State private var copyingSegmentID: Int?
    @State private var copiedBadgeSegmentID: Int?
    @State private var searchQuery = ""
    @State private var selectedSearchMatchIndex: Int?
    @State private var autoScrollRequestID = 0
    @FocusState private var isSearchFieldFocused: Bool

    init(
        presentation: TranscriptBrowserPresentation = .floatingCard,
        title: String,
        detailText: String? = nil,
        status: TranscriptBrowserStatus? = nil,
        segments: [LiveTranscriptSegment],
        draftText: String? = nil,
        showsAutoScrollToggle: Bool = false,
        showsEmbeddedControlsRow: Bool = false,
        autoScrollEnabled: Binding<Bool> = .constant(false),
        closeButtonHelp: String? = nil,
        onClose: (() -> Void)? = nil,
        accessory: AnyView = AnyView(EmptyView())
    ) {
        self.presentation = presentation
        self.title = title
        self.detailText = detailText
        self.status = status
        self.segments = segments
        self.draftText = draftText
        self.showsAutoScrollToggle = showsAutoScrollToggle
        self.showsEmbeddedControlsRow = showsEmbeddedControlsRow
        self.autoScrollEnabled = autoScrollEnabled
        self.closeButtonHelp = closeButtonHelp
        self.onClose = onClose
        self.accessory = accessory
    }

    var body: some View {
        let searchMatches = searchMatchSegmentIDs(in: segments)
        let activeSearchSegmentID = activeSearchSegmentID(from: searchMatches)

        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: verticalSpacing) {
                if presentation == .floatingCard {
                    topHeader
                }

                if presentation == .floatingCard, let detailText, !detailText.isEmpty {
                    Text(detailText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                controlsHeader(proxy: proxy, searchMatches: searchMatches)

                transcriptBody(activeSearchSegmentID: activeSearchSegmentID)
            }
            .padding(containerInsets)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                if presentation == .floatingCard {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(.regularMaterial)
                }
            }
            .overlay {
                if presentation == .floatingCard {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.84), value: segments.map(\.id))
            .onChange(of: isTranslationEnabled) { _, isEnabled in
                if !isEnabled {
                    invalidateTranslationRequest(clearCachedTranslations: true)
                }
            }
            .onChange(of: translationTargetLanguageCode) { _, _ in
                invalidateTranslationRequest(clearCachedTranslations: true)
            }
            .onChange(of: speechLocaleIdentifier) { _, _ in
                invalidateTranslationRequest(clearCachedTranslations: true)
            }
            .onAppear {
                if shouldAutoScroll {
                    requestAutoScroll()
                }
            }
            .onChange(of: autoScrollEnabled.wrappedValue) { _, isEnabled in
                guard isEnabled else { return }
                requestAutoScroll()
            }
            .onChange(of: searchQuery) { _, _ in
                selectedSearchMatchIndex = nil

                if normalizedSearchQuery.isEmpty, shouldAutoScroll {
                    requestAutoScroll()
                }
            }
            .onChange(of: segments.map(\.id)) { _, _ in
                guard shouldAutoScroll else { return }
                requestAutoScroll()
            }
            .onChange(of: normalizedDraftText) { _, _ in
                guard shouldAutoScroll else { return }
                requestAutoScroll()
            }
            .task(id: autoScrollRequestID) {
                guard autoScrollRequestID > 0 else { return }
                guard shouldAutoScroll else { return }

                performBottomScroll(using: proxy)
                await Task.yield()
                performBottomScroll(using: proxy)

                try? await Task.sleep(for: .milliseconds(40))
                performBottomScroll(using: proxy)

                try? await Task.sleep(for: .milliseconds(120))
                performBottomScroll(using: proxy)
            }
            .translationTask(translationConfiguration) { session in
                guard let segment = pendingTranslationSegment else { return }

                do {
                    let response = try await session.translate(segment.text)

                    await MainActor.run {
                        translatedTextBySegmentID[segment.id] = response.targetText
                        failedTranslationIDs.remove(segment.id)
                        invalidateTranslationRequest()
                    }
                } catch {
                    await MainActor.run {
                        failedTranslationIDs.insert(segment.id)
                        invalidateTranslationRequest()
                    }
                }
            }
        }
    }

    private var normalizedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedDraftText: String {
        draftText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var shouldAutoScroll: Bool {
        showsAutoScrollToggle && autoScrollEnabled.wrappedValue && normalizedSearchQuery.isEmpty
    }

    private var translationTargetDisplayName: String {
        AppSettingsTranslationSupport.displayName(for: translationTargetLanguageCode)
    }

    private var translationSourceLanguage: Locale.Language? {
        AppSettingsTranslationSupport.speechSourceLanguage(from: speechLocaleIdentifier)
    }

    private var translationHintText: String {
        if isTranslationEnabled {
            return "Hover to translate to \(translationTargetDisplayName). Click to copy."
        }

        return "Click a card to copy it."
    }

    private var hasTranscriptContent: Bool {
        !segments.isEmpty || !normalizedDraftText.isEmpty
    }

    private var verticalSpacing: CGFloat {
        switch presentation {
        case .floatingCard:
            return 14
        case .embeddedPanel:
            return 18
        }
    }

    private var containerInsets: EdgeInsets {
        switch presentation {
        case .floatingCard:
            return EdgeInsets(top: 18, leading: 18, bottom: 18, trailing: 18)
        case .embeddedPanel:
            return EdgeInsets()
        }
    }

    private var transcriptBodyTrailingInset: CGFloat {
        switch presentation {
        case .floatingCard:
            return 4
        case .embeddedPanel:
            return 0
        }
    }

    private var topHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .background(
                                Circle()
                                    .fill(Color.primary.opacity(0.08))
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.primary.opacity(0.10))
                            )
                    }
                    .buttonStyle(.plain)
                    .help(closeButtonHelp ?? "Close")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)

                    Text(translationHintText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 12)

            accessory
        }
    }

    private func controlsHeader(
        proxy: ScrollViewProxy,
        searchMatches: [Int]
    ) -> some View {
        Group {
            switch presentation {
            case .floatingCard:
                HStack(alignment: .top, spacing: 16) {
                    if showsAutoScrollToggle {
                        Toggle("Auto-scroll", isOn: autoScrollEnabled)
                            .toggleStyle(.checkbox)
                            .padding(.top, 7)
                    }

                    Spacer(minLength: 12)

                    VStack(alignment: .trailing, spacing: 6) {
                        compactSearchField(proxy: proxy, searchMatches: searchMatches)

                        if !normalizedSearchQuery.isEmpty {
                            Text(searchStatusText(for: searchMatches))
                                .font(.caption)
                                .foregroundStyle(searchMatches.isEmpty ? Color.orange : .secondary)
                        }
                    }
                }
            case .embeddedPanel:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 18) {
                        if showsAutoScrollToggle {
                            Toggle("Auto-scroll", isOn: autoScrollEnabled)
                                .toggleStyle(.checkbox)
                        }

                        fullWidthSearchField(proxy: proxy, searchMatches: searchMatches)
                    }

                    if !normalizedSearchQuery.isEmpty {
                        Text(searchStatusText(for: searchMatches))
                            .font(.caption)
                            .foregroundStyle(searchMatches.isEmpty ? Color.orange : .secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func compactSearchField(
        proxy: ScrollViewProxy,
        searchMatches: [Int]
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Find in transcript", text: $searchQuery)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 220, idealWidth: 260, maxWidth: 320)
                .focused($isSearchFieldFocused)
                .onSubmit {
                    jumpToPreviousSearchMatch(
                        using: proxy,
                        searchMatches: searchMatches
                    )
                }
                .onExitCommand {
                    guard isSearchFieldFocused else { return }
                    searchQuery = ""
                    isSearchFieldFocused = false
                }
        }
    }

    private func fullWidthSearchField(
        proxy: ScrollViewProxy,
        searchMatches: [Int]
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Find in transcript", text: $searchQuery)
                .textFieldStyle(.plain)
                .focused($isSearchFieldFocused)
                .onSubmit {
                    jumpToPreviousSearchMatch(
                        using: proxy,
                        searchMatches: searchMatches
                    )
                }
                .onExitCommand {
                    guard isSearchFieldFocused else { return }
                    searchQuery = ""
                    isSearchFieldFocused = false
                }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }

    @ViewBuilder
    private func transcriptBody(
        activeSearchSegmentID: Int?
    ) -> some View {
        if !hasTranscriptContent, let status {
            statusBlock(status)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(segments) { segment in
                        TranscriptBrowserSegmentCard(
                            segment: segment,
                            translatedText: translatedTextBySegmentID[segment.id],
                            translationEnabled: isTranslationEnabled,
                            translationTargetDisplayName: translationTargetDisplayName,
                            searchQuery: normalizedSearchQuery,
                            isSearchMatch: segmentMatchesSearch(segment),
                            isActiveSearchMatch: activeSearchSegmentID == segment.id,
                            isHovered: hoveredSegmentID == segment.id,
                            isTranslating: pendingTranslationSegment?.id == segment.id,
                            translationFailed: failedTranslationIDs.contains(segment.id),
                            isCopying: copyingSegmentID == segment.id,
                            showsCopiedBadge: copiedBadgeSegmentID == segment.id
                        ) {
                            handleHover($0, for: segment)
                        } onCopy: {
                            copyText(for: segment)
                        }
                        .id(segment.id)
                    }

                    if !normalizedDraftText.isEmpty {
                        TranscriptBrowserDraftCard(text: normalizedDraftText)
                            .id("draft")
                    }

                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomAnchorID)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.trailing, transcriptBodyTrailingInset)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func segmentMatchesSearch(_ segment: LiveTranscriptSegment) -> Bool {
        guard !normalizedSearchQuery.isEmpty else { return false }
        return segment.text.localizedCaseInsensitiveContains(normalizedSearchQuery)
    }

    private func searchMatchSegmentIDs(in segments: [LiveTranscriptSegment]) -> [Int] {
        guard !normalizedSearchQuery.isEmpty else { return [] }

        return segments.compactMap { segment in
            segmentMatchesSearch(segment) ? segment.id : nil
        }
    }

    private func activeSearchSegmentID(from searchMatches: [Int]) -> Int? {
        guard let selectedSearchMatchIndex else { return nil }
        guard searchMatches.indices.contains(selectedSearchMatchIndex) else { return nil }
        return searchMatches[selectedSearchMatchIndex]
    }

    private func searchStatusText(for searchMatches: [Int]) -> String {
        guard !searchMatches.isEmpty else {
            return "No matches"
        }

        if let selectedSearchMatchIndex, searchMatches.indices.contains(selectedSearchMatchIndex) {
            return "Match \(selectedSearchMatchIndex + 1) of \(searchMatches.count). Press Enter to jump upward."
        }

        if searchMatches.count == 1 {
            return "1 match. Press Enter to jump to it."
        }

        return "\(searchMatches.count) matches. Press Enter to jump upward."
    }

    private func jumpToPreviousSearchMatch(
        using proxy: ScrollViewProxy,
        searchMatches: [Int]
    ) {
        guard !searchMatches.isEmpty else {
            NSSound.beep()
            return
        }

        let nextIndex: Int
        if let selectedSearchMatchIndex, searchMatches.indices.contains(selectedSearchMatchIndex) {
            nextIndex = selectedSearchMatchIndex == 0 ? searchMatches.count - 1 : selectedSearchMatchIndex - 1
        } else {
            nextIndex = searchMatches.count - 1
        }

        selectedSearchMatchIndex = nextIndex

        withAnimation(.easeOut(duration: 0.18)) {
            proxy.scrollTo(searchMatches[nextIndex], anchor: .center)
        }
    }

    private func handleHover(_ isHovering: Bool, for segment: LiveTranscriptSegment) {
        withAnimation(.easeOut(duration: 0.18)) {
            if isHovering {
                hoveredSegmentID = segment.id
            } else if hoveredSegmentID == segment.id {
                hoveredSegmentID = nil
            }
        }

        guard isHovering else { return }
        guard isTranslationEnabled else { return }
        guard translatedTextBySegmentID[segment.id] == nil else { return }
        guard pendingTranslationSegment?.id != segment.id else { return }
        guard let translationSourceLanguage else {
            failedTranslationIDs.insert(segment.id)
            return
        }

        let translationTargetLanguage = AppSettingsTranslationSupport.language(
            from: translationTargetLanguageCode
        )

        if translationSourceLanguage.minimalIdentifier == translationTargetLanguage.minimalIdentifier {
            translatedTextBySegmentID[segment.id] = segment.text
            failedTranslationIDs.remove(segment.id)
            return
        }

        failedTranslationIDs.remove(segment.id)
        pendingTranslationSegment = segment

        if var translationConfiguration {
            translationConfiguration.invalidate()
            self.translationConfiguration = translationConfiguration
        } else {
            translationConfiguration = TranslationSession.Configuration(
                source: translationSourceLanguage,
                target: translationTargetLanguage
            )
        }
    }

    private func invalidateTranslationRequest(clearCachedTranslations: Bool = false) {
        translationConfiguration?.invalidate()
        translationConfiguration = nil
        pendingTranslationSegment = nil

        if clearCachedTranslations {
            translatedTextBySegmentID.removeAll()
            failedTranslationIDs.removeAll()
        }
    }

    private func copyText(for segment: LiveTranscriptSegment) {
        let copyText: String
        if isTranslationEnabled, let translatedText = translatedTextBySegmentID[segment.id] {
            copyText = translatedText
        } else {
            copyText = segment.text
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(copyText, forType: .string)

        withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
            copyingSegmentID = segment.id
            copiedBadgeSegmentID = segment.id
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(420))
            withAnimation(.easeOut(duration: 0.22)) {
                copyingSegmentID = nil
            }

            try? await Task.sleep(for: .milliseconds(880))
            withAnimation(.easeOut(duration: 0.18)) {
                if copiedBadgeSegmentID == segment.id {
                    copiedBadgeSegmentID = nil
                }
            }
        }
    }

    private func performBottomScroll(using proxy: ScrollViewProxy) {
        withTransaction(Transaction(animation: nil)) {
            proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
        }
    }

    private func requestAutoScroll() {
        autoScrollRequestID += 1
    }

    private func statusBlock(_ status: TranscriptBrowserStatus) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: status.systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(status.tint)
                .frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 6) {
                Text(status.title)
                    .font(.subheadline.weight(.semibold))

                Text(status.message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(status.tint.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(status.tint.opacity(0.12))
        )
    }
}

private struct TranscriptBrowserSegmentCard: View {
    let segment: LiveTranscriptSegment
    let translatedText: String?
    let translationEnabled: Bool
    let translationTargetDisplayName: String
    let searchQuery: String
    let isSearchMatch: Bool
    let isActiveSearchMatch: Bool
    let isHovered: Bool
    let isTranslating: Bool
    let translationFailed: Bool
    let isCopying: Bool
    let showsCopiedBadge: Bool
    let onHover: (Bool) -> Void
    let onCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Text(highlightedSegmentText)
                    .font(.body)
                    .foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    if showsCopiedBadge {
                        Label("Copied", systemImage: "doc.on.clipboard.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    } else if isHovered {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
            }

            if isHovered && showsSupplementaryState {
                Divider()

                if let translatedText, !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Translation")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Text(translatedText)
                            .font(.subheadline)
                            .foregroundStyle(Color.primary.opacity(0.88))
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                } else if isTranslating {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)

                        Text("Translating to \(translationTargetDisplayName)…")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .transition(.opacity)
                } else if translationFailed {
                    Text("\(translationTargetDisplayName) translation is unavailable for this phrase right now.")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(cardBorder)
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(isHovered ? 0.08 : 0.03), radius: isHovered ? 18 : 10, y: isHovered ? 8 : 4)
        .animation(.spring(response: 0.26, dampingFraction: 0.82), value: isHovered)
        .animation(.easeOut(duration: 0.18), value: isCopying)
        .onHover(perform: onHover)
        .onTapGesture(perform: onCopy)
    }

    private var highlightedSegmentText: AttributedString {
        var attributed = AttributedString(segment.text)
        guard !searchQuery.isEmpty else { return attributed }

        let pattern = NSRegularExpression.escapedPattern(for: searchQuery)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return attributed
        }

        let nsRange = NSRange(location: 0, length: (segment.text as NSString).length)
        let matches = regex.matches(in: segment.text, options: [], range: nsRange)
        let highlightColor = isActiveSearchMatch
            ? Color.accentColor.opacity(0.30)
            : Color.accentColor.opacity(0.14)

        for match in matches.reversed() {
            guard let range = Range(match.range, in: segment.text) else { continue }
            guard let lowerBound = AttributedString.Index(range.lowerBound, within: attributed) else { continue }
            guard let upperBound = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            attributed[lowerBound..<upperBound].backgroundColor = highlightColor
        }

        return attributed
    }

    private var cardBackground: Color {
        if isCopying {
            return Color.accentColor.opacity(0.20)
        }

        if isHovered {
            return Color.accentColor.opacity(0.08)
        }

        if isActiveSearchMatch {
            return Color.accentColor.opacity(0.12)
        }

        if isSearchMatch {
            return Color.accentColor.opacity(0.05)
        }

        return Color.primary.opacity(0.045)
    }

    private var cardBorder: Color {
        if isCopying {
            return Color.accentColor.opacity(0.36)
        }

        if isHovered || isActiveSearchMatch {
            return Color.accentColor.opacity(0.28)
        }

        if isSearchMatch {
            return Color.accentColor.opacity(0.14)
        }

        return Color.primary.opacity(0.08)
    }

    private var showsSupplementaryState: Bool {
        guard translationEnabled else { return false }

        if let translatedText, !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }

        return isTranslating || translationFailed
    }
}

private struct TranscriptBrowserDraftCard: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 3)

            VStack(alignment: .leading, spacing: 4) {
                Text("Listening")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .italic()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.12))
        )
    }
}
