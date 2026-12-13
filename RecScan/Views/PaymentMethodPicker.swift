import SwiftUI

/// Chooses how a receipt was paid for.
///
/// Responsibilities:
/// - Show the current payment route and let it be changed in one tap.
///
/// ## Why a segmented control
/// There are three options and the answer is known at a glance, so the fastest input is one
/// that shows all of them at once. A menu would hide two of the three behind a tap, and the
/// whole point of this field is that it has to be quicker than reading the receipt later.
///
/// `nil` is a real state, not a placeholder: receipts captured before this field existed
/// have no answer, and showing one would assert something nobody checked. The control
/// renders empty in that case and takes a value as soon as it is tapped.
struct PaymentMethodPicker: View {

    @Binding var selection: PaymentMethod?

    var body: some View {
        Picker("payment.method.label", selection: $selection) {
            ForEach(PaymentMethod.allCases) { method in
                Text(String(localized: method.labelKey)).tag(PaymentMethod?.some(method))
            }
        }
        .pickerStyle(.segmented)
    }
}

#if DEBUG
#Preview("Payment — card") {
    @Previewable @State var method: PaymentMethod? = .card
    return Form {
        PaymentMethodPicker(selection: $method)
    }
}

#Preview("Payment — cash") {
    @Previewable @State var method: PaymentMethod? = .cash
    return Form {
        PaymentMethodPicker(selection: $method)
    }
}

/// The backlog's state: captured before the field existed, so nothing is claimed.
#Preview("Payment — not answered") {
    @Previewable @State var method: PaymentMethod?
    return Form {
        PaymentMethodPicker(selection: $method)
    }
}
#endif
