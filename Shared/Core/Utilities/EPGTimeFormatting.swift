import Foundation

enum EPGTimeFormatting {
    static let headerFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mma"
        return formatter
    }()

    static let rangeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mma"
        return formatter
    }()

    static func range(start: Date, end: Date) -> String {
        let formatter = threadRangeFormatter()
        return "\(formatter.string(from: start).lowercased()) - \(formatter.string(from: end).lowercased())"
    }

    private static func threadRangeFormatter() -> DateFormatter {
        let key = "io.paratek.tunergrid.time.range"
        let dictionary = Thread.current.threadDictionary
        if let formatter = dictionary[key] as? DateFormatter {
            return formatter
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "h:mma"
        dictionary[key] = formatter
        return formatter
    }
}
