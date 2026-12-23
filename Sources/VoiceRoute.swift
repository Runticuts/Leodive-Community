import Foundation

enum VoiceRoute {
  static func clockTurn(_ input: String, afterHandoff: Bool) -> Destination? {
    var history = Navigation()
    if afterHandoff { history.noteRequest(.clock) }
    let text = Navigation.clean(input)
    guard GuideRequest.validText(input) != nil, !input.contains("?") else { return nil }
    let aliases: [String: Destination] = ["tap stop watch": .stopwatch, "tap stopwatch": .stopwatch,
      "tap world clock": .world, "open clock then tap stop watch": .stopwatch,
      "switch to world clock": .world, "switch to stopwatch": .stopwatch]
    if let tab = aliases[text] { return tab }
    guard let tab = destination(input, using: history), [.world, .stopwatch].contains(tab) else { return nil }
    return tab
  }

  // Only destinations from the fixed catalogue. Never open model-provided URLs.
  static func destination(_ input: String, using history: Navigation, now: ContinuousClock.Instant = .now) -> Destination? {
    guard GuideRequest.validText(input) != nil, !input.contains("?") else { return nil }
    let text = Navigation.clean(input)
    var context = history
    if ["switch back", "previous app", "switch to the last app", "tap it", "go there", "open it", "click that one"].contains(text) {
      guard case .open(let target) = context.resolve(text, now: now) else { return nil }
      return target
    }
    if let exact = Navigation.explicitVoiceTarget(input) { return exact }
    // Leave questions, negation, edits, countdowns and ambiguous phrases for review.
    let prefixes = ["open clock then ", "open clock and then ", "open clock and ", "open the clock app then ", "open the clock and ", "in clock "]
    var part = text
    if let prefix = prefixes.first(where: text.hasPrefix) {
      part.removeFirst(prefix.count)
    } else {
      guard case .open = context.resolve(text, now: now), context.current?.app == .clock else { return nil }
    }
    guard ["tap ", "click ", "choose ", "go to ", "switch to ", "find the tab for ", "take me to "].contains(where: part.hasPrefix) else { return nil }
    if part.hasPrefix("take me to ") { part = "go to " + part.dropFirst(11) }
    var blank = Navigation()
    guard case .open(let tab) = blank.resolve("open clock then " + part, now: now), tab.isTab else { return nil }
    return tab
  }

  static func spokenResult(_ suggestion: String) -> String? {
    if let tab = Navigation.explicitVoiceTarget(suggestion), tab.isTab {
      return "I’d use " + tab.rawValue + " in Clock."
    }
    guard let steps = Planner.plan(suggestion), let last = steps.last,
          steps.allSatisfy({ $0.link == nil && $0.destination == nil }) else { return nil }
    if steps.allSatisfy({ $0.symbol == "clock" }) {
      return steps.map { "It’s " + ($0.value.components(separatedBy: " · ").last ?? $0.value) + " in " + $0.title }.joined(separator: ". ") + "."
    }
    guard steps.allSatisfy({ $0.symbol == "equal" || $0.symbol == "ruler" }) else { return nil }
    return "That’s " + last.value + "."
  }
}
