import SwiftUI

/// Quotes keep their original paragraph timestamps. A generated English
/// paragraph is visually separate from the supporting audio passages.
struct SummaryView: View {
    let overview: SpeechOverview
    let jump: (TimeInterval) -> Void
    @Environment(\.words) private var t
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var expanded = false

    private var canExpand: Bool {
        overview.passages.count > 1 || overview.prose != nil ||
        (overview.passages.first?.text.count ?? 0) > 92
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "text.quote").foregroundStyle(Ink.rust).accessibilityHidden(true)
                Text(t("Summary", "സംഗ്രഹം")).font(.display(.title3)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            if let prose = overview.prose {
                Text(prose).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                Label(t("Apple Intelligence", "ആപ്പിൾ ഇന്റലിജൻസ്"), systemImage: "sparkles")
                    .font(.footnote).foregroundStyle(Ink.muted)
            }
            if expanded || overview.prose == nil {
                ForEach(overview.passages.prefix(expanded ? overview.passages.count : 1)) { passage in
                    if passage.start != overview.passages.first?.start || overview.prose != nil {
                        Hairline().padding(.vertical, 4)
                    }
                    quote(passage)
                }
            }
            if canExpand {
                Button {
                    withAnimation(reducedMotion ? nil : .easeOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(expanded ? t("Show less", "ചുരുക്കുക") :
                                (overview.prose == nil ? t("Full summary", "മുഴുവൻ സംഗ്രഹം") :
                                    t("Listen to excerpts", "ഭാഗങ്ങൾ കേൾക്കുക")))
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.jade)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }.padding(.bottom, -8)
            }
        }
        .padding(16)
        .background(Ink.wash, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
    }

    private func quote(_ passage: TranscriptSegment) -> some View {
        Button { jump(passage.start) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(passage.text).font(.body).lineSpacing(5)
                    .lineLimit(expanded || !canExpand ? nil : 4)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Image(systemName: "play.fill").font(.caption2)
                    Text(passage.start.clock).font(.footnote.monospacedDigit().weight(.semibold))
                }.foregroundStyle(Ink.jade)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }
        .accessibilityHint(t("Play this passage", "ഈ ഭാഗം കേൾക്കുക"))
    }
}
