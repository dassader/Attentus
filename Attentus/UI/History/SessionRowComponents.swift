import SwiftUI

struct SessionRowMetadataStrip: View {
    let metadataItems: [SessionRowMetadataItem]
    let statusIndicator: SessionRowIndicator
    let transcriptIndicator: SessionRowIndicator?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(metadataItems) { item in
                    Label(item.text, systemImage: item.systemImage)
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                SessionRowIndicatorView(indicator: statusIndicator)

                if let transcriptIndicator {
                    SessionRowIndicatorView(indicator: transcriptIndicator)
                }
            }
        }
    }
}

struct SessionRowRecognitionProgressView: View {
    let progress: SavedTranscriptionProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.badge.magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.blue)

                Text(progress.message)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text(progress.percentText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: progress.clampedFraction)
                .progressViewStyle(.linear)
                .tint(.blue)
        }
        .padding(.top, 2)
    }
}

struct SessionRowNotesPreview: View {
    let text: AttributedString?
    let onTap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let text {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Click to edit notes...")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.leading, 2)
        .padding(.trailing, 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

struct SessionRowTranscriptContextView: View {
    let transcriptContext: AttributedString

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "text.document.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.blue)

                Text("Transcript Match")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text(transcriptContext)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.accentColor.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.12))
        )
    }
}

private struct SessionRowIndicatorView: View {
    let indicator: SessionRowIndicator

    var body: some View {
        Image(systemName: indicator.systemImage)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(indicator.tint)
            .frame(width: 14, height: 14)
            .help(indicator.helpText)
    }
}
