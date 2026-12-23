import AppIntents
import SwiftUI

@MainActor final class TalkEntry: ObservableObject {
  static let shared = TalkEntry()
  @Published var requested: ContinuousClock.Instant?
}

struct StartCommunityTalk: AppIntent {
  static var title: LocalizedStringResource = "Talk to Leo"
  static var description = IntentDescription("Open Leodive Community and listen for one command.")
  static var openAppWhenRun: Bool { true }
  static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
  @MainActor func perform() async throws -> some IntentResult {
    TalkEntry.shared.requested = .now
    return .result()
  }
}

struct CommunityShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: StartCommunityTalk(), phrases: [
      "Talk to \(.applicationName)", "Start listening in \(.applicationName)"
    ], shortTitle: "Talk to Leo", systemImageName: "waveform")
  }
}
