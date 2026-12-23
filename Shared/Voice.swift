import SwiftUI
import Speech
import AVFoundation
import Accelerate

/// Count received audio, never wall time. A stalled microphone cannot signal silence.
struct CommandPause {
    private var quiet = 0.0
    private var stable = 0.0
    private var words = ""
    private var floor: Float = 0.002

    mutating func observe(_ transcript: String, rms: Float, seconds: Double) -> Bool {
        guard rms.isFinite, seconds > 0, seconds < 0.25 else { quiet = 0; return false }
        if transcript != words {
            words = transcript
            stable = 0
        }
        if rms < floor * 2.5 { floor = max(0.0005, min(0.009, floor * 0.94 + rms * 0.06)) }
        quiet = rms < max(0.004, floor * 2.6) ? quiet + seconds : 0
        guard !words.isEmpty else { return false }
        stable += seconds
        guard stable >= 0.45, quiet >= 0.82 else { return false }
        let clean = words.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        let last = clean.split(separator: " ").last ?? ""
        if ["and","then","for","by","to","in","on","plus","minus","times","open","tap","search","find","the","divide","add"].contains(last) {
            return quiet >= 2.1
        }
        return quiet >= (clean.hasPrefix("open ") && clean.split(separator:" ").count <= 4 ? 1.45 : 0.82)
    }
}


@MainActor
final class Voice: ObservableObject {
    @Published var listening = false
    @Published var requesting = false
    @Published private(set) var finishing = false
    @Published private(set) var completed: UUID?
    private var recognizer: SFSpeechRecognizer?
    @Published var error: String?
    @Published var text = ""
    private var engine: AVAudioEngine?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var deadline: Task<Void,Never>?
    private var generation = UUID()
    private var audioActive = false

    private var pause = CommandPause()

    func start(autoFinish: Bool = false) async {
        guard !listening, !requesting, !finishing else { return }
        error = nil
        requesting = true
        let session = UUID()
        generation = session
        defer { if generation == session { requesting = false } }
        let access = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard generation == session else { return }
        let granted = access == .authorized ? await AVAudioApplication.requestRecordPermission() : false
        guard generation == session else { return }
        guard granted else {
            error = "To use Talk, allow Speech Recognition and Microphone in Settings. You can also type."
            return
        }
        // Permission sheets may dismiss just after their callbacks. A
        // background transition invalidates the generation immediately.
        for _ in 0..<20 where UIApplication.shared.applicationState == .inactive && generation == session {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        guard generation == session else { return }
        guard UIApplication.shared.applicationState == .active else {
            error = "Return to Leodive and tap Talk to start."
            return
        }
        let locale = Locale.current.language.languageCode?.identifier == "en" ? Locale.current : Locale(identifier:"en_US")
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else {
            error = "On-device English speech is unavailable. Type your command instead."
            return
        }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .measurement)
            try audio.setActive(true)
            audioActive = true
            let input = AVAudioEngine()
            let node = input.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else { throw CocoaError(.featureUnsupported) }
            let buffer = SFSpeechAudioBufferRecognitionRequest()
            buffer.requiresOnDeviceRecognition = true
            buffer.shouldReportPartialResults = true
            buffer.contextualStrings = Service.allCases.map(\.rawValue)
            request = buffer
            pause = CommandPause()
            node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] samples, _ in
                buffer.append(samples)
                guard autoFinish, let channel = samples.floatChannelData?[0], samples.frameLength > 0 else { return }
                var energy: Float = 0
                vDSP_rmsqv(channel, 1, &energy, vDSP_Length(samples.frameLength))
                let level = energy
                let seconds = Double(samples.frameLength) / samples.format.sampleRate
                Task { @MainActor [weak self] in
                    guard let self, generation == session, listening else { return }
                    if pause.observe(text, rms: level, seconds: seconds) { finish() }
                }
            }
            engine = input
            input.prepare()
            try input.start()
            text = ""
            listening = true
            self.recognizer = recognizer
            task = recognizer.recognitionTask(with: buffer) { [weak self] result, failure in
                let phrase = result?.bestTranscription.formattedString
                let final = result?.isFinal == true
                let failed = failure != nil
                Task { @MainActor in
                    guard let self, self.generation == session else { return }
                    if let phrase, !phrase.isEmpty { self.text = phrase }
                    if final {
                        self.complete(session)
                    } else if failed {
                        self.stop()
                        self.error = "Speech stopped. Check the text before reviewing, or try again."
                    }
                }
            }
            deadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(25)) } catch { return }
                guard let self, generation == session else { return }
                if autoFinish {
                    stop()
                    error = text.isEmpty ? "I didn’t hear a command." : "Time limit reached. Check the last words before continuing."
                } else { finish() }
            }
        } catch {
            stop()
            self.error = "Microphone unavailable. Try again or type a command."
        }
    }

    // Stop using the microphone immediately. Give the recognizer a bounded
    // opportunity to deliver the final words before cancelling its task.
    func finish() {
        guard listening else { return }
        let session = generation
        listening = false
        finishing = true
        deadline?.cancel()
        closeAudio()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
            guard let self, generation == session else { return }
            stop()
            error = text.isEmpty ? "I didn’t hear a command. Try again or type." :
                "Check the transcript and tap Review steps. The last words may be missing."
        }
    }

    private func complete(_ session: UUID) {
        guard session == generation else { return }
        stop()
        if text.isEmpty { error = "I didn’t hear a command. Try again or type." }
        else { completed = session }
    }

    func stop() {
        generation = UUID()
        requesting = false
        listening = false
        finishing = false
        deadline?.cancel()
        deadline = nil
        closeAudio()
        task?.cancel()
        task = nil
        recognizer = nil
    }

    private func closeAudio() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        request?.endAudio()
        request = nil
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioActive = false
        }
    }
}
