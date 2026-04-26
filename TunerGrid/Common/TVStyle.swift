import SwiftUI
import UIKit

enum TV {
    static let bg      = Color(red: 0.051, green: 0.071, blue: 0.094)
    static let panel   = Color(red: 0.102, green: 0.137, blue: 0.188)
    static let panel2  = Color(red: 0.125, green: 0.161, blue: 0.227)
    static let line2   = Color(red: 0.122, green: 0.165, blue: 0.235)
    static let ink     = Color(red: 0.910, green: 0.933, blue: 0.969)
    static let ink2    = Color(red: 0.682, green: 0.722, blue: 0.788)
    static let ink3    = Color(red: 0.420, green: 0.467, blue: 0.565)
    static let accent  = Color(red: 0.176, green: 0.831, blue: 0.749)

    static let bgUIColor = UIColor(red: 0.051, green: 0.071, blue: 0.094, alpha: 0.90)
    static let accentUIColor = UIColor(red: 0.176, green: 0.831, blue: 0.749, alpha: 1)
    static let inkUIColor = UIColor(white: 0.93, alpha: 1)
    static let mutedInkUIColor = UIColor(white: 0.65, alpha: 1)

    static let rowH: CGFloat = 96
    static let railW: CGFloat = 168
    static let slotW: CGFloat = 280
    static let topBarH: CGFloat = 100
    static let timeH: CGFloat = 48
    static let pxPerMin: CGFloat = slotW / 30
    static let totalSlots: Int = 14
    static let screenInset: CGFloat = 0
    static let verticalInset: CGFloat = 0
}

enum ChannelFormatting {
    static func numberLabel(_ number: Double) -> String {
        number == number.rounded() ? "\(Int(number))" : String(format: "%.1f", number)
    }
}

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
        "\(rangeFormatter.string(from: start).lowercased()) - \(rangeFormatter.string(from: end).lowercased())"
    }
}
