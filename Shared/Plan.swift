import Foundation

enum Service: String, CaseIterable {
    case maps = "Apple Maps", google = "Google Maps", waze = "Waze"
    case spotify = "Spotify", youtube = "YouTube", store = "App Store"

    var endpoint: String {
        switch self {
        case .maps: return "https://maps.apple.com/?q="
        case .google: return "https://www.google.com/maps/search/?api=1&query="
        case .waze: return "https://waze.com/ul?q="
        case .spotify: return "https://open.spotify.com/search/"
        case .youtube: return "https://www.youtube.com/results?search_query="
        case .store: return "itms-apps://apps.apple.com/search?term="
        }
    }

    var example: String {
        switch self {
        case .maps, .google: return "Sydney Opera House"
        case .waze: return "Brisbane Airport"
        case .youtube: return "Bluey videos"
        case .spotify: return "piano music"
        case .store: return "weather"
        }
    }

    func link(_ query: String) -> URL? {
        guard !query.isEmpty, query.count <= 180, query != ".", query != "..",
              let safe = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { return nil }
        return URL(string: endpoint + safe)
    }
}

struct Step: Equatable {
    let title: String
    let value: String
    var link: URL? = nil
    var symbol: String = "equal"
    var destination: Destination? = nil
}

enum Planner {
    static let examples = [
        "Multiply seven by eight, then add four, then divide by three",
        "Time in London then time in Sydney",
        "Convert 12 miles to km",
        "Search YouTube for Bluey videos"
    ]

    static let zones = ["sydney":"Australia/Sydney", "melbourne":"Australia/Melbourne",
        "brisbane":"Australia/Brisbane","perth":"Australia/Perth","adelaide":"Australia/Adelaide",
        "auckland":"Pacific/Auckland","london":"Europe/London","new york":"America/New_York",
        "paris":"Europe/Paris","los angeles":"America/Los_Angeles","tokyo":"Asia/Tokyo",
        "dubai":"Asia/Dubai","singapore":"Asia/Singapore","hong kong":"Asia/Hong_Kong",
        "berlin":"Europe/Berlin","delhi":"Asia/Kolkata","san francisco":"America/Los_Angeles"]

    static func localReply(_ command: String, now: Date = Date()) -> String? {
        guard let steps = plan(command, now: now), steps.allSatisfy({ $0.link == nil }) else { return nil }
        return steps.map { $0.title + " is " + $0.value }.joined(separator: ". ")
    }

    static func plan(_ raw: String, now: Date = Date()) -> [Step]? {
        guard raw.utf8.count <= 2000, raw.count <= 500,
              !raw.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) && $0.value != 0x200D ||
                      CharacterSet.newlines.contains($0) || $0.properties.isBidiControl
              }),
              !raw.contains("://") else { return nil }
        let normalized = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let folded = normalized.replacingOccurrences(
            of: #"(?i)^((?:open|launch) (?:the )?(?:youtube|apple maps|google maps|waze|spotify|app store)(?: app)?),? (?:and )?then (search for|find|look up|show me|navigate to) "#,
            with: "$1 and $2 ", options: .regularExpression)
        let parts = folded.replacingOccurrences(of: #"(?i)\b(?:and\s+)?then\b"#, with: "\n", options: .regularExpression)
            .components(separatedBy: "\n").map {
                var part = $0.trimmingCharacters(in: .whitespaces.union(.init(charactersIn: ",!?")))
                if part.last == "." { part.removeLast() }
                return part
            }
        guard parts.count <= 5, !parts.contains("") else { return nil }
        var result = [Step]()
        var prior: String?
        for text in parts {
            let numeric = text.replacingOccurrences(of: #"(?<![0-9.])\.(?=[0-9])"#, with: "0.", options: .regularExpression)
            let lower = numeric.lowercased().replacingOccurrences(of: "’", with: "'")
            if let search = search(text) {
                result.append(search)
                prior = nil
            } else if let city = cityName(lower),
                      let id = zones[city], let zone = TimeZone(identifier: id) {
                let fmt = DateFormatter()
                fmt.locale = Locale(identifier: "en_AU")
                fmt.timeZone = zone
                fmt.dateFormat = "EEE d MMM · h:mm a"
                result.append(Step(title: city.capitalized, value: fmt.string(from: now), symbol: "clock"))
                prior = nil
            } else if let conversion = convert(lower) {
                result.append(conversion)
                prior = nil
            } else {
                var expression = numeric
                if let command = lower.wholeMatch(of: #/(add|plus|minus|subtract|multiply|divide|times) (?:by )?(.+)/#),
                   Calculation.number(String(command.2)) != nil {
                    // “Subtract twenty three” has one operand, never 20 minus 3.
                    guard let last = prior else { return nil }
                    expression = last + " " + numeric
                }
                guard let calc = Calculation.parse(expression), calc.expected.isFinite else { return nil }
                let value = display(calc.expected)
                result.append(Step(title: calc.title, value: value))
                prior = Double(value) == calc.expected ? value : nil
            }
        }
        return result
    }

    private static func display(_ n: Double) -> String {
        n.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...9)))
    }

    private static func cityName(_ text: String) -> String? {
        if let match = text.wholeMatch(of: #/(?:what time is it|(?:what(?:'s| is) (?:the )?)?time) in ([a-z ]+)/#) {
            return match.1 == "new york city" ? "new york" : String(match.1)
        }
        if text.hasSuffix(" time") { return String(text.dropLast(5)) }
        return nil
    }

    private static func convert(_ text: String) -> Step? {
        let units = text.replacingOccurrences(of: #"(?<=[0-9])\s*°?\s*(?=[a-z])"#, with: " ", options: .regularExpression)
        guard let m = units.wholeMatch(of: #/(?:convert )?(-?[a-z0-9. ]+) ([a-z]+) (?:to|in) ([a-z]+)/#)
        else { return nil }
        let raw = String(m.1)
        let negative = raw.hasPrefix("-")
        guard let parsed = Calculation.number(negative ? String(raw.dropFirst()) : raw),
              let value = Double(parsed) else { return nil }
        let x = negative ? -value : value
        let names = ["miles":"mi","mile":"mi","kilometres":"km","kilometers":"km",
                     "kilograms":"kg","pounds":"lb","lbs":"lb","fahrenheit":"f","celsius":"c",
                     "feet":"ft","metres":"m","meters":"m"]
        let a = names[String(m.2)] ?? String(m.2)
        let b = names[String(m.3)] ?? String(m.3)
        let y: Double
        switch (a,b) {
        case ("mi","km"): y = x * 1.609344
        case ("km","mi"): y = x / 1.609344
        case ("kg","lb"): y = x / 0.45359237
        case ("lb","kg"): y = x * 0.45359237
        case ("ft","m"): y = x * 0.3048
        case ("m","ft"): y = x / 0.3048
        case ("c","f"): y = x * 1.8 + 32
        case ("f","c"): y = (x - 32) / 1.8
        default: return nil
        }
        return Step(title: display(x) + " " + a, value: display(y) + " " + b, symbol: "ruler")
    }

    private static func search(_ text: String) -> Step? {
        let lower = text.lowercased()
        for service in Service.allCases {
            let name = service.rawValue.lowercased()
            guard lower.contains(name) else { continue }
            let open = "(?:(?:open|launch) (?:the )?)?" + name + "(?: app)?(?:,? and|,)? "
            var query: String?
            for prefix in ["search (?:the )?" + name + "(?: app)? for ",open + "(?:search for|find|look up|show me) ",
                           open + "navigate to "] {
                if prefix.hasSuffix("navigate to ") && ![.waze, .google, .maps].contains(service) { continue }
                if let range = lower.range(of: "^" + prefix, options: .regularExpression) {
                    query = String(text.dropFirst(lower.distance(from: lower.startIndex, to: range.upperBound)))
                    break
                }
            }
            let tails = [" on " + name, " in " + name]
            if query == nil, let tail = tails.first(where: lower.hasSuffix),
               let start = ["find ", "search for ", "look up ", "show me "].first(where: lower.hasPrefix),
               text.count > start.count + tail.count {
                query = String(text.dropFirst(start.count).dropLast(tail.count))
            }
            guard let q = query?.trimmingCharacters(in: .whitespaces), let link = service.link(q),
                  q.range(of: #"(?i)\band (?:open|send|play|buy|delete|navigate|search)\b"#, options: .regularExpression) == nil
            else { continue }
            return Step(title: service.rawValue, value: q, link: link, symbol: "magnifyingglass")
        }
        return nil
    }
}

extension Planner {
    /// Only a single explicit search can leave the app without a second tap.
    /// Never use a link supplied by a model or inferred from recent app history.
    static func directSearch(_ steps: [Step]?) -> Step? {
        guard let steps, steps.count == 1, let step = steps.first,
              let service = Service(rawValue:step.title),
              let link = step.link, link == service.link(step.value),
              step.value.range(of: #"(?i)\b(then|afterwards|instead|cancel|never mind|stop listening|actually|or|except|don't|don’t|do not)\b|\band\s+(?:tap|click|open|send|play|call|share|delete|start|buy|navigate|search|post|message|go|run|download)\b"#, options:.regularExpression) == nil
        else { return nil }
        return step
    }
}

/// A successful link handoff does not prove the app is still in front.
/// Remember only its name, and ask for a tap before sending any new words.
struct SearchContext {
    let service: Service
    let sent: ContinuousClock.Instant

    func followUp(_ phrase: String, now: ContinuousClock.Instant = .now) -> String? {
        guard now >= sent, now < sent.advanced(by:.seconds(90)),
              let prefix = phrase.range(of:#"^search (?:again )?for "#,options:[.regularExpression,.caseInsensitive]),
              !Service.allCases.contains(where:{ phrase.localizedCaseInsensitiveContains($0.rawValue) })
        else { return nil }
        let query = String(phrase[prefix.upperBound...])
        guard query.range(of:#"(?i)\b(on|using|via|instead|within|in the app)\b"#, options:.regularExpression) == nil else { return nil }
        let candidate = "Search " + service.rawValue + " for " + query
        guard Planner.directSearch(Planner.plan(candidate))?.title == service.rawValue else { return nil }
        return candidate
    }
}

extension Planner {
    /// A direct handoff must stand on the original command alone, even in ChatGPT mode.
    static func explicitSearch(_ command: String) -> Step? {
        guard let text = GuideRequest.validText(command),
              let step = directSearch(plan(text)),
              step.value.range(of: #"(?i)\b(please stop|wait|no|scratch that|on second thought|but|open|launch|send|share|delete|purchase|switch to|navigate to)\b|[;\n]"#, options:.regularExpression) == nil,
              Service.allCases.allSatisfy({ !step.value.localizedCaseInsensitiveContains($0.rawValue) })
        else { return nil }
        return step
    }
}
