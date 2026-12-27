/// What reading the text of a page told about it.
public enum PageReading: String, Equatable, Sendable, Codable {
    case readable
    /// Something is on the page but next to no text was read, as on a blurred photo.
    case unreadable
    /// Nothing is on the page, or a blur so strong that nothing is left of it.
    case blank
    /// The user kept the page whatever its reading told.
    case kept

    /// Letters and digits read on a page all covered by marks, below which it is unreadable: of 1046 real pages, sharp ones without a large picture have 449 or more
    /// and blurred ones none, while blurring sharp ones until they cannot be read leaves up to about 300.
    private static let minimumCharacters: Double = 300
    /// The share of a page covered by pictures from which their marks say nothing of the text to expect.
    private static let largePicture: Double = 0.3
    /// Below, a line is a guess.
    private static let minimumConfidence: Float = 0.5

    public init(lines: [TextLine], analysis: PageAnalysis) {
        guard !lines.isEmpty else {
            self = analysis.hasMarks ? .unreadable : .blank
            return
        }
        let characters = lines.filter { $0.confidence >= Self.minimumConfidence }.reduce(0) { $0 + $1.text.count { $0.isLetter || $0.isNumber } }
        let isGarbage = analysis.pictureFraction < Self.largePicture && Double(characters) < Self.minimumCharacters * analysis.markFraction
        self = isGarbage ? .unreadable : .readable
    }
}

/// Why a page needs a look before it is sent.
public enum PageProblem: Equatable, Sendable {
    case unreadable, blank
}
