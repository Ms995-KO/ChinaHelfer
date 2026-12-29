import Speech
import SwiftUI

struct SetupScreen: View {
    @ObservedObject var zhToEn: Translator
    @ObservedObject var enToZh: Translator

    private let offlineSpeech =
        SFSpeechRecognizer(locale: Locale(identifier: "en-US"))?.supportsOnDeviceRecognition ?? false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Chinesisch → Englisch", ok: zhToEn.status == .ready,
                        busy: zhToEn.status == .preparing)
                    row("Englisch → Chinesisch", ok: enToZh.status == .ready,
                        busy: enToZh.status == .preparing)
                    row("Englische Spracherkennung", ok: offlineSpeech, busy: false)
                    row("Chinesische Stimme", ok: SpeakModel.bestChineseVoice() != nil, busy: false)
                } header: {
                    Text("Offline bereit?")
                } footer: {
                    Text("Vor der Reise im WLAN prüfen: Alle vier Punkte sollten grün sein. Danach einmal im Flugmodus testen.")
                }

                Section {
                    Button("Sprachpakete laden") {
                        // The second direction follows automatically once the first is ready.
                        if zhToEn.status == .ready { enToZh.start() } else { zhToEn.start() }
                    }
                    .disabled(zhToEn.status == .preparing || enToZh.status == .preparing)
                }

                Section("Falls etwas rot bleibt") {
                    Text("Übersetzung: App „Übersetzen“ öffnen und dort Englisch und Chinesisch (Festland) laden.")
                    Text("Spracherkennung: Einstellungen > Allgemein > Tastatur > Tastaturen > Englisch (USA) hinzufügen und die Diktierfunktion einschalten.")
                    Text("Bessere Stimme: Einstellungen > Bedienungshilfen, dort unter den gesprochenen Inhalten eine chinesische Stimme laden.")
                }
                .font(.subheadline)
            }
            .navigationTitle("Offline")
        }
    }

    private func row(_ title: String, ok: Bool, busy: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            if busy {
                ProgressView()
            } else {
                Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(ok ? .green : .red)
                    .accessibilityLabel(ok ? "Bereit" : "Fehlt")
            }
        }
    }
}
