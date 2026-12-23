import Foundation
@main struct RouteChecks {
  static func main() {
    let now = ContinuousClock.now
    var nav = Navigation()
    func expect(_ text: String, _ target: Destination?, after: Int = 0) {
      let result = VoiceRoute.destination(text, using: nav, now: now.advanced(by: .seconds(after)))
      precondition(result == target, "Unexpected route for " + text)
    }
    expect("Tap Stopwatch", nil)
    expect("Open Clock then find the tab for other cities", .world)
    expect("Open Clock then take me to Stopwatch", .stopwatch)
    expect("Open Clock then tap Stopwatch and start", nil)
    expect("Open Clock, where is Keyboard?", nil)
    expect("Open Calculator", .calculator)
    nav.noteRequest(.calculator, now: now)
    nav.noteRequest(.world, now: now)
    expect("Switch back", .calculator)
    expect("Tap Stopwatch", .stopwatch)
    expect("Tap Stopwatch", nil, after: 91)
    expect("Switch back", nil, after: 90)
    for bad in ["Don’t open Clock", "Tap Stopwatch?", "Stop listening", "Open Clock and then delete alarms", "Tap Stopwatch then reset", "Open Instagram search for a name", "Tap it", "Go there", "Tap Settings"] {
      expect(bad, nil)
    }
    _ = nav.resolve("Where is Stopwatch?", now: now)
    expect("Go there", .stopwatch)
    expect("Go there", nil, after: 91)
    precondition(VoiceRoute.spokenResult("Multiply seven by eight") == "That’s 56.")
    precondition(VoiceRoute.spokenResult("Open Clock then tap World Clock") == "I’d use World Clock in Clock.")
    precondition(VoiceRoute.spokenResult("Search YouTube for Bluey videos") == nil)
    precondition(VoiceRoute.spokenResult("Time in London")?.contains("in London") == true)
    for request in ["Tap Stopwatch","Tap stop watch","Open Clock then tap Stopwatch"] {
      precondition(VoiceRoute.clockTurn(request, afterHandoff: false) == .stopwatch)
    }
    precondition(VoiceRoute.clockTurn("Tap World Clock", afterHandoff:true) == .world)
    for request in ["Open Calculator","Stop listening","Open Clock then tap Alarms","Tap Start",
                    "Tap World Clock then tap Stopwatch","Do not tap Stopwatch","Open Settings","Tap Stopwatch?"] {
      precondition(VoiceRoute.clockTurn(request, afterHandoff:true) == nil)
    }
    let start = ContinuousClock.now
    for _ in 0..<1000 { expect("Open Clock then find the tab for other cities", .world) }
    print("Route checks passed. 1000 decisions:", start.duration(to: .now))
  }
}
