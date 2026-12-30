import SwiftUI

/// How much room each message gets in the list. Chosen in Settings and kept on this phone.
enum Density: String, CaseIterable, Identifiable {
    case compact, comfortable, spacious

    /// The key the choice is saved under. The list and Settings both read it, so a change shows at once.
    static let key = "density"

    var id: Self { self }
    var name: String { rawValue.capitalized }

    var iconSize: CGFloat {
        switch self {
        case .compact: 30
        case .comfortable: 36
        case .spacious: 44
        }
    }

    /// Space above and below a message.
    var padding: CGFloat {
        switch self {
        case .compact: 7
        case .comfortable: 11
        case .spacious: 16
        }
    }

    /// Space between the title and the text.
    var lineGap: CGFloat {
        switch self {
        case .compact: 1
        case .comfortable: 2
        case .spacious: 4
        }
    }

    /// How much of the text shows before you have to open the message.
    var summaryLines: Int {
        switch self {
        case .compact: 2
        case .comfortable: 3
        case .spacious: 5
        }
    }

    /// Only spacious has the room for full-size text. The other two would just be a small list with big ideas.
    var font: Font { self == .spacious ? .body : .subheadline }
}
