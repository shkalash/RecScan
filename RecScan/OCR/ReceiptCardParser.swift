import Foundation

/// Finds the masked card digits printed on a receipt.
///
/// Responsibilities:
/// - Pull out the trailing digits of any masked card number in a receipt's text.
///
/// ## Why this works where the rest of the text does not
/// Vision cannot read Hebrew, so the words on these receipts — `מזומן`, `סיבוס` — are
/// unavailable. A masked card number is not a word: `****4470` and `*5514` are asterisks
/// and digits, which read as cleanly as the amounts do. So the one piece of payment
/// information that *can* be extracted automatically is the card's last four.
///
/// ## What the digits mean is not this type's problem
/// `4470` on these receipts is an Apple Pay device token, not the card it stands for, and
/// `5514` is a meal-card rather than a bank card. Mapping a token to an account needs
/// knowledge no receipt carries, so this reports exactly what was printed and leaves the
/// mapping to whoever holds the statements.
enum ReceiptCardParser {

    /// One or more mask glyphs, then four digits: `****4470`, `*5514`, `XXXX-XXXX-4470`.
    ///
    /// The mask is what separates a card number from any other four digits on the page, so
    /// at least one mask glyph is required. A bare `4470` is not matched.
    private static let pattern = #"[*xX•#]+[\s\-]*(\d{4})(?!\d)"#

    /// Every masked card ending printed on the receipt, in the order they appear.
    ///
    /// All of them, not just one: a split payment prints a card per tender, and deciding
    /// which matters belongs to whoever is reconciling against statements.
    static func cardEndings(in text: String?) -> [String] {
        guard let text, !text.isEmpty,
              let regex = try? NSRegularExpression(pattern: pattern)
        else { return [] }

        let full = text as NSString
        var found: [String] = []

        for match in regex.matches(in: text, range: NSRange(location: 0, length: full.length)) {
            let digits = full.substring(with: match.range(at: 1))
            guard !found.contains(digits) else { continue }
            found.append(digits)
        }
        return found
    }

    /// The first masked card ending on the receipt, or `nil` when none is printed.
    ///
    /// Absence is the common case and is not a failure: Apple and Wolt print "Apple Pay"
    /// or nothing at all, and a cash receipt has no card to print.
    static func cardEnding(in text: String?) -> String? {
        cardEndings(in: text).first
    }
}
