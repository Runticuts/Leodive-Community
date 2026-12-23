import Foundation

/// A validated intent. The planner can propose operands, never screen coordinates.
public struct Calculation: Equatable, Sendable {
    public enum Operation: String, Sendable, CaseIterable {
        case add = "Add", subtract = "Subtract", multiply = "Multiply", divide = "Divide"
        var symbol: String {
            switch self {
            case .add: return "+"
            case .subtract: return "−"
            case .multiply: return "×"
            case .divide: return "÷"
            }
        }
    }

    let left: String
    let operation: Operation
    let right: String

    public init?(_ left: String, _ operation: Operation, _ right: String) {
        guard let a = Self.number(left), let b = Self.number(right),
              operation != .divide || Double(b) != 0 else { return nil }
        self.left = a
        self.right = b
        self.operation = operation
    }

    var title: String { "\(left) \(operation.symbol) \(right)" }
    var expected: Double {
        let a = Double(left)!, b = Double(right)!
        switch operation {
        case .add: return a + b
        case .subtract: return a - b
        case .multiply: return a * b
        case .divide: return a / b
        }
    }

    static let digits = ["zero","one","two","three","four","five","six","seven","eight","nine",
                         "ten","eleven","twelve","thirteen","fourteen","fifteen","sixteen","seventeen","eighteen","nineteen"]
    static let tens = ["twenty","thirty","forty","fifty","sixty","seventy","eighty","ninety"]

    /// Calculator's English accessibility labels spell out both the operands
    /// and the result. After "point" every word must represent one digit.
    static func spokenDecimal(_ text: String, maxPlaces: Int) -> String? {
        let parts = text.components(separatedBy: " point ")
        guard parts.count == 2, let whole = number(parts[0]), !whole.contains(".") else { return nil }
        let words = parts[1].split(separator: " ")
        guard (1...maxPlaces).contains(words.count) else { return nil }
        var value = whole + "."
        for word in words {
            guard let digit = digits.prefix(10).firstIndex(of: String(word)) else { return nil }
            value += String(digit)
        }
        return value
    }

    static func number(_ raw: String) -> String? {
        let raw = raw.lowercased().trimmingCharacters(in: .whitespaces)
        if raw.contains(" point ") { return spokenDecimal(raw, maxPlaces: 3) }
        if raw.range(of: #"^(?:[0-9]{1,6}|[0-9]{1,3},[0-9]{3})(?:\.[0-9]{1,3})?$"#, options: .regularExpression) != nil {
            return raw.replacingOccurrences(of: ",", with: "")
        }
        if let i = digits.firstIndex(of: raw) { return String(i) }
        let parts = raw.split(separator: " ").map(String.init)
        guard let first = parts.first, let i = tens.firstIndex(of: first) else { return nil }
        let base = (i + 2) * 10
        if parts.count == 1 { return String(base) }
        guard parts.count == 2, let unit = digits.firstIndex(of: parts[1]), 1...9 ~= unit else { return nil }
        return String(base + unit)
    }

    public static func parse(_ command: String) -> Calculation? {
        var phrase = command.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"(?<=[a-z])-(?=[a-z])"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d),(?=\d{3}\b)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d)[x](?=\d)"#, with: " × ", options: .regularExpression)
            .replacingOccurrences(of: #"([+×÷*/−\-])"#, with: " $1 ", options: .regularExpression)
            .replacingOccurrences(of: #"[?,!;:=]|\.(?![0-9])"#, with: " ", options: .regularExpression)
        for (text, op) in [("multiplied by","multiply"),("divided by","divide"),("times","multiply"),
                           ("plus","add"),("minus","subtract"),("over","divide"),("multiplied","multiply"),
                           ("divided","divide"),("take away","subtract")] {
            phrase = phrase.replacingOccurrences(of: "\\b" + text + "\\b", with: op, options: .regularExpression)
        }
        let ignored: Set<String> = ["what","is","what's","whats","please","can","could","you","would","the","my","on",
                                    "in","open","launch","start","go","calculator","app","calculate","compute","do",
                                    "work","out","tap","press","type","enter","equal","equals","then","finish","clear",
                                    "ac","all","hit","me","tell","give","answer","result","use","using","now","and","first"]
        var words = phrase.split(whereSeparator: \.isWhitespace).map(String.init).filter { !ignored.contains($0) }
        let operators: [String: Operation] = ["multiply":.multiply, "×":.multiply, "x":.multiply, "*":.multiply,
                                               "divide":.divide, "÷":.divide, "/":.divide, "subtract":.subtract,
                                               "−":.subtract, "-":.subtract, "add":.add, "+":.add]
        let positions = words.indices.filter { operators[words[$0]] != nil }
        guard positions.count == 1, let index = positions.first, let op = operators[words[index]] else { return nil }
        if index == 0 {
            words.removeFirst()
            let reversed = op == .subtract && words.contains("from")
            words.removeAll { ["by", "from", "to"].contains($0) }
            guard words.count >= 2 else { return nil }
            for split in 1..<words.count {
                let a = words[..<split].joined(separator: " ")
                let b = words[split...].joined(separator: " ")
                if let result = Calculation(reversed ? b : a, op, reversed ? a : b) { return result }
            }
            return nil
        }
        let a = words[..<index].joined(separator: " ")
        let b = words[(index+1)...].drop(while: { $0 == "by" }).joined(separator: " ")
        return Calculation(a, op, b)
    }

    var keys: [String] {
        func tokens(_ value: String) -> [String] {
            value.map { $0 == "." ? "Point" : String($0) }
        }
        return ["All Clear"] + tokens(left) + [operation.rawValue] + tokens(right) + ["Equals"]
    }
}
