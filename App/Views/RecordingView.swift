import SwiftUI

struct RecordingView: View {
    let studio: Studio
    let showLive: Bool
    let keepRecording: Bool

    var body: some View {
        CaptureScreen(elapsed: studio.audio.elapsed, levels: studio.audio.levels,
                      paused: studio.audio.state == .paused,
                      pause: studio.togglePause, save: studio.save,
                      live: showLive ? studio.live.display : nil, keepRecording: keepRecording,
                      remaining: studio.audio.lowStorageMinutes)
    }
}

struct CaptureScreen: View {
    let elapsed: TimeInterval
    let levels: [Double]
    let paused: Bool
    let pause: () -> Void
    let save: () -> Void
    var live: LiveTranscript.Display? = .listening
    var keepRecording = true
    var remaining: Int?
    @Environment(\.words) private var t
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 680 || t == .malayalam || typeSize.isAccessibilitySize
            ScrollView {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Circle().fill(paused ? Ink.muted : Ink.coral).frame(width: 11, height: 11)
                        Text(paused ? t("Paused", "താൽക്കാലികമായി നിർത്തി") : t("Recording", "റെക്കോർഡ് ചെയ്യുന്നു"))
                            .font(.headline)
                    }.padding(.top, compact ? 14 : 26)
                    Spacer(minLength: compact ? 10 : 18)
                    Text(elapsed.clock)
                        .font(.system(size: elapsed < 3600 ? (compact ? 60 : 72) : 56, weight: .medium, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityLabel(elapsed.formatted(.number.precision(.fractionLength(0))) + t(" seconds", " സെക്കൻഡ്"))
                        .padding(.horizontal, 14)
                    Spacer(minLength: compact ? 10 : 18)
                    Meter(levels: levels, paused: paused)
                        .frame(height: live == nil ? min(152, geo.size.height * 0.2) : (compact ? 56 : 85))
                        .padding(.horizontal, 18).accessibilityHidden(true)
                    if let live {
                        Spacer(minLength: 14)
                        LivePanel(display: live, paused: paused, compact: compact)
                            .padding(.horizontal, 24)
                    }
                    Spacer(minLength: compact ? 14 : 24)
                    if let remaining {
                        StorageWarning(minutes: remaining)
                            .padding(.horizontal, 22).padding(.bottom, 10)
                    }
                    captureStatus.padding(.horizontal, 18).padding(.bottom, 14)
                    let layout = typeSize.isAccessibilitySize || t == .malayalam
                        ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        Button(action: pause) {
                            Label(paused ? t("Resume", "തുടരുക") : t("Pause", "ഇടവേള"),
                                  systemImage: paused ? "mic.fill" : "pause.fill").frame(maxWidth: .infinity)
                        }.buttonStyle(ActionStyle(primary: false))
                        Button(action: save) {
                            Label(t("Finish", "പൂർത്തിയാക്കുക"), systemImage: "stop.fill")
                                .frame(maxWidth: .infinity)
                        }.buttonStyle(ActionStyle())
                    }.padding(.horizontal, 21)
                    Text(t("Finish to transcribe the entire recording.",
                           "പൂർത്തിയാക്കിയാൽ മുഴുവൻ പ്രസംഗവും എഴുതിക്കിട്ടും."))
                        .font(.footnote).foregroundStyle(Ink.muted).multilineTextAlignment(.center)
                        .padding(.horizontal, 20).padding(.top, 14)
                    Spacer(minLength: 12)
                    if !compact || live == nil {
                        Image.swaramLandscape.resizable().scaledToFill()
                            .frame(width: geo.size.width, height: min(150, geo.size.height * 0.16))
                            .clipped()
                            .mask(LinearGradient(colors: [.clear, .black, .black, .black, .clear], startPoint: .top, endPoint: .bottom))
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: geo.size.width).frame(minHeight: geo.size.height)
            }.scrollIndicators(.hidden)
        }
        .page()
    }

    private var captureStatus: some View {
        Group {
            if paused {
                Label(t("Audio saved so far", "ഇതുവരെയുള്ള ഓഡിയോ സൂക്ഷിച്ചു"), systemImage: "checkmark.circle")
            } else {
                #if os(iOS)
                Label(keepRecording
                      ? t("Keeps recording when locked", "ഫോൺ ലോക്ക് ചെയ്താലും റെക്കോർഡിങ് തുടരും")
                      : t("Leaving the app will pause recording", "ആപ്പ് വിട്ടാൽ റെക്കോർഡിങ് നിൽക്കും"),
                      systemImage: keepRecording ? "lock" : "pause.circle")
                #else
                Label(t("Audio is being saved", "ഓഡിയോ സൂക്ഷിക്കുന്നു"), systemImage: "checkmark.circle")
                #endif
            }
        }
        .foregroundStyle(Ink.muted).font(.subheadline)
        .multilineTextAlignment(.center)
    }
}

private struct LivePanel: View {
    let display: LiveTranscript.Display
    let paused: Bool
    let compact: Bool
    @Environment(\.words) private var t
    @ScaledMetric(relativeTo: .title3) private var lineHeight = 34.0

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Hairline().padding(.bottom, 5)
            Label(t("Live transcript", "തത്സമയ എഴുത്ത്"), systemImage: "text.quote")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.jade)
            Group {
                switch display {
                case .words(let text):
                    // Anchor to the end as the decoder revises its open phrase.
                    // Clipping the beginning keeps the newest Malayalam line visible.
                    let join = text.confirmed.isEmpty || text.partial.isEmpty ? "" : " "
                    let words = (Text(text.confirmed + join).foregroundColor(Ink.main)
                               + Text(text.partial).foregroundColor(Ink.jade))
                        .font(.title3).lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ViewThatFits(in: .vertical) {
                        words
                        words.frame(height: panelHeight, alignment: .bottomLeading)
                            .clipped()
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                         .init(color: .black, location: 0.14),
                                                         .init(color: .black, location: 1)],
                                                startPoint: .top, endPoint: .bottom))
                    }
                case .listening:
                    Text(paused ? t("Paused", "താൽക്കാലികമായി നിർത്തി")
                           : t("Listening for speech…", "സംസാരം കേൾക്കുന്നു…"))
                        .foregroundStyle(Ink.muted)
                case .delayed:
                    Text(t("Waiting for audio…", "ഓഡിയോ ലഭിക്കാൻ കാത്തിരിക്കുന്നു…"))
                        .foregroundStyle(Ink.muted)
                case .unavailable:
                    Text(t("Live text is unavailable. Your audio is still saved.",
                           "തത്സമയ എഴുത്ത് ലഭ്യമല്ല. ഓഡിയോ സൂക്ഷിക്കുന്നുണ്ട്."))
                        .foregroundStyle(Ink.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: panelHeight, alignment: .topLeading)
        }
    }

    private var panelHeight: CGFloat { lineHeight * (compact ? 3 : 4) }
}

struct StorageWarning: View {
    let minutes: Int
    @Environment(\.words) private var t

    var body: some View {
        Label(t("Low storage · About \(minutes) min left",
                "സ്റ്റോറേജ് കുറവാണ് · ഏകദേശം \(minutes) മിനിറ്റ് ബാക്കി"),
              systemImage: "exclamationmark.triangle")
            .font(.subheadline.weight(.medium)).foregroundStyle(Ink.rust)
            .multilineTextAlignment(.center)
    }
}

private struct Meter: View {
    let levels: [Double]
    let paused: Bool
    var body: some View {
        Canvas { context, size in
            let count = max(1, min(levels.count, Int(size.width / 5)))
            let step = size.width / CGFloat(count)
            var wave = Path()
            for (index, level) in levels.suffix(count).enumerated() {
                let height = max(3, CGFloat(level) * size.height)
                let rect = CGRect(x: CGFloat(index) * step, y: (size.height - height) / 2,
                                  width: step * 0.59, height: height)
                wave.addRoundedRect(in: rect, cornerSize: CGSize(width: 2, height: 2))
            }
            context.fill(wave, with: .color(paused ? Ink.muted : Ink.coral))
        }
    }
}
