import SwiftUI

/// A listening and reading surface over the saved transcript. Detail owns the audio session.
struct Reader: View {
    let speech: Speech
    let player: SpeechPlayer
    let close: () -> Void
    let jump: (TimeInterval) -> Void

    @Environment(\.words) private var t
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @ScaledMetric(relativeTo: .body) private var baseSize: CGFloat = 21
    @AppStorage("reader.tone") private var tone: PageTone = .day
    @AppStorage("reader.size") private var sizeStep = 0
    @State private var showOptions = false
    @State private var visible: TimeInterval?
    @State private var active: TimeInterval?
    @State private var following = true

    private var placeKey: String { "reader.place." + speech.id.uuidString }
    private var size: CGFloat { baseSize * CGFloat(21 + min(6, max(-2, sizeStep)) * 2) / 21 }

    var body: some View {
        VStack(spacing: 0) {
            header
            if showOptions { options }
            divider
            pages
            if !following && player.isPlaying {
                Button(action: resumeFollowing) {
                    Label(t("Follow playback", "കേൾക്കുന്ന ഭാഗത്തേക്ക്"), systemImage: "waveform")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44).padding(.horizontal, 17)
                        .foregroundStyle(tone.paper)
                        .background(tone.accent, in: Capsule())
                }.padding(.vertical, 6)
            }
            divider
            ReaderPlayback(player: player, paragraphs: speech.paragraphs, tone: tone,
                           listen: listen, changed: playbackChanged)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tone.paper.ignoresSafeArea())
        .foregroundStyle(tone.ink)
        .buttonStyle(.plain)
        .tint(tone.accent)
        .preferredColorScheme(tone == .night ? .dark : .light)
        .environment(\.colorScheme, tone == .night ? .dark : .light)
        .onAppear {
            if player.isPlaying {
                visible = speech.paragraphs.start(at: player.position)
            } else if let saved = UserDefaults.standard.object(forKey: placeKey) as? Double,
                      speech.paragraphs.contains(where: { $0.start == saved }) {
                visible = saved
            }
        }
        .onDisappear(perform: savePlace)
        .onChange(of: phase) { _, value in
            if value == .background { savePlace() }
        }
        .accessibilityAction(.escape, close)
    }

    private var divider: some View {
        Rectangle().fill(tone.ink.opacity(0.13)).frame(height: 0.75)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Image(systemName: "chevron.left").font(.headline)
                    .frame(width: 46, height: 46).contentShape(Rectangle())
            }.accessibilityLabel(t("Close reader", "വായന അവസാനിപ്പിക്കുക"))
            Spacer(minLength: 0)
            Label(t("Reader", "വായന"), systemImage: "book")
                .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Button { showOptions.toggle() } label: {
                Image(systemName: showOptions ? "checkmark" : "textformat.size")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 46, height: 46)
                    .background(tone.accent.opacity(0.09), in: Circle())
            }.accessibilityLabel(showOptions ? t("Done", "കഴിഞ്ഞു") : t("Reading settings", "വായനാക്രമീകരണങ്ങൾ"))
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .foregroundStyle(tone.accent)
    }

    private var options: some View {
        VStack(spacing: 8) {
            HStack {
                Button { sizeStep -= 1 } label: {
                    Image(systemName: "minus").frame(width: 52, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(t("Smaller text", "അക്ഷരം ചെറുതാക്കുക")).disabled(sizeStep <= -2)
                Spacer()
                Text("അ").font(.system(size: min(33, size), weight: .medium))
                    .accessibilityLabel(t("Text size", "അക്ഷരവലുപ്പം"))
                    .accessibilityValue("\(Int(size.rounded()))")
                Spacer()
                Button { sizeStep += 1 } label: {
                    Image(systemName: "plus").frame(width: 52, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(t("Larger text", "അക്ഷരം വലുതാക്കുക")).disabled(sizeStep >= 6)
            }
            .background(tone.ink.opacity(0.06), in: Capsule())
            HStack(spacing: 8) {
                ForEach(PageTone.allCases, id: \.self) { choice in
                    Button { tone = choice } label: {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 5) {
                                if choice == tone { Image(systemName: "checkmark") }
                                Text(choice.name(t))
                            }.fixedSize()
                            Image(systemName: choice.symbol)
                        }
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(choice.ink)
                        .background(choice.paper, in: Capsule())
                        .overlay(Capsule().strokeBorder(choice == tone ? tone.accent : tone.ink.opacity(0.15),
                                                         lineWidth: choice == tone ? 2 : 1))
                    }
                    .accessibilityLabel(choice.name(t))
                    .accessibilityAddTraits(choice == tone ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private var pages: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                frontispiece.id(-1.0)
                ForEach(speech.paragraphs) { paragraph in
                    passage(paragraph).id(paragraph.start)
                }
            }
            .scrollTargetLayout()
            .padding(.bottom, 48)
        }
        .scrollPosition(id: $visible, anchor: .top)
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSScrollView.willStartLiveScrollNotification)) { _ in
            if player.isPlaying { following = false }
        }
        #else
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in
            if player.isPlaying { following = false }
        })
        #endif
    }

    private var frontispiece: some View {
        VStack(spacing: 10) {
            Text(t.title(speech)).font(.display(.largeTitle))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center).padding(.horizontal, 24)
                .accessibilityAddTraits(.isHeader)
            Text(t.date(speech.date) + "  ·  " + speech.duration.clock)
                .font(.subheadline).foregroundStyle(tone.muted)
                .multilineTextAlignment(.center).padding(.horizontal, 20)
            Image.swaramLandscape.resizable().scaledToFill()
                .frame(height: 96).clipped()
                .saturation(tone == .day ? 1 : 0.55)
                .opacity(tone == .night ? 0.54 : 1)
                .mask(LinearGradient(colors: [.clear, .black, .black, .clear],
                                     startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24).padding(.bottom, 6)
    }

    private func passage(_ paragraph: TranscriptSegment) -> some View {
        let highlighted = active == paragraph.start && player.isPlaying
        return Button { listen(paragraph.start) } label: {
            Text(paragraph.text)
                .font(.system(size: size, design: .serif))
                .lineSpacing(size * 0.4)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 25).padding(.vertical, size * 0.62)
                .contentShape(Rectangle())
                .background {
                    if highlighted {
                        tone.accent.opacity(0.075)
                        Capsule().fill(tone.accent).frame(width: 3)
                            .padding(.vertical, 12).padding(.leading, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
        }
        .accessibilityHint(t("Listen from ", "ഇവിടെ നിന്ന് കേൾക്കുക ") + paragraph.start.clock)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    private func savePlace() {
        guard let visible else { return }
        if visible >= 0 {
            UserDefaults.standard.set(visible, forKey: placeKey)
        } else {
            UserDefaults.standard.removeObject(forKey: placeKey)
        }
    }

    private func listen(_ seconds: TimeInterval) {
        following = true
        jump(seconds)
    }

    private func playbackChanged(_ start: TimeInterval?) {
        active = start
        if following && player.isPlaying { resumeFollowing() }
    }

    private func resumeFollowing() {
        following = true
        guard let active else { return }
        withAnimation(reducedMotion ? nil : .easeInOut(duration: 0.28)) {
            visible = active
        }
    }
}

/// Isolate frequent audio progress updates from the long-form text layout.
private struct ReaderPlayback: View {
    let player: SpeechPlayer
    let paragraphs: [TranscriptSegment]
    let tone: PageTone
    let listen: (TimeInterval) -> Void
    let changed: (TimeInterval?) -> Void
    @Environment(\.words) private var t

    var body: some View {
        HStack(spacing: 16) {
            Button {
                if player.isPlaying { player.pause() }
                else { listen(player.position >= player.duration ? 0 : player.position) }
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 50, height: 50).foregroundStyle(tone.paper)
                    .background(tone.accent, in: Circle())
            }.accessibilityLabel(player.isPlaying ? t("Pause", "ഇടവേള") : t("Play", "കേൾക്കുക"))
            VStack(spacing: 0) {
                Slider(value: Binding(get: { player.position }, set: { player.seek(to: $0) }),
                       in: 0...max(player.duration, 0.01))
                    .accessibilityLabel(t("Playback position", "കേൾക്കുന്ന സമയം"))
                    .accessibilityValue(player.position.clock)
                HStack {
                    Text(player.position.clock)
                    Spacer()
                    Text(player.duration.clock)
                }
                .font(.footnote.monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(tone.muted)
            }
        }
        .disabled(player.duration <= 0)
        .padding(.horizontal, 22).padding(.vertical, 12)
        .onChange(of: player.isPlaying ? paragraphs.start(at: player.position) : nil, initial: true) { _, start in
            changed(start)
        }
    }

}

private extension Array where Element == TranscriptSegment {
    func start(at seconds: TimeInterval) -> TimeInterval? {
        var low = 0, high = count
        while low < high {
            let mid = low + (high - low) / 2
            if self[mid].start <= seconds { low = mid + 1 }
            else { high = mid }
        }
        return low == 0 ? nil : self[low - 1].start
    }
}

private enum PageTone: String, CaseIterable {
    case day, sepia, night

    var symbol: String {
        switch self {
        case .day: "sun.max"
        case .sepia: "book"
        case .night: "moon"
        }
    }

    func name(_ t: Language) -> String {
        switch self {
        case .day: t("Day", "പകൽ")
        case .sepia: t("Sepia", "സെപിയ")
        case .night: t("Night", "രാത്രി")
        }
    }

    var paper: Color {
        switch self {
        case .day: Ink.paper
        case .sepia: Color(red: 0.965, green: 0.898, blue: 0.777)
        case .night: Color(red: 0.047, green: 0.121, blue: 0.126)
        }
    }

    var ink: Color {
        switch self {
        case .day: Ink.main
        case .sepia: Color(red: 0.258, green: 0.164, blue: 0.115)
        case .night: Color(red: 0.943, green: 0.919, blue: 0.84)
        }
    }

    var accent: Color {
        switch self {
        case .day: Ink.jade
        case .sepia: Color(red: 0.491, green: 0.243, blue: 0.121)
        case .night: Color(red: 0.477, green: 0.849, blue: 0.753)
        }
    }

    var muted: Color { ink.opacity(0.75) }
}
