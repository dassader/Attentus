
import Foundation
import SwiftUI

enum HistoryDateFilter: String, CaseIterable, Identifiable {
    case day
    case week
    case month
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day:
            "Day"
        case .week:
            "Week"
        case .month:
            "Month"
        case .custom:
            "Custom"
        }
    }
}

struct HistoryEmptyStateContent {
    let title: String
}

enum HistorySearchField: Hashable {
    case title
    case notes
    case transcript
    case systemNote
}

struct HistorySessionSearchResult: Identifiable {
    let session: AudioCapture
    let matchedFields: Set<HistorySearchField>
    let highlightedTitle: AttributedString
    let highlightedNotesPreview: AttributedString?
    let transcriptContext: AttributedString?

    var id: UUID { session.id }
}

enum HistorySessionFilter {
    static func defaultCustomStartDate(relativeTo now: Date = Date()) -> Date {
        Calendar.autoupdatingCurrent.date(byAdding: .day, value: -6, to: now) ?? now
    }

    static func normalizedCustomRange(
        startDate: Date,
        endDate: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> ClosedRange<Date> {
        let lowerDate = min(startDate, endDate)
        let upperDate = max(startDate, endDate)
        let start = calendar.startOfDay(for: lowerDate)
        let endOfDay = calendar.date(
            byAdding: DateComponents(day: 1, second: -1),
            to: calendar.startOfDay(for: upperDate)
        ) ?? upperDate

        return start ... endOfDay
    }

    static func applyDateFilter(
        to sessions: [AudioCapture],
        selectedFilter: HistoryDateFilter,
        customStartDate: Date,
        customEndDate: Date,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> [AudioCapture] {
        sessions.filter { session in
            switch selectedFilter {
            case .day:
                let start = calendar.startOfDay(for: now)
                let end = calendar.date(byAdding: DateComponents(day: 1, second: -1), to: start) ?? now
                return (start ... end).contains(session.startedAt)
            case .week:
                let startBase = calendar.date(byAdding: .day, value: -6, to: now) ?? now
                let start = calendar.startOfDay(for: startBase)
                let end = calendar.date(
                    byAdding: DateComponents(day: 1, second: -1),
                    to: calendar.startOfDay(for: now)
                ) ?? now
                return (start ... end).contains(session.startedAt)
            case .month:
                let startBase = calendar.date(byAdding: .day, value: -29, to: now) ?? now
                let start = calendar.startOfDay(for: startBase)
                let end = calendar.date(
                    byAdding: DateComponents(day: 1, second: -1),
                    to: calendar.startOfDay(for: now)
                ) ?? now
                return (start ... end).contains(session.startedAt)
            case .custom:
                return normalizedCustomRange(
                    startDate: customStartDate,
                    endDate: customEndDate,
                    calendar: calendar
                )
                .contains(session.startedAt)
            }
        }
    }

    static func applySearch(
        to sessions: [AudioCapture],
        searchQuery: String,
        transcriptContextCharacterCount: Int
    ) -> [HistorySessionSearchResult] {
        let normalizedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalizedQuery.count >= 2 else {
            return sessions.map { session in
                HistorySessionSearchResult(
                    session: session,
                    matchedFields: [],
                    highlightedTitle: AttributedString(session.title),
                    highlightedNotesPreview: session.userNotesPreviewText.map(AttributedString.init),
                    transcriptContext: nil
                )
            }
        }

        return sessions.compactMap {
            searchResult(
                for: $0,
                normalizedQuery: normalizedQuery,
                transcriptContextCharacterCount: transcriptContextCharacterCount
            )
        }
    }

    static func summaryText(totalCount: Int, filteredCount: Int) -> String {
        switch filteredCount {
        case 0:
            return totalCount == 0 ? "No recordings" : "0 recordings shown"
        case 1:
            return totalCount == 1 ? "1 recording" : "1 of \(totalCount) recordings"
        default:
            return filteredCount == totalCount ? "\(filteredCount) recordings" : "\(filteredCount) of \(totalCount) recordings"
        }
    }

    static func emptyState(
        totalSessions: Int,
        timeFilteredCount: Int,
        selectedFilter: HistoryDateFilter
    ) -> HistoryEmptyStateContent {
        if totalSessions == 0 {
            return HistoryEmptyStateContent(
                title: "No recordings yet"
            )
        }

        if timeFilteredCount == 0 {
            return HistoryEmptyStateContent(
                title: "No recordings in this period"
            )
        }

        return HistoryEmptyStateContent(
            title: "Nothing matches this search"
        )
    }

    private static func searchResult(
        for session: AudioCapture,
        normalizedQuery: String,
        transcriptContextCharacterCount: Int
    ) -> HistorySessionSearchResult? {
        var matchedFields = Set<HistorySearchField>()

        let titleMatches = contains(normalizedQuery, in: session.title)
        if titleMatches {
            matchedFields.insert(.title)
        }

        let notesPreviewText = session.userNotesPreviewText
        let notesMatch = notesPreviewText.map { contains(normalizedQuery, in: $0) } ?? false
        if notesMatch {
            matchedFields.insert(.notes)
        }

        let transcriptText = trimmedNonEmpty(session.resolvedTranscriptText)
        let transcriptMatch = transcriptText.map { contains(normalizedQuery, in: $0) } ?? false
        if transcriptMatch {
            matchedFields.insert(.transcript)
        }

        let systemNoteText = trimmedNonEmpty(session.note)
        let systemNoteMatch = systemNoteText.map { contains(normalizedQuery, in: $0) } ?? false
        if systemNoteMatch {
            matchedFields.insert(.systemNote)
        }

        guard !matchedFields.isEmpty else { return nil }

        return HistorySessionSearchResult(
            session: session,
            matchedFields: matchedFields,
            highlightedTitle: highlightedText(session.title, query: titleMatches ? normalizedQuery : nil),
            highlightedNotesPreview: notesPreviewText.map {
                highlightedText($0, query: notesMatch ? normalizedQuery : nil)
            },
            transcriptContext: transcriptMatch
                ? transcriptContextPreview(
                    for: transcriptText ?? "",
                    normalizedQuery: normalizedQuery,
                    transcriptContextCharacterCount: transcriptContextCharacterCount
                )
                : nil
        )
    }

    private static func transcriptContextPreview(
        for transcriptText: String,
        normalizedQuery: String,
        transcriptContextCharacterCount: Int
    ) -> AttributedString? {
        guard let snippet = transcriptContextSnippet(
            for: transcriptText,
            normalizedQuery: normalizedQuery,
            transcriptContextCharacterCount: transcriptContextCharacterCount
        ) else {
            return nil
        }

        return highlightedText(snippet, query: normalizedQuery)
    }

    private static func transcriptContextSnippet(
        for transcriptText: String,
        normalizedQuery: String,
        transcriptContextCharacterCount: Int
    ) -> String? {
        let trimmedTranscript = transcriptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTranscript.isEmpty else { return nil }

        let targetCharacterCount = max(
            AppSettingsRanges.historyTranscriptContextCharacterCount.lowerBound,
            transcriptContextCharacterCount
        )

        var sentences: [String] = []
        var matchingSentenceIndex: Int?

        trimmedTranscript.enumerateSubstrings(
            in: trimmedTranscript.startIndex..<trimmedTranscript.endIndex,
            options: [.bySentences, .substringNotRequired]
        ) { _, range, _, _ in
            let sentence = String(trimmedTranscript[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sentence.isEmpty else { return }

            if matchingSentenceIndex == nil, contains(normalizedQuery, in: sentence) {
                matchingSentenceIndex = sentences.count
            }

            sentences.append(sentence)
        }

        if let matchingSentenceIndex {
            var lowerBound = matchingSentenceIndex
            var upperBound = matchingSentenceIndex
            var currentLength = sentences[matchingSentenceIndex].count
            var shouldExpandLeft = true

            while currentLength < targetCharacterCount && (lowerBound > 0 || upperBound < sentences.count - 1) {
                if shouldExpandLeft, lowerBound > 0 {
                    lowerBound -= 1
                    currentLength += sentences[lowerBound].count + 1
                } else if upperBound < sentences.count - 1 {
                    upperBound += 1
                    currentLength += sentences[upperBound].count + 1
                } else if lowerBound > 0 {
                    lowerBound -= 1
                    currentLength += sentences[lowerBound].count + 1
                }

                shouldExpandLeft.toggle()
            }

            var context = sentences[lowerBound...upperBound].joined(separator: " ")

            if lowerBound > 0 {
                context = "… \(context)"
            }

            if upperBound < sentences.count - 1 {
                context += " …"
            }

            return context
        }

        return fallbackExcerpt(
            for: trimmedTranscript,
            normalizedQuery: normalizedQuery,
            transcriptContextCharacterCount: targetCharacterCount
        )
    }

    private static func fallbackExcerpt(
        for text: String,
        normalizedQuery: String,
        transcriptContextCharacterCount: Int
    ) -> String? {
        let nsText = text as NSString
        let range = nsText.range(of: normalizedQuery, options: [.caseInsensitive, .diacriticInsensitive])
        guard range.location != NSNotFound else { return nil }

        let contextLength = max(40, transcriptContextCharacterCount / 2)
        let lowerBound = max(0, range.location - contextLength)
        let upperBound = min(nsText.length, range.location + range.length + contextLength)
        var excerpt = nsText.substring(with: NSRange(location: lowerBound, length: upperBound - lowerBound))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if lowerBound > 0 {
            excerpt = "… \(excerpt)"
        }

        if upperBound < nsText.length {
            excerpt += " …"
        }

        return excerpt
    }

    private static func highlightedText(_ text: String, query: String?) -> AttributedString {
        var attributed = AttributedString(text)
        guard let query, !query.isEmpty else { return attributed }

        let pattern = NSRegularExpression.escapedPattern(for: query)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return attributed
        }

        let nsRange = NSRange(location: 0, length: (text as NSString).length)
        let matches = regex.matches(in: text, options: [], range: nsRange)

        for match in matches.reversed() {
            guard let range = Range(match.range, in: text) else { continue }
            guard let lowerBound = AttributedString.Index(range.lowerBound, within: attributed) else { continue }
            guard let upperBound = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            attributed[lowerBound..<upperBound].backgroundColor = Color.accentColor.opacity(0.18)
        }

        return attributed
    }

    private static func contains(_ normalizedQuery: String, in text: String) -> Bool {
        text.lowercased().contains(normalizedQuery)
    }

    private static func trimmedNonEmpty(_ text: String?) -> String? {
        guard let text else { return nil }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
