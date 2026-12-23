import AVFoundation
import SwiftUI

@MainActor final class Narrator: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
  private let speaker = AVSpeechSynthesizer()
  private var current: AVSpeechUtterance?
  private var fallback: Task<Void, Never>?
  private var next: (() -> Void)?
  @Published private(set) var caption: String?
  @Published private(set) var pending = false

  override init() {
    super.init()
    speaker.usesApplicationAudioSession = false
    speaker.delegate = self
  }

  @Published private(set) var voices: [AVSpeechSynthesisVoice] = []
  @Published var choice = UserDefaults.standard.string(forKey: "narrationVoice") ?? "" {
    didSet { UserDefaults.standard.set(choice, forKey: "narrationVoice") }
  }
  var voice: AVSpeechSynthesisVoice? {
    voices.first { $0.identifier == choice } ?? voices.first
  }

  func refresh() {
    let local = AVSpeechSynthesisVoice.currentLanguageCode()
    let preferred = local.hasPrefix("en") ? local : "en-AU"
    func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
      Int(voice.quality.rawValue) * 10 + (voice.language == preferred ? 3 : voice.language == "en-AU" ? 2 : 0)
    }
    let available = AVSpeechSynthesisVoice.speechVoices().filter {
      $0.language.hasPrefix("en-") && $0.identifier.hasPrefix("com.apple.") &&
        $0.voiceTraits.isDisjoint(with: [.isNoveltyVoice, .isPersonalVoice])
    }.sorted {
      if rank($0) != rank($1) { return rank($0) > rank($1) }
      if ($0.name == "Karen") != ($1.name == "Karen") { return $0.name == "Karen" }
      return $0.name < $1.name
    }
    voices = available
    if !available.isEmpty && !choice.isEmpty && !available.contains(where: { $0.identifier == choice }) {
      choice = ""
    }
  }

  var descriptionText: String {
    guard let voice else { return "No English voice installed" }
    return label(voice)
  }

  func label(_ voice: AVSpeechSynthesisVoice) -> String {
    let quality = voice.quality == .premium ? "Premium" : voice.quality == .enhanced ? "Enhanced" : "Standard"
    return "\(voice.name) · \(voice.language) · \(quality)"
  }

  func stop() {
    fallback?.cancel()
    fallback = nil
    next = nil
    current = nil
    pending = false
    caption = nil
    speaker.stopSpeaking(at: .immediate)
  }

  func say(_ line: String, after: (() -> Void)? = nil) {
    stop()
    if voices.isEmpty { refresh() }
    guard let voice, !UIAccessibility.isVoiceOverRunning else { after?(); return }
    let utterance = AVSpeechUtterance(string: line)
    utterance.voice = voice
    utterance.rate = AVSpeechUtteranceDefaultSpeechRate
    next = after
    current = utterance
    pending = after != nil
    caption = line
    speaker.speak(utterance)
    fallback = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(after == nil ? 7000 : 2100)) } catch { return }
      self?.finish(utterance)
    }
  }

  private func finish(_ utterance: AVSpeechUtterance) {
    guard utterance === current else { return }
    let action = next
    stop()
    action?()
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    Task { @MainActor [weak self] in self?.finish(utterance) }
  }
  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    Task { @MainActor [weak self] in
      if self?.current === utterance { self?.stop() }
    }
  }
}
