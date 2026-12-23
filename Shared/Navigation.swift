import Foundation

/// Only these destinations may be passed to the user's Open App shortcut.
/// A transcript, model answer or web page can never provide a shortcut name.
enum Destination: String, CaseIterable {
    case clock = "Clock", calculator = "Calculator", settings = "Settings"
    case instagram = "Instagram", dropbox = "Dropbox", spotify = "Spotify"
    case waze = "Waze", youtube = "YouTube", maps = "Apple Maps", google = "Google Maps"
    case store = "App Store", chat = "ChatGPT", gallery = "Google AI Edge Gallery"
    case world = "World Clock", alarms = "Alarms", stopwatch = "Stopwatch", timers = "Timers"

    static let tabs: [Self] = [.world,.alarms,.stopwatch,.timers]
    var isTab: Bool { Self.tabs.contains(self) }
    var app: Self { isTab ? .clock : self }
    var shortcut: String { isTab ? "Leodive " + rawValue : "Leodive Open" }
    var input: String? {
        switch self {
        case .world,.alarms,.stopwatch,.timers: return nil
        case .maps: return "Maps"
        default: return rawValue
        }
    }
    var url: URL? {
        var parts = URLComponents()
        parts.scheme = "shortcuts"
        parts.host = "run-shortcut"
        var items = [URLQueryItem(name:"name",value:shortcut)]
        if let input {
            items += [.init(name:"input",value:"text"),.init(name:"text",value:input)]
        }
        parts.queryItems = items
        return parts.url
    }
}

struct Navigation {
    enum Decision: Equatable {
        case open(Destination), guide(Destination), explain(String), unknown
    }
    private(set) var current: Destination?
    private var history: [Destination] = []
    private var reference: Destination?
    private var expiry = ContinuousClock.now

    mutating func noteRequest(_ target: Destination, now: ContinuousClock.Instant = .now) {
        if now >= expiry { self = Self() }
        if let current, current.app != target.app {
            history.removeAll { $0.app == target.app || $0.app == current.app }
            history.insert(current, at:0)
            history = Array(history.prefix(2))
        }
        current = target
        reference = nil
        expiry = now.advanced(by:.seconds(90))
    }

    // Only for an explicit preview. Shortcuts can accept a request without opening the app.
    func searchPreview(_ command:String, now:ContinuousClock.Instant = .now) -> String? {
        guard now < expiry, let current, let service = Service(rawValue:current.rawValue),
              !Destination.allCases.contains(where:{ command.localizedCaseInsensitiveContains($0.rawValue) })
        else { return nil }
        return SearchContext(service:service,sent:now).followUp(command,now:now)
    }

    static func explicitVoiceTarget(_ raw:String) -> Destination? {
        var blank = Self()
        let text = clean(raw)
        guard text.hasPrefix("open ") || text.hasPrefix("launch "),
              case .open(let destination) = blank.resolve(raw) else { return nil }
        if destination.isTab {
            let name = destination.rawValue.lowercased()
            guard text == "open " + name || text == "open clock then tap " + name ||
                  text == "open clock and tap " + name else { return nil }
        }
        return destination
    }

    static func clean(_ command: String) -> String {
        command.lowercased().replacingOccurrences(of:",",with:" ")
            .trimmingCharacters(in:CharacterSet(charactersIn:"?!. ")).split(separator:" ").joined(separator:" ")
    }

    mutating func resolve(_ raw: String, now: ContinuousClock.Instant = .now) -> Decision {
        if now >= expiry { self = Self() }
        let chosen = reference
        reference = nil
        guard GuideRequest.validText(raw) != nil else { return .unknown }
        var text = Self.clean(raw)
        if ["tap it","click that one","go there","open it"].contains(text) {
            return chosen.map(Decision.open) ?? .unknown
        }
        if ["switch back","switch to the last app","previous app"].contains(text) {
            return history.first.map(Decision.open) ?? .unknown
        }
        if text == "go back two apps" {
            return history.count == 2 ? .open(history[1]) : .unknown
        }
        for prefix in ["go back to my ","go back to ","switch back to "] where text.hasPrefix(prefix) {
            var name = String(text.dropFirst(prefix.count))
            if name.hasSuffix(" app") { name.removeLast(4) }
            guard let recent = history.first(where: { $0.app.rawValue.lowercased() == name }) else { return .unknown }
            return .open(recent)
        }
        if text.hasPrefix("actually open ") { text.removeFirst("actually ".count) }
        if text.hasPrefix("no open ") && text.hasSuffix(" instead") {
            text.removeFirst(3)
            text.removeLast(" instead".count)
        }
        for prefix in ["open ","launch ","go to ","switch to ","take me to ","return to ","navigate to "] where text.hasPrefix(prefix) {
            var name = String(text.dropFirst(prefix.count))
            if name.hasPrefix("the ") { name.removeFirst(4) }
            if name.hasSuffix(" app") { name.removeLast(4) }
            if let target = Destination.allCases.first(where: { $0.rawValue.lowercased() == name }) {
                return .open(target)
            }
        }
        let explicit = ["open clock and then ","open clock then ","open clock and ","open the clock app then "].first(where:text.hasPrefix)
        guard explicit != nil || current?.app == .clock else { return .unknown }
        if let explicit { text.removeFirst(explicit.count) }
        if ["what tabs are available","what are my options","what can i tap"].contains(text) {
            return .explain("Clock tabs are World Clock, Alarms, Stopwatch and Timers.")
        }
        if ["which tab am i on","where am i"].contains(text), let current, explicit == nil {
            return .explain("Last requested " + current.rawValue + ". I can’t see the current screen.")
        }
        if let current, let index = Destination.tabs.firstIndex(of:current),
           ["next tab","previous tab"].contains(text) {
            let next = index + (text == "next tab" ? 1 : -1)
            return Destination.tabs.indices.contains(next) ? .open(Destination.tabs[next]) : .unknown
        }
        let guides = ["where is ","which tab is for ","where can i find "]
        let actions = ["tap ","choose ","click ","switch to ","go to ","find the tab for ","find the tab to ","find "]
        guard let prefix = (guides + actions).first(where:text.hasPrefix) else { return .unknown }
        var subject = String(text.dropFirst(prefix.count))
        if subject.hasPrefix("the ") && subject.hasSuffix(" tab") {
            subject = String(subject.dropFirst(4).dropLast(4))
        }
        let options: [(Destination,[String])] = [
            (.world,["world clock","other cities","the time in other cities","international time","time zones","the first tab"]),
            (.alarms,["alarms","alarm","wake up alarms","waking me up tomorrow","the second tab"]),
            (.stopwatch,["stopwatch","timing laps","my lap times","tracking a race","measuring a sprint","the third tab"]),
            (.timers,["timers","timer","a countdown","cooking an egg","the fourth tab"])
        ]
        guard let target = options.first(where:{ $0.1.contains(subject) })?.0 else { return .unknown }
        if guides.contains(prefix) {
            reference = target
            expiry = now.advanced(by:.seconds(90))
            return .guide(target)
        }
        return .open(target)
    }
}

/// Keep the original expression rather than continuing from rounded display text.
/// Only on-device answers qualify, never app searches or proposed shortcuts.
struct AnswerContext {
    private let expression: String
    private let isCity: Bool
    private let expires: ContinuousClock.Instant

    init?(_ command: String, steps: [Step]?, now: ContinuousClock.Instant = .now) {
        guard let steps, let last = steps.last,
              steps.allSatisfy({ $0.link == nil && $0.destination == nil && $0.symbol == last.symbol }),
              ["clock","equal"].contains(last.symbol) else { return nil }
        isCity = last.symbol == "clock"
        expression = command
        expires = now.advanced(by:.seconds(90))
    }

    func followUp(_ command: String, now: ContinuousClock.Instant = .now) -> String? {
        guard now < expires, GuideRequest.validText(command) != nil else { return nil }
        let text = Navigation.clean(command)
        if isCity {
            guard let prefix = ["and in ","what about ","how about "].first(where:text.hasPrefix) else { return nil }
            let city = String(text.dropFirst(prefix.count))
            return Planner.zones[city] == nil ? nil : "Time in " + city.capitalized
        }
        guard let m = text.wholeMatch(of:#/(add|subtract|divide|multiply|plus|minus|times) (?:that |it )?(?:by )?(.+)/#),
              Calculation.number(String(m.2)) != nil else { return nil }
        let combined = expression + " then " + m.1 + " " + m.2
        guard let steps = Planner.plan(combined), steps.allSatisfy({ $0.symbol == "equal" }) else { return nil }
        return String(combined)
    }
}
