import SwiftUI
import UniformTypeIdentifiers

struct Home: View {
    let studio: Studio
    @Binding var language: Language
    @Environment(\.words) private var t
    @State private var preferences = false
    @State private var picking = false
    @State private var searching = false
    @State private var search = ""
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        if !searching {
                            header
                            RecordScene(width: geometry.size.width,
                                        busy: studio.audio.state == .requesting || !studio.ready) {
                                Task { await studio.record() }
                            }
                            .disabled(!studio.ready || studio.importing || studio.audio.state != .idle)
                            .padding(.bottom, 24)
                            if let minutes = studio.audio.lowStorageMinutes {
                                StorageWarning(minutes: minutes).padding(.horizontal, 20).padding(.bottom, 16)
                            }
                        }
                        library.padding(.horizontal, 22).padding(.bottom, 30)
                    }
                    .frame(width: geometry.size.width)
                    .id("home")
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: searching) { _, _ in proxy.scrollTo("home", anchor: .top) }
                .onChange(of: studio.selected) { _, selected in
                    if selected != nil { focused = false }
                }
            }
        }
        .page()
        .sheet(isPresented: $preferences) {
            Preferences(language: $language)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { result in
            Task { await studio.accept(result) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Mark()
            Text("Swaram").font(.system(size: 34, weight: .semibold, design: .serif)).tracking(-1.1)
            Spacer()
            Button { preferences = true } label: { RoundSymbol(name: "gearshape") }
                .accessibilityLabel(t("Settings", "ക്രമീകരണങ്ങൾ"))
        }
        .padding(.horizontal, 22).padding(.top, 11).padding(.bottom, 9)
    }

    private var library: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Hairline().padding(.bottom, 17)
            if searching {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                    TextField(t("Find a speech", "പ്രസംഗം തിരയുക"), text: $search)
                        .textFieldStyle(.plain).focused($focused)
                        .onAppear { focused = true }
                    Button(t("Done", "കഴിഞ്ഞു")) { searching = false; search = "" }
                        .foregroundStyle(Ink.jade).frame(minHeight: 44)
                }.font(.body).padding(.bottom, 10)
            } else {
                HStack(spacing: 8) {
                    Text(t("My speeches", "പ്രസംഗങ്ങൾ")).font(.display(.title2))
                    Spacer()
                    if !studio.speeches.isEmpty {
                        Button { searching = true } label: { RoundSymbol(name: "magnifyingglass") }
                            .accessibilityLabel(t("Search transcripts and titles", "പ്രസംഗം തിരയുക"))
                        Button { picking = true } label: { RoundSymbol(name: "square.and.arrow.down") }
                            .accessibilityLabel(t("Import audio", "ഓഡിയോ ചേർക്കുക"))
                            .disabled(studio.importing)
                    }
                }.padding(.bottom, 9)
            }

            if studio.importing {
                ProgressView(t("Saving audio…", "ഓഡിയോ സൂക്ഷിക്കുന്നു…"))
                    .frame(maxWidth: .infinity).padding(.vertical, 20)
            }
            if !studio.ready {
                if studio.openFailed {
                    Button(t("Open library", "ശേഖരം തുറക്കുക")) { Task { await studio.open() } }
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
            } else if studio.speeches.isEmpty && !studio.importing {
                empty
            } else {
                let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
                let results = studio.speeches.filter {
                    $0.matches(query) || t.title($0).localizedStandardContains(query)
                }
                if results.isEmpty && searching {
                    Text(t("No matching speeches", "പ്രസംഗങ്ങൾ കണ്ടെത്തിയില്ല"))
                        .foregroundStyle(Ink.muted).padding(.vertical, 20)
                }
                ForEach(results) { speech in
                    Button { studio.selected = speech.id } label: {
                        SpeechRow(speech: speech)
                    }
                    Hairline()
                }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Text(t("Your recordings and transcripts will appear here.",
                   "റെക്കോർഡിങ്ങുകളും അവയുടെ എഴുത്തുരൂപവും ഇവിടെ കാണാം."))
                .foregroundStyle(Ink.muted).font(.body).lineSpacing(3)
                .multilineTextAlignment(.center).frame(maxWidth: 270)
            Button { picking = true } label: {
                Label(t("Import audio", "ഓഡിയോ ചേർക്കുക"), systemImage: "square.and.arrow.down")
                    .font(.headline).foregroundStyle(Ink.jade)
                    .frame(minHeight: 46).padding(.horizontal, 20)
                    .background(Ink.wash, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }
}

struct RecordScene: View {
    let width: CGFloat
    let busy: Bool
    let start: () -> Void
    @Environment(\.words) private var t

    var body: some View {
        let height = min(width * 0.72, 348)
        let size = min(118, width * 0.29)
        VStack(spacing: 0) {
            ZStack {
                Image.swaramLandscape
                    .resizable()
                    .frame(width: width, height: height)
                    .mask(LinearGradient(stops: [
                        .init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                        .init(color: .black, location: 0.80), .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
                Button(action: start) {
                    ZStack {
                        Circle().fill(Ink.coral.opacity(0.13)).padding(-19)
                        Circle().stroke(Ink.rust.opacity(0.24), lineWidth: 1).padding(-19)
                        Circle().fill(.linearGradient(colors: [Color(red: 1, green: 0.41, blue: 0.22), Ink.coral],
                                                     startPoint: .top, endPoint: .bottom))
                            .shadow(color: Ink.rust.opacity(0.31), radius: 9, y: 6)
                        Circle().strokeBorder(Ink.paper.opacity(0.96), lineWidth: 4)
                        if busy {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "mic.fill").font(.system(size: size * 0.415)).foregroundStyle(.white)
                        }
                    }
                    .frame(width: size, height: size).contentShape(Circle())
                }
                .buttonStyle(PressToRecord())
                .accessibilityLabel(t("Record speech", "പ്രസംഗം റെക്കോർഡ് ചെയ്യുക"))
                .offset(y: -height * 0.047)
            }.frame(height: height)
            Button(action: start) {
                VStack(spacing: 8) {
                    Text(busy ? t("Getting ready…", "തയ്യാറാകുന്നു…") : t("Tap to record", "റെക്കോർഡ് ചെയ്യാൻ തൊടുക"))
                        .font(.system(.title2, weight: .semibold))
                    HStack(spacing: 6) {
                        Image(systemName: "waveform").font(.subheadline.weight(.semibold))
                        Text(t("Malayalam", "മലയാളം"))
                        Text("·")
                        Text(t("On device", "ഈ ഉപകരണത്തിൽ"))
                    }.font(.subheadline.weight(.medium)).foregroundStyle(Ink.muted)
                }.padding(.vertical, 5).contentShape(Rectangle())
            }.accessibilityHidden(true)
        }
    }
}

private struct PressToRecord: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct SpeechRow: View {
    let speech: Speech
    @Environment(\.words) private var t

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: "waveform")
                .font(.system(size: 22, weight: .medium)).foregroundStyle(Ink.jade)
                .frame(width: 47, height: 52)
                .background(Ink.wash, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 5) {
                Text(t.title(speech)).font(.headline).lineLimit(2)
                Text(t.date(speech.date)).font(.subheadline).foregroundStyle(Ink.muted)
                if let preview = speech.overview?.text ?? speech.paragraphs.first?.text {
                    Text(preview).lineLimit(1).font(.subheadline).foregroundStyle(Ink.muted)
                } else if speech.status == .pending {
                    Text(t("Transcribing…", "എഴുതുന്നു…")).font(.caption).foregroundStyle(Ink.jade)
                } else if case .failed = speech.status {
                    Text(t("Audio saved", "ഓഡിയോ സൂക്ഷിച്ചു")).font(.caption).foregroundStyle(Ink.rust)
                }
            }
            Spacer(minLength: 0)
            Text(speech.duration.clock).font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted)
            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Ink.muted)
        }.padding(.vertical, 17).contentShape(Rectangle())
    }
}
