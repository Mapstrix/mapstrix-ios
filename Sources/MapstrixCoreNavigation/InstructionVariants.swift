import Foundation
import MapstrixDirections

public extension VisualInstruction {
    /// The instruction's text from longest to shortest, for displays that pick the longest one that fits (CarPlay):
    /// the full text, the text with abbreviations ("St" for "Street"), then only its first part ("A4").
    var textVariants: [String] {
        let words = components.filter { !$0.text.isEmpty && $0.type != "lane" }
        let short = words.map { $0.abbreviation ?? $0.text }.joined(separator: " ").replacingOccurrences(of: " / ", with: "/")
        var seen = Set<String>()
        return [text, short, words.first.map { $0.abbreviation ?? $0.text }]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .sorted { $0.count > $1.count }
    }
}
