import Foundation
import Translation

/// One translation direction, using Apple's on-device translation.
@MainActor
final class Translator: ObservableObject {
    enum Status { case idle, preparing, ready, failed }

    private struct Job {
        let text: String
        let done: (String?) -> Void
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var configuration: TranslationSession.Configuration?

    private let source: Locale.Language
    private let target: Locale.Language
    private var jobs: [Job] = []
    private var wake: AsyncStream<Void>.Continuation?

    init(from: String, to: String) {
        source = Locale.Language(identifier: from)
        target = Locale.Language(identifier: to)
    }

    /// Starts the session, or restarts it after an error.
    func start() {
        status = .preparing
        if configuration == nil {
            configuration = TranslationSession.Configuration(source: source, target: target)
        } else {
            configuration?.invalidate()
        }
    }

    /// Calls `done` with the translation, or with nil if it failed.
    func translate(_ text: String, done: @escaping (String?) -> Void) {
        if status == .failed {
            done(nil)
            return
        }
        jobs.append(Job(text: text, done: done))
        wake?.yield()
    }

    /// Runs for as long as iOS keeps the session alive.
    func run(_ session: TranslationSession) async {
        do {
            try await session.prepareTranslation()
        } catch {
            if Task.isCancelled { return }
            status = .failed
            let waiting = jobs
            jobs = []
            waiting.forEach { $0.done(nil) }
            return
        }
        if Task.isCancelled { return }
        status = .ready

        let (stream, continuation) = AsyncStream.makeStream(
            of: Void.self, bufferingPolicy: .bufferingNewest(1))
        wake = continuation
        continuation.yield()

        for await _ in stream {
            while !jobs.isEmpty && !Task.isCancelled {
                let job = jobs.removeFirst()
                let response = try? await session.translate(job.text)
                job.done(response?.targetText)
            }
        }
    }
}
