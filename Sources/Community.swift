import AVFoundation
import SwiftUI

@main struct LeodiveCommunity: App {
  var body: some Scene { WindowGroup { CommunityHome() } }
}

private extension Destination {
  var importURL: URL? {
    let id: String
    switch self {
    case .world: id = "64475a25353a442483799d5907589856"
    case .stopwatch: id = "99a1c5b1b2d14317a1a21b84956f2d24"
    case .alarms, .timers: return nil
    default: id = "a32d20e5acd941fcaaa863e8d671ab95"
    }
    return URL(string: "https://www.icloud.com/shortcuts/" + id)
  }
}

struct CommunityHome: View {
  @AppStorage("resumeClockOnReturn") private var resumeClock = false
  @StateObject private var hands = HandsFree()
  @State private var showReader = false
  @State private var preparingHands = false
  private var inSession: Bool { hands.active || hands.starting || preparingHands }
  @StateObject private var account = Account()
  @StateObject private var voice = Voice()
  @StateObject private var narrator = Narrator()
  @AppStorage("spokenUpdates") private var spokenUpdates = true
  @ObservedObject private var entry = TalkEntry.shared
  @AppStorage("fastDestinations") private var fastDestinations = false
  @State private var starting = false
  private var blocked: Bool { account.busy && !account.restoring }
  @State private var awaitingReply = false
  @Environment(\.scenePhase) private var phase
  @AppStorage("quickVoiceLocal") private var quickLocal = false
  @AppStorage("quickVoiceChat") private var quickChat = false
  @AppStorage("directVoiceSearch") private var fastSearch = false
  @State private var spokenRequest: String?
  @State private var usePlan = true
  @State private var steps: [Step] = []
  @State private var navigation = Navigation()
  @State private var answer: AnswerContext?
  @State private var status: String?
  @FocusState private var typing: Bool
  private var recording: Bool { voice.listening || voice.requesting || voice.finishing }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          Label("LEODIVE   /   COMMUNITY", systemImage: "waveform").font(.caption.bold()).tracking(
            1
          ).foregroundStyle(.cyan)
          Text("What do you need?").font(.largeTitle.bold())
          if inSession {
            Label(hands.active ? "Listening · Clock only" : "Preparing microphone", systemImage: "waveform")
              .foregroundStyle(.cyan)
            Text("Say “Tap Stopwatch”, “Tap World Clock” or “Stop listening”. Local microphone turns off after 60 seconds.")
            Text(hands.status).font(.subheadline)
            if let tab = hands.pending {
              Button("Request " + tab.rawValue) { hands.open(tab) }
            }
            Button("Stop listening", role: .destructive) {
              preparingHands = false
              hands.stop("Microphone off.")
            }.buttonStyle(.borderedProminent)
          } else {
          plan
          VStack(spacing: 14) {
            HStack {
              TextField("Type a command", text: $voice.text, axis: .vertical)
                .lineLimit(2...5).focused($typing).font(.title3)
              if !voice.text.isEmpty && !recording {
                Button {
                  narrator.stop()
                  voice.text = ""
                  typing = true
                } label: {
                  Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("Clear command")
              }
            }.disabled(blocked || recording)
            HStack {
              Button {
                if voice.listening { voice.finish() } else { startTalk() }
              } label: {
                Label(
                  voice.listening ? "Finish" : "Talk",
                  systemImage: voice.listening ? "stop.fill" : "mic.fill")
              }.disabled(blocked || starting || voice.requesting || voice.finishing)
              Spacer()
              if account.prompting {
                Button("Cancel", action: account.cancelRequest)
              } else {
                Button(usePlan ? "Ask ChatGPT" : "Review steps") {
                  typing = false
                  steps = []
                  status = nil
                  if usePlan {
                    ask()
                  } else {
                    review(voice.text, fromPlan: false)
                  }
                }.buttonStyle(.borderedProminent)
                  .disabled(
                    account.busy || recording || GuideRequest.validText(voice.text) == nil
                      || (usePlan && !account.connected))
              }
            }
            if recording {
              Label(voice.listening ? "Listening · pause to finish" : voice.finishing ? "Finishing…" : "Starting microphone…",
                    systemImage: "waveform").foregroundStyle(.cyan)
              Button("Cancel listening") { voice.stop() }
            } else if spokenUpdates {
              // Keep review and direct-action buttons still as speech ends.
              Label(narrator.caption ?? "Spoken updates on",
                    systemImage: narrator.caption == nil ? "speaker" : "speaker.wave.2")
                .font(.subheadline).foregroundStyle(narrator.caption == nil ? Color.secondary : .cyan)
                .lineLimit(2, reservesSpace: true)
            }
            if !recording, !blocked, account.suggestion == nil, steps.isEmpty,
               let target = VoiceRoute.destination(voice.text, using: navigation) {
              Button("Open " + target.rawValue + " via Shortcuts") {
                guard VoiceRoute.destination(voice.text, using: navigation) == target,
                      let url = target.url else { status = "Name the app or tab again."; return }
                typing = false
                answer = nil
                announceOpen(url, target)
              }.buttonStyle(.borderedProminent)
            }
            if !recording, !blocked, let match = Planner.explicitSearch(voice.text) {
              Button("Search " + match.title + " directly") {
                dispatchSearch(match)
              }.buttonStyle(.borderedProminent)
              Text("Sends “" + match.value + "” to " + match.title + " without ChatGPT or Shortcuts.")
                .font(.footnote).foregroundStyle(.secondary)
            }
            if usePlan {
              Text(
                "Ask ChatGPT sends only this text and formatting instructions to OpenAI. Check the result before opening anything."
              ).font(.footnote).foregroundStyle(.secondary)
            }
          }.card()
          if let message = voice.error ?? status ?? account.notice {
            Text(message).foregroundStyle(.orange)
          }
          if let suggestion = account.suggestion, usePlan {
            VStack(alignment: .leading, spacing: 10) {
              Label("ChatGPT suggestion", systemImage: "sparkles").foregroundStyle(.cyan)
              Text(suggestion).font(.title3)
              Button("Review suggestion") { review(suggestion, fromPlan: true) }
            }.card()
          }
          ForEach(steps.indices, id: \.self) { index in
            let step = steps[index]
            VStack(alignment: .leading, spacing: 10) {
              Label(step.title, systemImage: step.symbol).foregroundStyle(.cyan)
              Text(step.value).font(.title2.bold()).textSelection(.enabled)
              if let target = step.destination {
                Button("Run " + target.shortcut) {
                  if let url = target.url { announceOpen(url, target) }
                }
                if let url = target.importURL {
                  Link("First time? Add " + target.shortcut, destination: url)
                } else {
                  Text("Needs a shortcut named " + target.shortcut + " using Clock’s Open Tab action for " + target.rawValue + ".").font(.footnote)
                }
              } else if let url = step.link {
                Button("Open search in " + step.title) {
                  open(url, target: Destination(rawValue: step.title))
                }
              }
            }.card()
          }
          if !hands.status.isEmpty { Text(hands.status).font(.footnote) }
          Button("Browse iPhone User Guide") {
            typing = false
            narrator.stop()
            showReader = true
          }.disabled(recording || blocked || starting)
          Text("Loads Apple’s public guide. Use Talk or type “Find the numbered grid”, “Scroll down” or “Open mobility”.").font(.footnote)
          DisclosureGroup("Voice actions") {
            VStack(alignment: .leading, spacing: 12) {
              Text("Hands-free Clock · 60 seconds").font(.headline)
              Text("Listens locally across apps until you say “Stop listening” or time runs out. No ChatGPT or spoken updates. Requires the Stopwatch and World Clock shortcuts. iOS may require a tap to switch again.").font(.footnote)
              Toggle("Finish pending tab on return", isOn: $resumeClock)
              Text("If iOS blocks a tab change in the background, return to Leodive Community within 12 seconds to try once. Only Stopwatch and World Clock qualify.").font(.footnote)
              Button("Start hands-free Clock") {
                typing = false
                preparingHands = true
                Task {
                  await narrator.prepareForMicrophone()
                  guard preparingHands else { return }
                  await hands.start()
                  preparingHands = false
                }
              }.disabled(starting)
              Toggle("Spoken updates", isOn: $spokenUpdates)
              if spokenUpdates {
                Picker("Voice", selection: $narrator.choice) {
                  Text("Leo · AI voice").tag(Narrator.leo)
                  Text("Automatic · Apple").tag("")
                  ForEach(narrator.voices, id: \.identifier) { option in
                    Text(narrator.label(option)).tag(option.identifier)
                  }
                }
                Button("Preview voice") { narrate("I’ll let you know how it’s going. Let’s open World Clock.", .preview) }
                Text(narrator.descriptionText).font(.footnote).foregroundStyle(.secondary)
                if narrator.usesLeo {
                  Text("Leo speaks common updates offline. Apple reads changing answers. Apps open while Leo speaks.").font(.footnote)
                } else if narrator.voices.first?.quality != .premium {
                  Text("For a more natural voice, download a Premium English voice in Settings → Accessibility → Read & Speak (or Spoken Content) → Voices. Return here and choose Automatic.").font(.footnote)
                }
              }
              Toggle("Instant app navigation", isOn: $fastDestinations)
              Text("Skip ChatGPT for clear app and Clock commands. Try “Open Clock then find the tab for other cities”. Within 90 seconds, say “Tap Stopwatch” or “Switch back” after returning to Talk. Uses the last requested destination, not the visible screen. Requires matching shortcuts.").font(.footnote)
              Text("From another app, say “Siri, talk to Leodive Community” or assign Talk to Leo to the Action Button. Wait for Listening.").font(.footnote)
              Toggle("Instant voice searches", isOn: $fastSearch)
              Text("Send clear single searches straight to the named app after Talk, skipping ChatGPT. The app may save your search. Other requests follow the settings below.").font(.footnote)
              if usePlan {
                Text(
                  "After Talk, send the final transcript to OpenAI using your ChatGPT plan. Open an explicitly named app or Clock tab only when the model agrees with this iPhone. Other suggestions wait for review."
                )
                Toggle("Send voice to ChatGPT and open matching shortcuts", isOn: $quickChat)
              } else {
                Text(
                  "After Talk finishes, run a matching app or Clock shortcut on this iPhone. Other requests stay here for review."
                )
                Toggle("Open named shortcuts by voice", isOn: $quickLocal)
              }
              Text(
                "Check your shortcuts first. Speech can be misheard. Instant actions take priority over both voice modes. No messages or playback."
              ).font(.footnote)
            }.padding(.top)
          }.disabled(account.busy || recording)
          DisclosureGroup("Examples and setup") {
            VStack(alignment: .leading, spacing: 14) {
              ForEach(
                [
                  "Multiply seven by eight", "Time in London", "Open Clock then tap Stopwatch",
                  "Search YouTube for Bluey videos",
                ], id: \.self
              ) { sample in
                Button(sample) { voice.text = sample }
              }
              Text("Optional app controls").font(.headline)
              Text("Search directly without setup. For app launches or a Clock tab, add the matching action once. Review it in Shortcuts and keep its name. Skip it if it’s already installed.")
              ForEach([Destination.clock, .stopwatch, .world], id: \.rawValue) { target in
                if let url = target.importURL {
                  Link("Add " + target.shortcut, destination: url)
                }
              }
              Text("Leodive Open passes the app name to Open App. The Clock actions select a tab. Leodive can’t verify the screen after switching apps.").font(.footnote)
              Text(
                "Speech recognition runs on device when available. No API key, Mac or Apple Intelligence is required. This free community app contains modified Stardive code © 2026 Daniel Ou under Apache 2.0."
              )
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top)
          }.disabled(account.busy || recording)
          }
        }.padding(22)
      }.scrollDismissesKeyboard(.interactively)
        .background(
          LinearGradient(
            colors: [Color(red: 0.02, green: 0.16, blue: 0.22), .black], startPoint: .topLeading,
            endPoint: .bottomTrailing
          ).ignoresSafeArea())
    }.preferredColorScheme(.dark)
      .task { account.restore(); narrator.refresh(); narrator.preload(); consumeEntry() }
      .onChange(of: entry.requested) { _, _ in consumeEntry() }
      .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in
        narrator.refresh()
      }
      .onChange(of: narrator.choice) { _, _ in narrator.stop() }
      .sheet(isPresented: $showReader) { GuidePanel() }
      .sheet(item: $account.browser, onDismiss: account.cancelLogin) { link in
        SignInBrowser(url: link.url).ignoresSafeArea()
      }
      .alert("You’re using your ChatGPT plan", isPresented: $account.welcome) {
        Button("Got it") { UserDefaults.standard.set(true, forKey: "welcomeShown") }
      } message: {
        Text(
          "Eligible requests use your ChatGPT plan or enabled credits. Manage usage in ChatGPT settings."
        )
      }
      .onChange(of: voice.text) { _, _ in
        if typing && !recording { narrator.stop() }
        steps = []
        account.suggestion = nil
        status = nil
      }
      .onChange(of: voice.completed) { _, completed in
        guard completed != nil, phase == .active, !blocked, voice.error == nil,
          GuideRequest.validText(voice.text) != nil
        else { return }
        if fastSearch, let match = Planner.explicitSearch(voice.text) {
          dispatchSearch(match, spoken: true)
        } else if fastDestinations, let target = VoiceRoute.destination(voice.text, using: navigation), let url = target.url {
          answer = nil
          announceOpen(url, target)
        } else if usePlan && account.restoring {
          status = "Still connecting. Your command is here. Tap Ask ChatGPT when ready."
          narrate("Still connecting. You can send that in a moment.")
        } else if usePlan && quickChat && account.connected {
          spokenRequest = voice.text
          ask()
        } else if !usePlan {
          let text = voice.text
          review(text, fromPlan: false)
          if quickLocal, let target = Navigation.explicitVoiceTarget(text), let url = target.url {
            announceOpen(url, target)
          } else { describeReview() }
        } else {
          narrate(account.connected ? "Ready. Tap Ask ChatGPT to send." : "Sign in, or choose On iPhone.", account.connected ? .send : .signin)
        }
      }
      .onChange(of: account.busy) { _, busy in
        guard !busy, awaitingReply else { return }
        awaitingReply = false
        let request = spokenRequest
        spokenRequest = nil
        guard phase == .active else { return }
        guard let suggestion = account.suggestion else {
          narrate(account.notice == "Request cancelled." ? "Cancelled." : "I couldn’t verify an answer. Please check the screen.", account.notice == "Request cancelled." ? .cancel : .unsure)
          return
        }
        if fastDestinations, let tab = Navigation.explicitVoiceTarget(suggestion), tab.isTab,
           request != nil, request == voice.text {
          _ = navigation.resolve("Open Clock then where is " + tab.rawValue)
        }
        guard let text = request, usePlan, quickChat, text == voice.text,
          let target = Navigation.explicitVoiceTarget(text),
          Navigation.explicitVoiceTarget(suggestion) == target, let url = target.url
        else {
          if let line = VoiceRoute.spokenResult(suggestion) { narrate(line) }
          else { narrate("Your suggestion is ready to review.", .ready) }
          return
        }
        review(suggestion, fromPlan: true)
        announceOpen(url, target)
      }
      .onChange(of: spokenUpdates) { _, enabled in if !enabled { narrator.stop() } }
      .onChange(of: voice.error) { _, message in
        if message != nil { narrate("Please check the screen and try again.", .retry) }
      }
      .onChange(of: usePlan) { _, _ in
        steps = []
        account.suggestion = nil
        status = nil
        navigation = Navigation()
        answer = nil
      }
      .onChange(of: phase) { _, next in
        if next == .active {
          hands.returned(allowResume: resumeClock)
          narrator.refresh()
          consumeEntry()
        }
        if next == .background {
          spokenRequest = nil
          awaitingReply = false
          narrator.leaveForeground()
          voice.stop()
        }
      }
  }

  private var plan: some View {
    VStack(alignment: .leading, spacing: 12) {
      Picker("Assistant", selection: $usePlan) {
        Text("ChatGPT").tag(true)
        Text("On iPhone").tag(false)
      }.pickerStyle(.segmented)
      if account.busy {
        ProgressView(account.prompting ? "Asking ChatGPT…" : "Checking account…")
      } else if usePlan {
        if account.connected {
          Picker("Model", selection: $account.model) {
            ForEach(account.models) { model in Text(model.display_name).tag(model.slug) }
          }
        } else if !account.hasSession {
          Text("Use your ChatGPT plan").font(.headline)
          Text(
            "Sign in with OpenAI to allow eligible requests to use your plan or enabled credits. Leodive never receives your password."
          ).font(.subheadline)
          Button {
            account.signIn()
          } label: {
            Text("Continue with ChatGPT").fontWeight(.semibold).frame(maxWidth: .infinity).padding(
              .vertical, 12)
          }.foregroundStyle(.black).background(.white, in: Capsule())
          if (try? Vault.read("registration") as Registration?) != nil {
            Button("Use a different account") { account.signIn(new: true) }
          }
        } else {
          Button("Retry connection", action: account.restore)
        }
        HStack {
          Link("Manage usage", destination: URL(string: "https://chatgpt.com/settings/usage")!)
          Spacer()
          if account.hasSession { Button("Sign out", action: account.signOut) }
        }.font(.subheadline)
      } else {
        Text(
          "Use local maths, times, searches and app controls. Voice actions are optional."
        ).font(.subheadline)
      }
    }.card().disabled(recording || account.busy)
  }

  private func consumeEntry() {
    guard phase == .active, let time = entry.requested else { return }
    entry.requested = nil
    guard time.duration(to: .now) < .seconds(4), !account.welcome else { return }
    startTalk()
  }

  private func startTalk() {
    guard !showReader, !inSession, !blocked, !starting, !recording, phase == .active else { return }
    starting = true
    typing = false
    narrator.stop()
    status = nil
    steps = []
    account.suggestion = nil
    Task {
      defer { starting = false }
      await narrator.prepareForMicrophone()
      if phase == .active && !blocked { await voice.start(autoFinish: true) }
    }
  }

  private func review(_ text: String, fromPlan: Bool) {
    let query = fromPlan ? text : answer?.followUp(text) ?? navigation.searchPreview(text) ?? text
    account.suggestion = nil
    answer = nil
    switch navigation.resolve(query) {
    case .open(let app):
      steps = [
        Step(
          title: app.app.rawValue, value: app.rawValue, symbol: "arrow.up.forward.app",
          destination: app)
      ]
    case .guide(let tab): status = tab.rawValue + ". Say “Tap it” to review."
    case .explain(let message): status = message
    case .unknown:
      steps = Planner.plan(query) ?? []
      answer = AnswerContext(query, steps: steps)
      if steps.isEmpty { status = "Try a single supported action." }
      if answer == nil { navigation = Navigation() }
    }
  }
  private func narrate(_ line: String, _ cue: LeoCue? = nil) {
    guard !inSession, spokenUpdates, phase == .active, !recording else { return }
    narrator.say(line, cue: cue)
  }

  private func ask() {
    account.send(voice.text)
    awaitingReply = account.prompting
    if awaitingReply { narrate("Checking with ChatGPT.", .checking) }
  }

  private func describeReview() {
    if let last = steps.last {
      if let target = last.destination { narrate(target.rawValue + " is ready to open.", .review) }
      else if last.link != nil { narrate("Your search is ready to review.", .review) }
      else { narrate(VoiceRoute.spokenResult(voice.text) ?? last.value) }
    } else { narrate(status ?? "Please try again.") }
  }

  private func announceOpen(_ url: URL, _ target: Destination, search: Bool = false) {
    guard phase == .active, !recording else { return }
    // Queue playback while foregrounded. Navigation never waits for audio activation.
    if spokenUpdates {
      narrator.say((search ? "Searching " : "Opening ") + target.rawValue + ".",
                   cue: .handoff(target.rawValue, search: search), handoff: true)
    }
    open(url, target: target)
  }

  private func dispatchSearch(_ match: Step, spoken: Bool = false) {
    guard phase == .active, !blocked, !recording, match == Planner.explicitSearch(voice.text),
      let url = match.link, let target = Destination(rawValue: match.title) else { return }
    typing = false
    spokenRequest = nil
    account.suggestion = nil
    answer = nil
    steps = []
    if spoken { announceOpen(url, target, search: true) }
    else { open(url, target: target) }
  }

  private func open(_ url: URL, target: Destination?) {
    let options: [UIApplication.OpenExternalURLOptionsKey: Any] =
      url.scheme == "https" ? [.universalLinksOnly: true] : [:]
    UIApplication.shared.open(url, options: options) { accepted in
      if accepted, let target { navigation.noteRequest(target) }
      if !accepted { navigation = Navigation() }
      if !accepted { narrate("I couldn’t open that app.", .failed) }
      status =
        accepted
        ? "Request sent. Check the destination."
        : "Couldn’t open the destination. Check the app or shortcut."
    }
  }
}
extension View {
  fileprivate func card() -> some View {
    padding(18).frame(maxWidth: .infinity, alignment: .leading).background(
      .thinMaterial, in: RoundedRectangle(cornerRadius: 22))
  }
}
