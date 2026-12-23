import Foundation

enum LeoCue: String, CaseIterable {
  case preview
  case checking
  case ready
  case youtube
  case stopwatch
  case world
  case opening
  case searching
  case review
  case send
  case cancel
  case retry
  case failed
  case unsure
  case signin
  case clock
  case maps
  case spotify
  case waze
  case settings
  var line: String {
    switch self {
    case .preview: return "Hi, I’m Leo. I’ll let you know how things are going."
    case .checking: return "I’ll check with ChatGPT."
    case .ready: return "All right, that’s ready to review."
    case .youtube: return "Searching YouTube."
    case .stopwatch: return "Opening Stopwatch."
    case .world: return "Opening World Clock."
    case .opening: return "Opening that now."
    case .searching: return "I’ll look that up."
    case .review: return "Have a look before I open it."
    case .send: return "Tap Ask ChatGPT to send it."
    case .cancel: return "Cancelled."
    case .retry: return "I didn’t catch that. Could you try again?"
    case .failed: return "I couldn’t open that one."
    case .unsure: return "I couldn’t verify that. Let’s check."
    case .signin: return "Sign in, or choose On iPhone."
    case .clock: return "Opening Clock."
    case .maps: return "Checking Maps."
    case .spotify: return "Searching Spotify."
    case .waze: return "Checking Waze."
    case .settings: return "Opening Settings."
    }
  }

  static func handoff(_ name: String, search: Bool) -> LeoCue {
    if search {
      switch name {
      case "YouTube": return .youtube
      case "Spotify": return .spotify
      case "Waze": return .waze
      case "Google Maps", "Apple Maps": return .maps
      default: return .searching
      }
    }
    switch name {
    case "Clock": return .clock
    case "World Clock": return .world
    case "Stopwatch": return .stopwatch
    case "Settings": return .settings
    default: return .opening
    }
  }
}
