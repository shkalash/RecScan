import Foundation

/// How a receipt was paid for.
///
/// Responsibilities:
/// - Name the payment routes that matter when reconciling receipts against statements.
///
/// ## Why only three
/// The question this answers is "will this appear on a card statement?", so the useful
/// split is card, cash, and everything else. Finer detail is already on the page: a meal
/// card prints its own masked digits, which `ReceiptCardParser` reads, so `other` plus
/// those digits identifies the specific scheme without a case per vendor.
///
/// ## Why it is typed in rather than read off the receipt
/// The receipt prints it — `מזומן` for cash, `סיבוס` for a meal card — but Vision cannot
/// recognise Hebrew, so those words are unavailable however good the scan is. A card's
/// masked digits survive because they are not words; the payment *route* does not. One tap
/// is therefore the only way to capture it, and it replaces reading the receipts by eye
/// later, which is what reconciling them used to mean.
enum PaymentMethod: String, Codable, CaseIterable, Sendable, Identifiable {

    /// A bank or credit card, which will appear on a statement.
    case card
    /// Cash, which will not appear anywhere but the receipt. The reason this field exists.
    case cash
    /// Anything else — a meal card, a voucher, a transfer. Narrowed down by the masked
    /// digits on the page rather than by adding cases here.
    case other

    var id: Self { self }

    /// Key for the picker label. Dot-namespaced rather than the English word, so the
    /// stored raw value and the displayed text can never drift into each other.
    var labelKey: String.LocalizationValue {
        switch self {
        case .card: "payment.method.card"
        case .cash: "payment.method.cash"
        case .other: "payment.method.other"
        }
    }
}
