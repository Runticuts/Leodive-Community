import SwiftUI
import Speech
import Accelerate

// The audio tap outlives individual speech requests. Swap only under the lock.
private final class AudioFeed: @unchecked Sendable {
  private let lock = NSLock()
  private var buffer: SFSpeechAudioBufferRecognitionRequest?
  func replace(_ next: SFSpeechAudioBufferRecognitionRequest?) {
    lock.lock()
    let old = buffer
    buffer = next
    lock.unlock()
    old?.endAudio()
  }
  func append(_ audio: AVAudioPCMBuffer) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard let buffer else { return false }
    buffer.append(audio)
    return true
  }
}

@MainActor final class HandsFree: ObservableObject {
  @Published private(set) var active = false
  @Published private(set) var pending: Destination?
  @Published private(set) var status = ""
  @Published private(set) var starting = false
  private let feed = AudioFeed()
  private var engine: AVAudioEngine?
  private var task: SFSpeechRecognitionTask?
  private var recognizer: SFSpeechRecognizer?
  private var timeout: Task<Void,Never>?
  private var finalWait: Task<Void,Never>?
  private var generation = UUID()
  private var turn = UUID()
  private var expires = ContinuousClock.now
  private var phrase = ""
  private var pause = CommandPause()
  private var opened = false
  private var busy = false
  private var backgroundFrames = false
  private var audioActive = false
  private var resumeOnReturn = false
  private var pendingUntil = ContinuousClock.now
  private var observers: [NSObjectProtocol] = []

  func start() async {
    guard !active, !starting, UIApplication.shared.applicationState == .active else { return }
    stop("")
    starting = true
    let id = generation
    let access = await withCheckedContinuation { c in
      SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
    }
    guard id == generation else { return }
    let mic = access == .authorized ? await AVAudioApplication.requestRecordPermission() : false
    guard id == generation else { return }
    guard mic, UIApplication.shared.applicationState == .active,
          let r = SFSpeechRecognizer(locale: Locale(identifier: Locale.current.language.languageCode?.identifier == "en" ? Locale.current.identifier : "en_AU")),
          r.supportsOnDeviceRecognition, r.isAvailable else {
      stop("Check microphone and on-device English speech access."); return
    }
    do {
      let audio = AVAudioSession.sharedInstance()
      try audio.setCategory(.record, mode: .measurement)
      try audio.setActive(true)
      audioActive = true
      let input = AVAudioEngine()
      let node = input.inputNode
      let format = node.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
      node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, feed] samples, _ in
        guard feed.append(samples), samples.frameLength > 0, let channel = samples.floatChannelData?[0] else { return }
        var energy: Float = 0
        vDSP_rmsqv(channel, 1, &energy, vDSP_Length(samples.frameLength))
        let level = energy, seconds = Double(samples.frameLength) / samples.format.sampleRate
        Task { @MainActor [weak self] in self?.observe(id, level, seconds) }
      }
      engine = input
      try input.start()
      recognizer = r
      opened = false
      backgroundFrames = false
      active = true
      starting = false
      expires = .now.advanced(by: .seconds(60))
      timeout = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(60)) } catch { return }
        self?.stop("Time’s up. Microphone off.")
      }
      for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification,
                   UIApplication.protectedDataWillBecomeUnavailableNotification] {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          Task { @MainActor in
            guard let self, self.generation == id else { return }
            self.stop("Interrupted. Microphone off.")
          }
        })
      }
      status = "Listening for Clock commands"
      listen()
    } catch { stop("Can’t start the microphone.") }
  }

  private func observe(_ id: UUID, _ level: Float, _ seconds: Double) {
    guard id == generation, active else { return }
    if ContinuousClock.now >= expires { stop("Time’s up. Microphone off."); return }
    if !backgroundFrames, UIApplication.shared.applicationState == .background {
      backgroundFrames = true
    }
    guard finalWait == nil, pause.observe(phrase, rms: level, seconds: seconds) else { return }
    feed.replace(nil)
    finalWait = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
      self?.stop("Speech didn’t finish. Microphone off.")
    }
  }

  private func listen() {
    guard active, let recognizer else { return }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = true
    request.contextualStrings = ["Stopwatch", "World Clock", "Stop listening"]
    phrase = ""
    pause = CommandPause()
    let marker = UUID()
    turn = marker
    feed.replace(request)
    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      let text = result?.bestTranscription.formattedString ?? ""
      let final = result?.isFinal == true
      let failed = error != nil
      Task { @MainActor in
        guard let self, self.active, self.turn == marker else { return }
        let clean = Navigation.clean(text)
        if clean.contains("stop listening") || clean == "cancel" || clean == "microphone off" {
          self.stop("Microphone off."); return
        }
        guard !failed, ContinuousClock.now < self.expires else { self.stop("Speech ended. Microphone off."); return }
        if !text.isEmpty { self.phrase = text }
        guard final else { return }
        self.finalWait?.cancel()
        self.finalWait = nil
        self.feed.replace(nil)
        self.task = nil
        self.listen()
        guard !self.busy else { return }
        self.pending = nil
        guard let tab = VoiceRoute.clockTurn(text, afterHandoff: self.opened) else {
          self.status = "Try “Tap Stopwatch” or “Tap World Clock”."; return
        }
        self.open(tab)
      }
    }
  }

  func returned(allowResume: Bool) {
    guard active, let tab = pending, resumeOnReturn else { return }
    resumeOnReturn = false
    guard ContinuousClock.now < pendingUntil else {
      pending = nil
      status = "That command expired. Please say it again."
      return
    }
    if allowResume { open(tab) }
  }

  func open(_ tab: Destination) {
    guard active, !busy, [.world,.stopwatch].contains(tab), let url = tab.url,
          ContinuousClock.now < expires, UIApplication.shared.isProtectedDataAvailable else { return }
    if pending != nil, ContinuousClock.now >= pendingUntil {
      pending = nil
      status = "That command expired. Please say it again."
      return
    }
    let fromBackground = UIApplication.shared.applicationState == .background
    pending = nil
    resumeOnReturn = false
    busy = true
    let id = generation
    UIApplication.shared.open(url) { [weak self] accepted in
      guard let self, self.generation == id else { return }
      self.busy = false
      if accepted {
        self.opened = true
        self.status = "Requested " + tab.rawValue + ". Still listening."
      } else {
        self.resumeOnReturn = fromBackground
        self.pending = tab
        self.pendingUntil = .now.advanced(by: .seconds(12))
        self.status = "iOS declined the switch. Check the shortcut or tap below."
      }
    }
  }

  func stop(_ reason: String) {
    generation = UUID()
    turn = UUID()
    active = false
    starting = false
    busy = false
    pending = nil
    resumeOnReturn = false
    phrase = ""
    timeout?.cancel()
    timeout = nil
    finalWait?.cancel()
    finalWait = nil
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    observers.removeAll()
    engine?.stop()
    engine?.inputNode.removeTap(onBus: 0)
    engine = nil
    feed.replace(nil)
    task?.cancel()
    task = nil
    recognizer = nil
    if audioActive { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    audioActive = false
    status = reason + (backgroundFrames ? " Received audio while away." : "")
    backgroundFrames = false
  }
}
