import Foundation

/// Pulls currency-shaped numbers out of a receipt's text.
///
/// Responsibilities:
/// - Find every plausible amount and rank them.
///
/// ## Why this is purely numeric
/// Vision cannot recognise Hebrew, so a Hebrew receipt yields correct digits and unusable
/// words — there is no `סה"כ` to anchor on. Digits, though, are the same glyphs in every
/// script, so a numeric approach works for Hebrew, English and anything else without
/// knowing which it is looking at.
///
/// Taking plain text rather than Vision observations means PDF-imported receipts, whose
/// `ocrText` is already real text, get the same treatment for free.
///
/// ## The ranking is a heuristic
/// Largest wins, which is right on a card receipt and wrong when a bigger number appears.
/// The rest are offered as alternatives rather than discarded, because there is no reliable
/// way to tell most of those cases apart without reading the labels.
///
/// ## Cash receipts, and why largest alone was wrong
/// Paying cash prints three numbers — payable, tendered, change — and largest picks the
/// tendered. Measured against real receipts that is not a rare edge: a 13.20 shop paid with
/// a 100.00 note was pre-filled as 100.00, off by 86.80, and these are precisely the
/// receipts that matter most here because cash spending appears on no card statement.
///
/// The three are related by arithmetic, so they can be found without reading a single
/// label: `payable + change = tendered`. Which addend is the payable then comes from how
/// often each is printed — see `AmountCandidate.occurrences`.
///
/// **A VAT block satisfies the same equation**, which is the trap. These receipts print
/// `net + VAT = total`, and at Israel's 18% the VAT is 18/118 of the total — so 19.32 plus
/// 3.48 making 22.80 looks exactly like a change triple and would pick the net or the VAT
/// over the real total. Triples whose smaller addend sits at a known VAT ratio are
/// therefore rejected outright.
enum ReceiptAmountParser {

    /// Digits with a two-digit fraction, optionally grouped: `52.30`, `1,234.56`, `1.234,56`.
    private static let pattern = #"\d+(?:[.,]\d{3})*[.,]\d{2}"#

    /// VAT-inclusive ratios of tax to total, which a `net + VAT = total` block matches.
    ///
    /// Israel moved from 17% to 18% in January 2025, so receipts of both rates are in
    /// circulation. The tolerance is deliberately tight: a 15% rate would sit at 0.1304,
    /// and a real change triple has been seen at 0.132 — a wide band would reject it.
    private static let vatRatios: [Decimal] = [
        Decimal(18) / Decimal(118),
        Decimal(17) / Decimal(117)
    ]
    private static let vatRatioTolerance = Decimal(string: "0.003")!

    /// Every amount found, largest first, without duplicates.
    static func candidates(in text: String?) -> [AmountCandidate] {
        guard let text, !text.isEmpty,
              let regex = try? NSRegularExpression(pattern: pattern)
        else { return [] }

        let full = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: full.length))

        // Counted before de-duplicating: how often a value is printed is the only signal
        // separating the payable from the cash tendered.
        var counts: [Decimal: Int] = [:]
        var firstText: [Decimal: String] = [:]
        var order: [Decimal] = []

        for match in matches where isStandalone(match.range, in: full) {
            let matched = full.substring(with: match.range)
            guard let value = decimal(from: matched), value > 0 else { continue }
            if counts[value] == nil {
                firstText[value] = matched
                order.append(value)
            }
            counts[value, default: 0] += 1
        }

        return order
            .map { AmountCandidate(value: $0, text: firstText[$0] ?? "", occurrences: counts[$0] ?? 1) }
            .sorted { $0.value > $1.value }
    }

    /// The value to offer first: the amount payable where one can be identified, else the
    /// largest number on the receipt.
    static func bestGuess(in text: String?) -> AmountCandidate? {
        let found = candidates(in: text)
        return amountPayable(among: found) ?? found.first
    }

    /// The payable half of a `payable + change = tendered` triple, if the receipt holds one.
    ///
    /// Returns `nil` rather than guessing whenever the evidence is thin — an ambiguous
    /// triple leaves the caller on the largest-wins default, which is right for the card
    /// receipts that make up most of the library.
    static func amountPayable(among candidates: [AmountCandidate]) -> AmountCandidate? {
        for tendered in candidates {
            // A till prints the cash tendered once. A value printed twice is a total, not
            // a note handed over, so it cannot be the top of the triple.
            guard tendered.occurrences == 1 else { continue }

            for (index, first) in candidates.enumerated() {
                for second in candidates[(index + 1)...] {
                    guard first.value + second.value == tendered.value else { continue }
                    guard !isVATSplit(first.value, second.value, of: tendered.value) else { continue }

                    // The payable is printed again as the amount paid; the change is not.
                    let repeated = [first, second].filter { $0.occurrences > 1 }
                    guard repeated.count == 1 else { continue }
                    return repeated[0]
                }
            }
        }
        return nil
    }

    /// Whether `a + b = total` is a tax block rather than a cash payment.
    private static func isVATSplit(_ a: Decimal, _ b: Decimal, of total: Decimal) -> Bool {
        guard total > 0 else { return false }
        let ratio = min(a, b) / total
        return vatRatios.contains { abs(ratio - $0) <= vatRatioTolerance }
    }

    // MARK: - Private

    /// Rejects matches that are a fragment of a longer run of digits and separators.
    ///
    /// A date like `21.08.26` otherwise yields `21.08`, and part numbers do the same. A
    /// real amount is bounded by something that is not a digit and not a separator glued to
    /// more digits.
    private static func isStandalone(_ range: NSRange, in text: NSString) -> Bool {
        let before = range.location - 1
        if before >= 0 {
            let character = text.substring(with: NSRange(location: before, length: 1))
            if character.rangeOfCharacter(from: .decimalDigits) != nil { return false }
            if character == "." || character == "," { return false }
        }

        let after = range.location + range.length
        guard after < text.length else { return true }
        let character = text.substring(with: NSRange(location: after, length: 1))
        if character.rangeOfCharacter(from: .decimalDigits) != nil { return false }

        // A trailing separator only disqualifies the match when more digits follow it,
        // which is what makes `21.08.26` a date rather than an amount.
        if character == "." || character == "," {
            let next = after + 1
            guard next < text.length else { return true }
            return text.substring(with: NSRange(location: next, length: 1))
                .rangeOfCharacter(from: .decimalDigits) == nil
        }
        return true
    }

    /// Reads a value by the shape of its separators rather than by locale.
    ///
    /// `1.234,56` and `1,234.56` are both 1234.56, and a receipt does not say which
    /// convention it used. The rule: the last separator followed by exactly two digits is
    /// the decimal point, everything earlier is grouping. Trusting `Locale.current` instead
    /// would misread a German receipt on an English phone.
    static func decimal(from matched: String) -> Decimal? {
        guard let separatorIndex = matched.lastIndex(where: { $0 == "." || $0 == "," }) else {
            return Decimal(string: matched)
        }

        let whole = matched[matched.startIndex..<separatorIndex]
            .filter { $0.isNumber }
        let fraction = matched[matched.index(after: separatorIndex)...]

        guard !whole.isEmpty || !fraction.isEmpty else { return nil }
        return Decimal(string: "\(whole.isEmpty ? "0" : whole).\(fraction)")
    }
}
