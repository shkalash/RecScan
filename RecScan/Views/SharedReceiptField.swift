import Foundation

/// A field the review sheet can stamp across a whole batch.
///
/// Responsibilities:
/// - Name the fields that can be applied to every receipt at once.
///
/// ## Why the set is explicit rather than "everything"
/// Applying in bulk is destructive — it overwrites whatever each receipt already holds —
/// so the sheet asks which fields take part instead of offering one button that silently
/// covers all four. Ticking is the act of consent; the apply button only carries it out.
enum SharedReceiptField: String, CaseIterable, Identifiable, Sendable {

    case date
    case currency
    case paymentMethod
    case category

    var id: Self { self }

    /// Reuses the field's own label, so the checkbox names the same thing the control does.
    var labelKey: String.LocalizationValue {
        switch self {
        case .date: "detail.field.date"
        case .currency: "detail.field.currency"
        case .paymentMethod: "payment.method.label"
        case .category: "detail.field.category"
        }
    }
}
