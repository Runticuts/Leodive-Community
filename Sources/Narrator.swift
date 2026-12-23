import AVFoundation
import SwiftUI

@MainActor final class Narrator: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
  private let speaker = AVSpeechSynthesizer()
  private var current: AVSpeechUtterance?
  private var fallback: Task<Void, Never>?
  private let output = CueOutput()
  private var generation = UUID()
  private var handingOff = false
  private var cache: [LeoCue: Data] = [:]
  static let leo = "leodive.leo"
  var usesLeo: Bool { choice == Self.leo }
  @Published private(set) var caption: String?


  override init() {
    super.init()
    speaker.usesApplicationAudioSession = false
    speaker.delegate = self
  }

  @Published private(set) var voices: [AVSpeechSynthesisVoice] = []
  @Published var choice = UserDefaults.standard.string(forKey: "narrationVoice") ?? Narrator.leo {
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
    if !usesLeo && !available.isEmpty && !choice.isEmpty && !available.contains(where: { $0.identifier == choice }) {
      choice = ""
    }
  }

  var descriptionText: String {
    if usesLeo { return "Leo · Australian English · AI voice" }
    guard let voice else { return "No English voice installed" }
    return label(voice)
  }

  func label(_ voice: AVSpeechSynthesisVoice) -> String {
    let quality = voice.quality == .premium ? "Premium" : voice.quality == .enhanced ? "Enhanced" : "Standard"
    return "\(voice.name) · \(voice.language) · \(quality)"
  }

  func leaveForeground() {
    if !handingOff { stop() }
  }

  func stop() {
    fallback?.cancel()
    fallback = nil
    handingOff = false
    generation = UUID()
    output.cancel()
    if current != nil {
      current = nil
      speaker.stopSpeaking(at: .immediate)
    }
    caption = nil
  }

  func preload() {
    guard usesLeo, cache.isEmpty else { return }
    for cue in LeoCue.allCases {
      if let url = Bundle.main.url(forResource: "leo-" + cue.rawValue, withExtension: "m4a") {
        cache[cue] = try? Data(contentsOf: url)
      }
    }
  }

  func prepareForMicrophone() async {
    stop()
    await output.drain()
  }

  private func systemSpeech(_ line: String) {
    if voices.isEmpty { refresh() }
    guard let voice else { return }
    let utterance = AVSpeechUtterance(string: line)
    utterance.voice = voice
    current = utterance
    caption = line
    speaker.speak(utterance)
  }

  func say(_ line: String, cue: LeoCue? = nil, handoff: Bool = false) {
    stop()
    guard !UIAccessibility.isVoiceOverRunning else { return }
    if usesLeo, cue != nil { preload() }
    if usesLeo, let cue, let data = cache[cue] {
      caption = cue.line
      let id = generation
      output.play(data) { [weak self] played in
        guard let self, generation == id else { return }
        if played { stop() } else { systemSpeech(line) }
      }
    } else { systemSpeech(line) }
    handingOff = handoff
    fallback = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(8)) } catch { return }
      self?.stop()
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    Task { @MainActor [weak self] in if self?.current === utterance { self?.stop() } }
  }
  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    Task { @MainActor [weak self] in if self?.current === utterance { self?.stop() } }
  }
}

// This queue owns the audio session during cue playback. Drain it before recording.
private final class CueOutput: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
  private let queue = DispatchQueue(label: "Leo.cues", qos: .userInitiated)
  private var player: AVAudioPlayer?
  private var active = false
  private var playbackID = UUID()
  private var completion: (@Sendable (Bool) -> Void)?

  func cancel() { queue.async { self.reset() } }

  func drain() async {
    await withCheckedContinuation { continuation in
      queue.async { continuation.resume() }
    }
  }

  private func reset() {
    playbackID = UUID()
    player?.stop()
    player = nil
    completion = nil
    if active {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      active = false
    }
  }

  func play(_ data: Data, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
    queue.async {
      self.reset()
      self.completion = { result in Task { @MainActor in completion(result) } }
      self.start(data, retry: true)
    }
  }

  private func start(_ data: Data, retry: Bool) {
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
      active = true
      let clip = try AVAudioPlayer(data: data)
      player = clip
      clip.delegate = self
      if clip.prepareToPlay(), clip.play() { return }
    } catch {}
    if retry {
      let marker = playbackID
      queue.asyncAfter(deadline: .now() + .milliseconds(80)) {
        guard self.completion != nil, self.playbackID == marker else { return }
        self.start(data, retry: false)
      }
    } else { end(false) }
  }

  private func end(_ success: Bool) {
    let done = completion
    reset()
    done?(success)
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    queue.async { if self.player === player { self.end(flag) } }
  }

  func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    queue.async { if self.player === player { self.end(false) } }
  }
}
