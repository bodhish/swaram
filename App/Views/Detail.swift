import SwiftUI

struct Detail: View {
    let studio: Studio
    let speech: Speech
    @Environment(\.words) private var t
    @State private var player = SpeechPlayer()
    @State private var confirmDeletion = false
    @State private var renaming = false
    @State private var name = ""
    @State private var editing: TranscriptSegment?
    @State private var export: Export?
    @State private var exportTask: Task<Void, Never>?
    @State private var copied = false
    @State private var follow = true
    @State private var reading = false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 19).padding(.vertical, 9)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        title
                        if let overview = speech.overview {
                            SummaryView(overview: overview, jump: jump(to:))
                                .padding(.bottom, 18)
                        } else if studio.summarizing == speech.id {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text(t("Preparing summary…", "സംഗ്രഹം തയ്യാറാക്കുന്നു…"))
                            }.foregroundStyle(Ink.muted).padding(.bottom, 18)
                        }
                        Hairline().padding(.bottom, 12)
                        transcript
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 58)
                }
                .onChange(of: playingStart) { _, start in
                    guard follow, player.isPlaying, let start,
                          start != speech.paragraphs.first?.start else { return }
                    withAnimation { proxy.scrollTo(start, anchor: .center) }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 20).onChanged { _ in
                    if player.isPlaying { follow = false }
                })
                .overlay(alignment: .bottom) {
                    if player.isPlaying && !follow && !speech.paragraphs.isEmpty {
                        Button {
                            follow = true
                            withAnimation { proxy.scrollTo(playingStart ?? 0, anchor: .center) }
                        } label: {
                            Label(t("Follow playback", "കേൾക്കുന്ന ഭാഗം"), systemImage: "waveform")
                                .padding(12).foregroundStyle(.white).background(Ink.jade, in: Capsule())
                        }.padding(.bottom, 6)
                    }
                }
            }
            Hairline()
            PlayerControls(player: player, waveform: speech.waveform, report: { studio.issue = $0 })
                .padding(.horizontal, 22).padding(.vertical, 15)
        }
        .page()
        .allowsHitTesting(!reading)
        .accessibilityHidden(reading)
        .overlay {
            if reading {
                Reader(speech: speech, player: player, close: { reading = false }, jump: jump(to:))
                    .transition(.opacity)
            }
        }
        .animation(reducedMotion ? nil : .easeOut(duration: 0.2), value: reading)
        .onAppear {
            studio.requestOverview(speech.id)
            do { try player.load(studio.archive.audio(speech)) }
            catch { studio.issue = error.localizedDescription }
        }
        .onChange(of: player.issue) { _, message in
            if let message { studio.issue = message; player.issue = nil }
        }
        .onDisappear { player.stop(); exportTask?.cancel() }
        .alert(t("Rename speech", "പേര് മാറ്റുക"), isPresented: $renaming) {
            TextField(t("Title", "പേര്"), text: $name)
            Button(t("Cancel", "റദ്ദാക്കുക"), role: .cancel) {}
            Button(t("Save", "സൂക്ഷിക്കുക")) { studio.rename(speech.id, title: name) }
        }
        .confirmationDialog(t("Delete this speech?", "ഈ പ്രസംഗം നീക്കണോ?"),
                            isPresented: $confirmDeletion, titleVisibility: .visible) {
            Button(t("Delete speech", "നീക്കുക"), role: .destructive) {
                player.stop()
                studio.delete(speech.id)
            }
            Button(t("Cancel", "റദ്ദാക്കുക"), role: .cancel) {}
        } message: {
            Text(t("This permanently removes both the audio and transcript.",
                   "ഓഡിയോയും എഴുത്തുരൂപവും എന്നെന്നേക്കുമായി നീക്കം ചെയ്യും."))
        }
        .sheet(item: $editing) { segment in
            EditParagraph(segment: segment) { studio.correct(speech.id, start: segment.start, text: $0) }
        }
        #if os(iOS)
        .sheet(item: $export) { item in
            ShareSheet(export: item)
        }
        #endif
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { player.stop(); studio.selected = nil } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").font(.headline)
                    Text(t("Speeches", "പ്രസംഗങ്ങൾ")).font(.body.weight(.medium))
                }.foregroundStyle(Ink.jade).frame(minHeight: 44).contentShape(Rectangle())
            }
            Spacer()
            if exportTask != nil {
                ProgressView().controlSize(.small).frame(width: 44, height: 44)
            } else {
                Menu {
                    Button { share(.audio) } label: {
                        Label(t("Share audio", "ഓഡിയോ പങ്കിടുക"), systemImage: "waveform")
                    }
                    if !speech.paragraphs.isEmpty {
                        Button { share(.transcript) } label: {
                            Label(t("Share transcript", "എഴുത്ത് പങ്കിടുക"), systemImage: "doc.text")
                        }
                    }
                    if speech.overview != nil {
                        Button { share(.summary) } label: {
                            Label(t("Share summary", "സംഗ്രഹം പങ്കിടുക"), systemImage: "text.quote")
                        }
                    }
                } label: { RoundSymbol(name: "square.and.arrow.up") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(t("Share", "പങ്കിടുക"))
            }
            Menu {
                Button(action: rename) { Label(t("Rename", "പേര് മാറ്റുക"), systemImage: "pencil") }
                if let suggested = speech.overview?.title, let title = speech.title, title != suggested {
                    Button { studio.rename(speech.id, title: "") } label: {
                        Label(t("Use suggested title", "നിർദേശിച്ച തലക്കെട്ട് ഉപയോഗിക്കുക"), systemImage: "textformat")
                        Text(suggested)
                    }
                }
                if speech.overview != nil {
                    Button { studio.regenerateOverview(speech.id) } label: {
                        Label(t("Refresh summary", "സംഗ്രഹം പുതുക്കുക"), systemImage: "arrow.clockwise")
                    }.disabled(studio.summarizing == speech.id)
                }
                Button(role: .destructive) { confirmDeletion = true } label: {
                    Label(t("Delete speech", "പ്രസംഗം നീക്കുക"), systemImage: "trash")
                }
            } label: { RoundSymbol(name: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(t("More options", "കൂടുതൽ"))
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: rename) {
                Text(t.title(speech)).font(.display(.largeTitle))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }.accessibilityHint(t("Rename speech", "പേര് മാറ്റുക"))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    date.fixedSize()
                    Spacer(minLength: 0)
                    readButton.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) { date; readButton }
            }
        }.padding(.top, 10).padding(.bottom, 15)
    }

    private var date: some View {
        Text(t.date(speech.date)).font(.subheadline).foregroundStyle(Ink.muted)
    }

    @ViewBuilder private var readButton: some View {
        if !speech.paragraphs.isEmpty {
            Button { reading = true } label: {
                Label(t("Read", "വായിക്കുക"), systemImage: "book")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 9)
                    .background(Ink.jade, in: Capsule())
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel(t("Reading mode", "വായനാമോഡ്"))
        }
    }

    private var playingStart: TimeInterval? {
        speech.paragraphs.last(where: { $0.start <= player.position })?.start
    }

    @ViewBuilder
    private var transcript: some View {
        HStack {
            Text(t("Transcript", "എഴുത്തുരൂപം")).font(.display(.title2))
            Spacer()
            if speech.status == .ready {
                Button(action: copyText) {
                    Label(copied ? t("Copied", "പകർത്തി") : t("Copy", "പകർത്തുക"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Ink.jade)
                        .frame(minHeight: 44)
                }
            }
        }
        switch speech.status {
        case .pending:
            VStack(alignment: .leading, spacing: 13) {
                if studio.processing == speech.id {
                    ProgressView(value: studio.progress).tint(Ink.jade)
                    Text(t("Writing in Malayalam…", "മലയാളത്തിൽ എഴുതുന്നു…") + " \(Int(studio.progress * 100))%")
                } else {
                    Text(t("Waiting for the previous speech…", "മുൻ പ്രസംഗം പൂർത്തിയാകാൻ കാത്തിരിക്കുന്നു…"))
                }
                Label(t("Audio saved", "ഓഡിയോ സൂക്ഷിച്ചു"), systemImage: "checkmark.circle")
                    .foregroundStyle(Ink.muted).font(.subheadline)
            }.padding(.vertical, 26)
        case .failed(let reason):
            Text(reason).foregroundStyle(Ink.muted).padding(.vertical, 18)
            Button { studio.retry(speech.id) } label: {
                Label(t("Try again", "വീണ്ടും ശ്രമിക്കുക"), systemImage: "arrow.clockwise")
            }.buttonStyle(ActionStyle(primary: false))
        case .ready:
            let active = playingStart
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(speech.paragraphs) { item in
                    paragraph(item, active: active == item.start).id(item.start)
                }
            }
        }
    }

    private func paragraph(_ item: TranscriptSegment, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Button { jump(to: item.start) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: active && player.isPlaying ? "waveform" : "play.fill").font(.caption)
                        Text(item.start.clock).monospacedDigit().font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(active ? Ink.rust : Ink.jade)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(active ? Ink.coral.opacity(0.12) : Ink.wash, in: Capsule())
                    .frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel(t("Play from ", "ഇവിടെ നിന്ന് കേൾക്കുക ") + item.start.clock)
                Spacer()
                Button { player.pause(); editing = item } label: {
                    Image(systemName: "pencil").foregroundStyle(Ink.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(t("Edit paragraph", "തിരുത്തുക"))
            }
            Text(item.text).font(.title3).lineSpacing(7)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func rename() {
        name = t.title(speech)
        renaming = true
    }

    private func jump(to time: TimeInterval) {
        player.seek(to: time)
        follow = true
        do { try player.play() } catch { studio.issue = error.localizedDescription }
    }

    private func copyText() {
        #if os(iOS)
        UIPasteboard.general.string = speech.transcript
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(speech.transcript, forType: .string)
        #endif
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private func share(_ kind: Export.Kind) {
        guard exportTask == nil else { return }
        exportTask = Task {
            defer { exportTask = nil }
            do {
                let result = try await Export.prepare(kind, speech, title: t.title(speech),
                                                      source: studio.archive.audio(speech))
                if Task.isCancelled { result.discard(); return }
                #if os(iOS)
                export = result
                #else
                defer { result.discard() }
                let panel = NSSavePanel()
                panel.nameFieldStringValue = result.url.lastPathComponent
                if panel.runModal() == .OK, let url = panel.url {
                    try Data(contentsOf: result.url, options: .mappedIfSafe).write(to: url, options: .atomic)
                }
                #endif
            } catch is CancellationError { return }
            catch { studio.issue = error.localizedDescription }
        }
    }
}

private struct PlayerControls: View {
    let player: SpeechPlayer
    let waveform: [Double]?
    let report: (String) -> Void
    @Environment(\.words) private var t

    var body: some View {
        VStack(spacing: 2) {
            Group {
                if let waveform {
                    PlaybackWave(waveform: waveform, player: player)
                } else {
                    Slider(value: Binding(get: { player.position }, set: { player.seek(to: $0) }),
                           in: 0...max(player.duration, 0.01))
                }
            }
            .accessibilityLabel(t("Playback position", "കേൾക്കുന്ന സമയം"))
            .accessibilityValue(player.position.clock)
            HStack {
                Text(player.position.clock)
                Spacer()
                Text(player.duration.clock)
            }.font(.footnote.monospacedDigit()).foregroundStyle(Ink.muted)
            HStack(spacing: 0) {
                Color.clear.frame(width: 47, height: 1)
                Spacer(minLength: 0)
                Button { player.seek(to: player.position - 15) } label: {
                    Image(systemName: "gobackward.15").font(.title2).frame(width: 46, height: 52)
                }.accessibilityLabel(t("Back 15 seconds", "15 സെക്കൻഡ് പിന്നിലേക്ക്"))
                Spacer(minLength: 0)
                Button {
                    if player.isPlaying { player.pause() }
                    else { do { try player.play() } catch { report(error.localizedDescription) } }
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2).foregroundStyle(.white).frame(width: 62, height: 62)
                        .background(Ink.jade, in: Circle())
                }.accessibilityLabel(player.isPlaying ? t("Pause", "നിർത്തുക") : t("Play", "കേൾക്കുക"))
                Spacer(minLength: 0)
                Button { player.seek(to: player.position + 15) } label: {
                    Image(systemName: "goforward.15").font(.title2).frame(width: 46, height: 52)
                }.accessibilityLabel(t("Forward 15 seconds", "15 സെക്കൻഡ് മുന്നിലേക്ക്"))
                Spacer(minLength: 0)
                Button {
                    let speeds: [Float] = [1, 1.25, 1.5, 2, 0.75]
                    player.rate = speeds[((speeds.firstIndex(of: player.rate) ?? 0) + 1) % speeds.count]
                } label: {
                    Text(player.rate.formatted() + "×").font(.subheadline.bold())
                        .frame(width: 47, height: 46).foregroundStyle(Ink.jade)
                }.accessibilityLabel(t("Speed", "വേഗം") + " " + player.rate.formatted())
            }
        }.disabled(player.duration == 0)
    }
}

private struct PlaybackWave: View {
    let waveform: [Double]
    let player: SpeechPlayer

    var body: some View {
        let progress = player.position / max(player.duration, 0.01)
        GeometryReader { geo in
            Canvas { context, size in
                let step = size.width / CGFloat(max(1, waveform.count))
                let marker = size.width * progress
                for (index, power) in waveform.enumerated() {
                    let height = max(3, power * (size.height - 8))
                    let x = CGFloat(index) * step
                    let rect = CGRect(x: x, y: (size.height - height) / 2, width: step * 0.62, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2),
                                 with: .color(x < marker ? Ink.coral : Ink.jade.opacity(0.54)))
                }
                let needle = CGRect(x: marker - 1.4, y: 0, width: 2.8, height: size.height)
                context.fill(Path(roundedRect: needle, cornerRadius: 2), with: .color(Ink.coral))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                player.seek(to: player.duration * value.location.x / max(1, geo.size.width))
            })
        }
        .frame(height: 48)
        .accessibilityElement()
        .accessibilityAdjustableAction { direction in
            player.seek(to: player.position + (direction == .increment ? 5 : -5))
        }
    }
}

private struct EditParagraph: View {
    let segment: TranscriptSegment
    let save: (String) -> Void
    @State private var draft = ""
    @Environment(\.words) private var t
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button(t("Cancel", "റദ്ദാക്കുക")) { dismiss() }
                Spacer()
                Text(segment.start.clock).monospacedDigit().foregroundStyle(Ink.muted)
                Spacer()
                Button(t("Save", "സൂക്ഷിക്കുക")) { save(draft); dismiss() }
                    .font(.headline).foregroundStyle(Ink.jade)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.frame(minHeight: 44)
            TextEditor(text: $draft).font(.title3).lineSpacing(6).scrollContentBackground(.hidden)
                .accessibilityLabel(t("Transcript", "എഴുത്തുരൂപം"))
        }.padding(20).page().onAppear { draft = segment.text }
        #if os(macOS)
        .frame(minWidth: 340, minHeight: 330)
        #endif
    }
}

#if os(iOS)
private struct ShareSheet: UIViewControllerRepresentable {
    let export: Export
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [export.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { [export] _, _, _, _ in export.discard() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
