import Foundation

/// The machine-readable record of an export, carried inside the PDF itself.
///
/// Responsibilities:
/// - Describe each exported receipt in a form something can reconcile against statements.
///
/// ## Why it lives in the PDF rather than beside it
/// The export has two readers with different needs: an accountant, who wants one file of
/// pages they can look at, and an agent, which wants figures it can match against card
/// statements. A zip of PDF-plus-JSON would serve the second at the cost of the first, and
/// two files travel separately — forwarded, renamed, one of them dropped. Writing the data
/// into the PDF's own metadata means one file does both jobs and they cannot be separated.
///
/// Measured before being relied on: 200 receipts is roughly 31 KB of JSON, it round-trips
/// byte-for-byte, and a non-Apple reader (poppler) extracts it as valid JSON. 2000
/// receipts works too, so there is no practical ceiling against a PDF already holding
/// megabytes of images.
///
/// ## What it deliberately leaves out
/// Merchant and category: both are read off the page far better than this app records
/// them, and an empty column invites the reader to trust a blank as a fact. The receipts
/// are not the source of truth here — the statements are — so this carries only what is
/// needed to match a receipt to a line, or to notice that no line exists.
struct ReceiptSidecar: Codable, Equatable, Sendable {

    /// Bumped when the shape changes, so a reader can tell what it is looking at.
    static let currentVersion = 1

    /// One exported receipt.
    struct Entry: Codable, Equatable, Sendable {

        /// Purchase date, as printed on the receipt where one could be read.
        let date: String
        /// Amount payable. Absent when nobody has recorded one.
        ///
        /// A string, not a number: `Decimal` through `JSONEncoder` round-trips via
        /// `Double` and 12.50 comes back as 12.499999999999998. Money does not survive it.
        let amountDue: String?
        /// Whether a person entered or chose that amount, rather than it being a
        /// suggestion nobody checked. False means treat the figure as unverified.
        let amountVerified: Bool
        let currency: String?
        /// `card`, `cash` or `other`; absent for receipts captured before it was asked.
        let payment: String?
        /// Masked card digits exactly as printed. An Apple Pay token or a meal card rather
        /// than the account itself, so it needs mapping against the statements.
        let cardLast4: String?
        /// Which page of the exported PDF this receipt is on.
        let pageInReport: Int
        /// Which slot on that page, counting from the top.
        ///
        /// A page number alone does not identify a receipt: the two-up layout puts two on
        /// every page, so 78 pages can hold 156 receipts and "page 7" names a pair rather
        /// than one of them.
        let slotInPage: Int
        /// The file name this receipt arrived as, when it was something better than a
        /// photograph — a PDF, typically an emailed receipt.
        ///
        /// Present means the pages in the report are that document's own, so the text in
        /// them is real text rather than a picture of it.
        let originalFile: String?
        /// True when recognition produced nothing usable, so no figure here was derived
        /// from the page and the image itself has to be read.
        let unreadable: Bool
        /// Whatever was typed in the receipt's note field, when anything was.
        ///
        /// The escape hatch for what the record cannot express. A split payment is the
        /// case in hand: `payment` holds one value, so a receipt settled partly by meal
        /// card and partly in cash can only say so here until splits are modelled.
        let note: String?
        /// True when another exported receipt shares this date and amount. Flagged, never
        /// merged: two identical coffees on one day are two receipts, and so is the same
        /// invoice sent twice — telling them apart is not this app's job.
        let possibleDuplicate: Bool

        enum CodingKeys: String, CodingKey {
            case date
            case amountDue = "amount_due"
            case amountVerified = "amount_verified"
            case currency
            case payment
            case cardLast4 = "card_last4"
            case originalFile = "original_file"
            case pageInReport = "page_in_report"
            case slotInPage = "slot_in_page"
            case unreadable
            case note
            case possibleDuplicate = "possible_duplicate"
        }
    }

    let version: Int
    /// ISO 8601, so the reader needs no locale to interpret it.
    let generatedAt: String
    let receipts: [Entry]

    enum CodingKeys: String, CodingKey {
        case version
        case generatedAt = "generated_at"
        case receipts
    }
}

extension ReceiptSidecar {

    /// Builds the record for an export.
    ///
    /// - Parameters:
    ///   - receipts: in the order they appear in the PDF.
    ///   - slotsPerPage: how many share a page, which turns position into a page number.
    static func make(
        receipts: [ReceiptSnapshot],
        slotsPerPage: Int,
        generatedAt: Date = Date()
    ) -> ReceiptSidecar {
        let duplicates = duplicateKeys(in: receipts)

        let entries = receipts.enumerated().map { index, receipt in
            Entry(
                date: receipt.capturedAt.formatted(isoDay),
                amountDue: receipt.amount.map { "\($0)" },
                amountVerified: receipt.amountConfirmed,
                currency: receipt.currencyCode,
                payment: receipt.paymentMethod?.rawValue,
                cardLast4: ReceiptCardParser.cardEnding(in: receipt.ocrText),
                pageInReport: index / max(slotsPerPage, 1) + 1,
                slotInPage: index % max(slotsPerPage, 1) + 1,
                originalFile: receipt.originalRelativePath
                    .map { URL(fileURLWithPath: $0).lastPathComponent },
                unreadable: isUnreadable(receipt),
                note: receipt.note.flatMap { $0.isEmpty ? nil : $0 },
                possibleDuplicate: duplicateKey(for: receipt).map { duplicates.contains($0) } ?? false
            )
        }

        return ReceiptSidecar(
            version: currentVersion,
            generatedAt: generatedAt.formatted(isoTimestamp),
            receipts: entries
        )
    }

    /// Whether the page yielded nothing to work from.
    ///
    /// Not "has no amount" — a receipt can be read perfectly and simply not filled in yet.
    /// This means recognition came back with no usable figures at all, which is the case
    /// where every field here was typed by hand and the image is the only real record.
    private static func isUnreadable(_ receipt: ReceiptSnapshot) -> Bool {
        ReceiptAmountParser.candidates(in: receipt.ocrText).isEmpty
    }

    /// Same day, same amount, same currency. Nil for receipts with no amount, which
    /// cannot be duplicates of anything in a way worth reporting.
    private static func duplicateKey(for receipt: ReceiptSnapshot) -> String? {
        guard let amount = receipt.amount else { return nil }
        return "\(receipt.capturedAt.formatted(isoDay))|\(amount)|\(receipt.currencyCode ?? "")"
    }

    private static func duplicateKeys(in receipts: [ReceiptSnapshot]) -> Set<String> {
        var counts: [String: Int] = [:]
        for key in receipts.compactMap(duplicateKey) {
            counts[key, default: 0] += 1
        }
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    /// ISO 8601 format styles rather than `DateFormatter`: they are value types, so they
    /// are safe to hold as shared constants, and they are locale-independent by
    /// construction instead of needing a POSIX locale pinned to them.
    ///
    /// The day is rendered in the *local* zone. Which day a purchase happened is a local
    /// fact, and formatting in UTC would walk an evening receipt back to the day before.
    private static let isoDay = Date.ISO8601FormatStyle(timeZone: .current)
        .year().month().day()

    /// The generation stamp is a moment rather than a day, so it is UTC.
    private static let isoTimestamp = Date.ISO8601FormatStyle(timeZone: .gmt)

    /// The JSON written into the PDF, or `nil` if it could not be encoded.
    func encoded() -> String? {
        let encoder = JSONEncoder()
        // Compact and ordered: the output is read by machines, and a stable key order
        // makes two exports of the same selection diff cleanly.
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
