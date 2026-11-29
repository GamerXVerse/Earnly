import Foundation

/// Independently evaluates bounded rational expressions attached to offline math items.
enum MathVerification {
    private struct Fraction: Hashable {
        let numerator: Int64
        let denominator: Int64

        init?(_ numerator: Int64, _ denominator: Int64 = 1) {
            guard denominator != 0 else { return nil }
            let sign: Int64 = denominator < 0 ? -1 : 1
            var a = abs(numerator), b = abs(denominator)
            while b != 0 { (a, b) = (b, a % b) }
            let reducedNumerator = sign * numerator / a
            let reducedDenominator = sign * denominator / a
            guard abs(reducedNumerator) <= 1_000_000, reducedDenominator <= 1_000_000 else { return nil }
            self.numerator = reducedNumerator
            self.denominator = reducedDenominator
        }

        init?(_ text: String) {
            let text = text.replacingOccurrences(of: "−", with: "-")
            // Terminating decimals such as 2.5 or -0.75 are exact rationals.
            if text.range(of: "^-?[0-9]+\\.[0-9]{1,4}$", options: .regularExpression) != nil {
                let pieces = text.split(separator: ".")
                let scale = Int64(pow(10.0, Double(pieces[1].count)))
                guard let whole = Int64(pieces[0].replacingOccurrences(of: "-", with: "")),
                      let fraction = Int64(pieces[1]), whole <= 1_000_000 else { return nil }
                let magnitude = whole * scale + fraction
                self.init(text.hasPrefix("-") ? -magnitude : magnitude, scale)
                return
            }
            let parts = text.split(separator: "/", omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count), let numerator = Int64(parts[0]),
                  (-1_000_000...1_000_000).contains(numerator) else { return nil }
            let denominator = parts.count == 2 ? Int64(parts[1]) : 1
            guard let denominator, (1...1_000_000).contains(denominator) else { return nil }
            self.init(numerator, denominator)
        }

        func applying(_ op: Substring, to other: Fraction) -> Fraction? {
            let a = numerator, b = denominator, c = other.numerator, d = other.denominator
            switch op {
            case "+": return Fraction(a * d + c * b, b * d)
            case "-": return Fraction(a * d - c * b, b * d)
            case "*": return Fraction(a * c, b * d)
            case "/": return Fraction(a * d, b * c)
            default: return nil
            }
        }

        func applying(_ op: Substring) -> Fraction? {
            if op == "floor" {
                let quotient = numerator / denominator
                return Fraction(numerator % denominator < 0 ? quotient - 1 : quotient)
            }
            guard op == "sqrt", numerator >= 0 else { return nil }
            let top = Int64(Double(numerator).squareRoot())
            let bottom = Int64(Double(denominator).squareRoot())
            guard top * top == numerator, bottom * bottom == denominator else { return nil }
            return Fraction(top, bottom)
        }
    }

    static func matches(_ expression: String, answers: [String], key: Int, unit: String?) -> Bool {
        let tokens = expression.split(separator: " ")
        guard (1...40).contains(tokens.count), answers.indices.contains(key) else { return false }
        var stack: [Fraction] = []
        for token in tokens {
            if let number = Fraction(String(token)) {
                stack.append(number)
            } else if token == "sqrt" || token == "floor" {
                guard let result = stack.popLast()?.applying(token) else { return false }
                stack.append(result)
            } else {
                guard let rhs = stack.popLast(), let lhs = stack.popLast(),
                      let result = lhs.applying(token, to: rhs) else { return false }
                stack.append(result)
            }
        }
        let values = answers.compactMap { answer -> Fraction? in
            if let unit {
                guard answer.hasSuffix(" " + unit) else { return nil }
                return Fraction(String(answer.dropLast(unit.count + 1)))
            }
            return Fraction(answer)
        }
        return stack.count == 1 && values.count == answers.count && Set(values).count == values.count
            && values[key] == stack[0]
    }
}
