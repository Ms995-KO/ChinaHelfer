import SwiftUI
import Translation

@main
struct ChinaHelferApp: App {
    var body: some Scene {
        WindowGroup { RootView() }
    }
}

struct RootView: View {
    enum Tab { case camera, speak, setup }

    @StateObject private var zhToEn = Translator(from: "zh-Hans", to: "en")
    @StateObject private var enToZh = Translator(from: "en", to: "zh-Hans")
    @State private var tab: Tab = .camera

    var body: some View {
        TabView(selection: $tab) {
            CameraScreen(translator: zhToEn, isActive: tab == .camera)
                .tabItem { Label("Kamera", systemImage: "camera.viewfinder") }
                .tag(Tab.camera)
            SpeakScreen(translator: enToZh)
                .tabItem { Label("Sprechen", systemImage: "mic.fill") }
                .tag(Tab.speak)
            SetupScreen(zhToEn: zhToEn, enToZh: enToZh)
                .tabItem { Label("Offline", systemImage: "arrow.down.circle") }
                .tag(Tab.setup)
        }
        // The translation sessions live on the root view, so switching tabs never ends them.
        .background {
            Color.clear.translationTask(zhToEn.configuration) { session in
                await zhToEn.run(session)
            }
        }
        .background {
            Color.clear.translationTask(enToZh.configuration) { session in
                await enToZh.run(session)
            }
        }
        .onAppear {
            if zhToEn.configuration == nil { zhToEn.start() }
        }
        // One after the other, so iOS never has to show two download dialogs at once.
        .onChange(of: zhToEn.status) { _, status in
            if status == .ready && enToZh.status != .ready { enToZh.start() }
        }
    }
}
