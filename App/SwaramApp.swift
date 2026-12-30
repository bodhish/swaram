import SwiftUI

@main
struct SwaramApp: App {
    var body: some Scene {
        #if os(iOS)
        WindowGroup { StudioView() }
        #else
        Window("Swaram", id: "recorder") {
            StudioView().frame(minWidth: 360, idealWidth: 406, maxWidth: 620, minHeight: 590, idealHeight: 810)
        }.defaultSize(width: 406, height: 810)
        #endif
    }
}

struct StudioView: View {
    @State private var studio = Studio()
    @AppStorage("interface") private var language = Language.preferred
    @AppStorage("backgroundRecording") private var backgroundRecording = true
    @AppStorage("liveTranscript") private var liveTranscript = true
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack {
            Home(studio: studio, language: $language)
                .opacity(recording || studio.selected != nil ? 0 : 1)
                .allowsHitTesting(!recording && studio.selected == nil)
                .accessibilityHidden(recording || studio.selected != nil)
            if recording {
                RecordingView(studio: studio, showLive: liveTranscript, keepRecording: backgroundRecording)
                    .transition(.opacity)
            } else if let id = studio.selected, let speech = studio.speeches.first(where: { $0.id == id }) {
                Detail(studio: studio, speech: speech)
                    .id(id)
                    .transition(reduced ? .opacity : .move(edge: .trailing))
            }
        }
        .page()
        #if os(macOS)
        .preferredColorScheme(.light)
        #endif
        .environment(\.words, language)
        .animation(reduced ? nil : .easeInOut(duration: 0.25), value: recording)
        .animation(reduced ? nil : .easeOut(duration: 0.24), value: studio.selected)
        .onChange(of: phase, initial: true) { _, _ in refreshVisibility() }
        .onChange(of: backgroundRecording) { _, _ in refreshVisibility() }
        .onChange(of: liveTranscript) { _, _ in refreshVisibility() }
        .task { await studio.open() }
        .alert(language("Swaram", "സ്വരം"), isPresented: Binding(
            get: { studio.issue != nil }, set: { if !$0 { studio.issue = nil } }
        )) {
            #if os(iOS)
            if studio.audio.permissionDenied {
                Button(language("Open Settings", "ക്രമീകരണങ്ങൾ തുറക്കുക")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
            #endif
            Button(language("OK", "ശരി"), role: .cancel) {}
        } message: { Text(studio.issue ?? "") }
    }

    private func refreshVisibility() {
        studio.setVisibility(CaptureVisibility(active: phase == .active, background: phase == .background,
                                               liveEnabled: liveTranscript, backgroundEnabled: backgroundRecording))
    }

    private var recording: Bool {
        studio.audio.state == .recording || studio.audio.state == .paused
    }
}
