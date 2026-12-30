import SwiftUI

/// The same copy is used by Scripts/site.py. Opening these pages doesn't
/// need a connection or pass any library content to a web view.
struct SwaramInfo: Decodable, Sendable {
    struct Section: Decodable, Sendable {
        let heading: String
        let body: String
    }
    struct Copy: Decodable, Sendable {
        let support: String
        let policy: String
        let intro: String
        let privacyIntro: String
        let contact: String
        let contactNote: String
        let questions: [Section]
        let sections: [Section]
    }

    let email: String
    let publisher: String
    let website: String
    let en: Copy
    let ml: Copy

    static let bundled: Self? = {
        guard let url = Bundle.main.url(forResource: "Swaram", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }()
}

enum InfoPage: String, Identifiable {
    case help, privacy, licenses
    var id: Self { self }
    func heading(_ t: Language) -> String {
        switch self {
        case .help: t("Help & support", "സഹായം")
        case .privacy: t("Privacy policy", "സ്വകാര്യതാ നയം")
        case .licenses: t("Open source licenses", "ഓപ്പൺ സോഴ്‌സ് ലൈസൻസുകൾ")
        }
    }
}

struct Information: View {
    let page: InfoPage
    let t: Language
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(page.heading(t)).font(.display(.title2)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: { RoundSymbol(name: "xmark") }
                    .accessibilityLabel(t("Close", "അടയ്ക്കുക"))
            }.padding(.horizontal, 22).padding(.vertical, 12)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    if page == .licenses {
                        licenses
                    } else if let info = SwaramInfo.bundled {
                        content(info)
                    } else {
                        Text(t("Couldn’t load this page. Contact hey@bodhish.in.",
                               "ഈ പേജ് തുറക്കാനായില്ല. hey@bodhish.in എന്ന വിലാസത്തിൽ ബന്ധപ്പെടുക."))
                            .textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }
        }
        .page()
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 490)
        #endif
    }

    @ViewBuilder private func content(_ info: SwaramInfo) -> some View {
        let copy = t == .malayalam ? info.ml : info.en
        let privacy = page == .privacy
        Text(privacy ? copy.privacyIntro : copy.intro).font(.title3).lineSpacing(6)
        if !privacy { contact(info, copy) }
        ForEach(privacy ? copy.sections : copy.questions, id: \.heading) { section in
            VStack(alignment: .leading, spacing: 8) {
                Text(section.heading).font(.headline).accessibilityAddTraits(.isHeader)
                Text(section.body).lineSpacing(5).textSelection(.enabled)
            }
        }
        if privacy { contact(info, copy) }
        let path = (t == .malayalam ? "/ml/" : "/") + (privacy ? "privacy/" : "")
        if let url = URL(string: info.website + path) {
            Link(destination: url) {
                Label(privacy ? t("Privacy policy online", "സ്വകാര്യതാ നയം വെബ്സൈറ്റിൽ")
                              : t("Support website", "സഹായത്തിനുള്ള വെബ്സൈറ്റ്"),
                      systemImage: "arrow.up.right.square")
                    .frame(minHeight: 44)
            }.foregroundStyle(Ink.jade)
        }
    }

    private func contact(_ info: SwaramInfo, _ copy: SwaramInfo.Copy) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(copy.contact).font(.display(.title3))
            Text(info.publisher)
            if let url = URL(string: "mailto:" + info.email) {
                Link(destination: url) { Label(info.email, systemImage: "envelope").font(.headline) }
                    .foregroundStyle(Ink.jade).frame(minHeight: 44).textSelection(.enabled)
            }
            Text(copy.contactNote).font(.subheadline).lineSpacing(4).foregroundStyle(Ink.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).background(Ink.wash, in: RoundedRectangle(cornerRadius: 16))
    }

    private var licenses: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Swaram · MIT").font(.display(.title2))
            Text("© 2026 Bodhish Thomas").foregroundStyle(Ink.muted)
            if let url = URL(string: "https://github.com/bodhish/swaram") {
                Link(t("View source on GitHub", "ഗിറ്റ്ഹബിൽ കോഡ് കാണുക"), destination: url)
                    .foregroundStyle(Ink.jade).frame(minHeight: 44)
            }
            ForEach(["Notices.txt", "RustNotices.html"], id: \.self) { name in
                if let url = Bundle.main.url(forResource: name, withExtension: nil) {
                    ShareLink(item: url) {
                        Label(name, systemImage: "square.and.arrow.up")
                            .frame(minHeight: 44).foregroundStyle(Ink.jade)
                    }
                }
            }
            Hairline()
            Text(t("Licenses and notices", "ലൈസൻസുകളും അറിയിപ്പുകളും")).font(.headline)
            if let url = Bundle.main.url(forResource: "Notices", withExtension: "txt"),
               let notices = try? String(contentsOf: url, encoding: .utf8) {
                Text(verbatim: notices).font(.footnote).lineSpacing(3).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
