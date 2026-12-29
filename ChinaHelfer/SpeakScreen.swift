import AVFoundation
import Speech
import SwiftUI

@MainActor
final class SpeakModel: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    enum Phase { case idle, listening, translating, speaking }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var english = ""
    @Published private(set) var chinese = ""
    @Published private(set) var error: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silence: Task<Void, Never>?
    private var committed = ""
    private var round = 0

    /// Seconds of silence after which the sentence counts as finished.
    private let pause = 1.6

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func buttonTapped(translator: Translator) {
        switch phase {
        case .idle: Task { await listen(translator: translator) }
        case .listening: finish(translator: translator)
        case .translating: break
        case .speaking: synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func listen(translator: Translator) async {
        error = nil
        guard await Self.speechAllowed(), await AVAudioApplication.requestRecordPermission() else {
            error = "Bitte erlaube Mikrofon und Spracherkennung: Einstellungen > Apps > China Helfer."
            return
        }
        guard phase == .idle else { return }
        guard let recognizer, recognizer.isAvailable else {
            error = "Die englische Spracherkennung ist gerade nicht verfügbar."
            return
        }

        english = ""
        chinese = ""
        committed = ""
        round += 1
        let current = round

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request

        do {
            try useSpeaker()
            try Self.startMicrophone(engine, into: request)
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            self.error = "Das Mikrofon konnte nicht gestartet werden."
            return
        }
        phase = .listening

        task = recognizer.recognitionTask(with: request) { [weak self] result, failure in
            let text = result?.bestTranscription.formattedString
            let segmentEnded = result?.speechRecognitionMetadata != nil
            let ended = (result?.isFinal ?? false) || failure != nil
            Task { @MainActor in
                guard let self, self.round == current, self.phase == .listening else { return }
                if let text, !text.isEmpty {
                    self.heard(text, segmentEnded: segmentEnded)
                    self.finishAfter(self.pause, translator: translator)
                }
                if ended { self.finish(translator: translator) }
            }
        }
        finishAfter(8, translator: translator)
    }

    /// On-device recognition can start over after a short pause, so earlier parts are kept.
    private func heard(_ text: String, segmentEnded: Bool) {
        if committed.isEmpty || text.hasPrefix(committed) {
            english = text
        } else {
            english = committed + " " + text
        }
        if segmentEnded { committed = english }
    }

    private func finishAfter(_ seconds: Double, translator: Translator) {
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if Task.isCancelled { return }
            self?.finish(translator: translator)
        }
    }

    private func finish(translator: Translator) {
        guard phase == .listening else { return }
        silence?.cancel()
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil

        guard !english.isEmpty else {
            phase = .idle
            error = "Ich habe nichts gehört. Versuch es nochmal."
            return
        }
        phase = .translating
        translator.translate(english) { [weak self] result in
            guard let self else { return }
            guard let result else {
                self.phase = .idle
                self.error = "Übersetzung fehlgeschlagen. Prüfe das Sprachpaket im Tab „Offline“."
                return
            }
            self.chinese = result
            self.speak()
        }
    }

    func speak() {
        guard !chinese.isEmpty, phase == .idle || phase == .translating else { return }
        try? useSpeaker()
        let utterance = AVSpeechUtterance(string: chinese)
        utterance.voice = Self.bestChineseVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        phase = .speaking
        synthesizer.speak(utterance)
    }

    private func useSpeaker() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        try session.overrideOutputAudioPort(.speaker)
    }

    static func bestChineseVoice() -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == "zh-CN" }
            .max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "zh-CN")
    }

    // These callbacks arrive on background threads, so they are kept off the main actor.

    private nonisolated static func speechAllowed() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private nonisolated static func startMicrophone(
        _ engine: AVAudioEngine, into request: SFSpeechAudioBufferRecognitionRequest
    ) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "ChinaHelfer", code: 1)
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.phase = .idle }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.phase = .idle }
    }
}

struct SpeakScreen: View {
    @ObservedObject var translator: Translator
    @StateObject private var model = SpeakModel()

    var body: some View {
        VStack(spacing: 24) {
            ScrollView {
                VStack(spacing: 24) {
                    if !model.english.isEmpty {
                        Text(model.english).font(.title3).foregroundStyle(.secondary)
                    }
                    if !model.chinese.isEmpty {
                        Text(model.chinese)
                            .font(.system(size: 44, weight: .bold))
                            .textSelection(.enabled)
                        Button { model.speak() } label: {
                            Label("Nochmal abspielen", systemImage: "speaker.wave.2.fill")
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.phase != .idle)
                    }
                    if let error = model.error {
                        Text(error).foregroundStyle(.red)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(24)
            }

            Text(caption).font(.headline)

            Button { model.buttonTapped(translator: translator) } label: {
                Image(systemName: icon)
                    .font(.system(size: 42))
                    .foregroundStyle(.white)
                    .frame(width: 112, height: 112)
                    .background(model.phase == .listening ? Color.red : Color.blue, in: Circle())
            }
            .disabled(model.phase == .translating)
            .accessibilityLabel(caption)
            .padding(.bottom, 32)
        }
    }

    private var caption: String {
        switch model.phase {
        case .idle: "Tippen und Englisch sprechen"
        case .listening: "Ich höre zu …"
        case .translating: "Übersetze …"
        case .speaking: "Spielt Chinesisch ab"
        }
    }

    private var icon: String {
        switch model.phase {
        case .idle: "mic.fill"
        case .listening: "waveform"
        case .translating: "ellipsis"
        case .speaking: "stop.fill"
        }
    }
}
