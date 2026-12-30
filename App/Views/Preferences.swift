import SwiftUI

struct Preferences: View {
    @Binding var language: Language
    @State private var page: InfoPage?
    @AppStorage("backgroundRecording") private var backgroundRecording = true
    @AppStorage("liveTranscript") private var liveTranscript = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let t = language
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text(t("Settings", "ക്രമീകരണങ്ങൾ")).font(.display(.title))
                    Spacer()
                    Button { dismiss() } label: { RoundSymbol(name: "xmark") }
                        .accessibilityLabel(t("Close", "അടയ്ക്കുക"))
                }
                VStack(alignment: .leading, spacing: 12) {
                    Label(t("App language", "ആപ്പിന്റെ ഭാഷ"), systemImage: "globe").font(.headline)
                    Picker(t("App language", "ആപ്പിന്റെ ഭാഷ"), selection: $language) {
                        Text("English").tag(Language.english)
                        Text("മലയാളം").tag(Language.malayalam)
                    }.labelsHidden().pickerStyle(.segmented)
                }
                Hairline()
                VStack(spacing: 2) {
                    row(.help, icon: "questionmark.circle")
                    row(.privacy, icon: "hand.raised")
                    row(.licenses, icon: "doc.text")
                }
                Hairline()
                #if os(iOS)
                VStack(alignment: .leading, spacing: 7) {
                    Toggle(t("Background recording", "പശ്ചാത്തല റെക്കോർഡിങ്"), isOn: $backgroundRecording)
                        .font(.headline).toggleStyle(.switch)
                    Text(backgroundRecording
                         ? t("Recording continues when you lock your iPhone or switch apps.",
                             "ഫോൺ ലോക്ക് ചെയ്താലും മറ്റൊരു ആപ്പ് തുറന്നാലും റെക്കോർഡിങ് തുടരും.")
                         : t("Leaving Swaram pauses recording. Tap Resume when you return.",
                             "ആപ്പിൽ നിന്ന് പുറത്തുപോയാൽ റെക്കോർഡിങ് താൽക്കാലികമായി നിർത്തും. തിരിച്ചെത്തുമ്പോൾ തുടരുക തൊടുക."))
                        .font(.subheadline).lineSpacing(3).foregroundStyle(Ink.muted)
                }
                #endif
                VStack(alignment: .leading, spacing: 7) {
                    Toggle(t("Live transcript", "തത്സമയ എഴുത്ത്"), isOn: $liveTranscript)
                        .font(.headline).toggleStyle(.switch)
                    Text(t("See recent words while Swaram is open. After you finish, TinyASR transcribes the entire recording on this device.",
                           "ആപ്പ് തുറന്നിരിക്കുമ്പോൾ സംസാരിക്കുന്നത് കാണാം. പൂർത്തിയാക്കിയ ശേഷം മുഴുവൻ പ്രസംഗവും TinyASR ഈ ഉപകരണത്തിൽ തന്നെ എഴുതും."))
                        .font(.subheadline).lineSpacing(3).foregroundStyle(Ink.muted)
                }
                Hairline()
                note("text.quote", t("On-device summaries", "പ്രസംഗങ്ങളുടെ സംഗ്രഹം"),
                     t("For Malayalam, Swaram selects a title and key sentences from the transcript. For English, it can also use Apple’s on-device model when available.",
                       "മലയാള പ്രസംഗങ്ങളുടെ തലക്കെട്ടും പ്രധാന വാക്യങ്ങളും പ്രസംഗത്തിൽ നിന്ന് തന്നെ തിരഞ്ഞെടുക്കും. ഇംഗ്ലീഷിൽ ഈ ഉപകരണത്തിലെ ആപ്പിൾ മോഡൽ ലഭ്യമെങ്കിൽ അതും ഉപയോഗിക്കും."))
                Hairline()
                note("lock", t("Audio stays with you", "ഓഡിയോ ഈ ഉപകരണത്തിൽ"),
                     t("Swaram saves your audio and text locally. Recording uses about 115 MB per hour. Export important speeches before removing the app.",
                       "ഓഡിയോയും എഴുത്തും ഇവിടെ സൂക്ഷിക്കും. ഒരു മണിക്കൂർ റെക്കോർഡ് ചെയ്യാൻ ഏകദേശം 115 MB വേണം. ആപ്പ് നീക്കുന്നതിനു മുമ്പ് ആവശ്യമായവ പകർത്തി വയ്ക്കുക."))
                Hairline()
                HStack {
                    Mark()
                    Text("Swaram").font(.display(.title2))
                    Spacer()
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text(version).font(.footnote).foregroundStyle(Ink.muted)
                    }
                }
            }.padding(24)
        }
        .page()
        .presentationDragIndicator(.visible)
        .sheet(item: $page) { Information(page: $0, t: language) }
        #if os(macOS)
        .frame(minWidth: 366, minHeight: 540)
        #endif
    }

    private func row(_ target: InfoPage, icon: String) -> some View {
        Button { page = target } label: {
            HStack {
                Label(target.heading(language), systemImage: icon)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Ink.muted)
            }
            .foregroundStyle(Ink.jade).frame(minHeight: 46).contentShape(Rectangle())
        }
    }

    private func note(_ symbol: String, _ heading: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(heading, systemImage: symbol).font(.headline)
            Text(body).font(.body).lineSpacing(4).foregroundStyle(Ink.muted)
        }
    }
}
