import Foundation
import Testing
@testable import RecScan

/// A masked card number is asterisks and digits, so it survives recognition on a Hebrew
/// receipt whose words do not. These are the forms seen on the real receipts.
@Suite("Card digits")
struct ReceiptCardParserTests {

    @Test("Four asterisks and four digits")
    func applePayToken() {
        #expect(ReceiptCardParser.cardEnding(in: "n7H 790\n****4470\n32.90") == "4470")
    }

    @Test("A single asterisk and four digits")
    func cibusCard() {
        #expect(ReceiptCardParser.cardEnding(in: "naaa *5514 47.84") == "5514")
    }

    @Test("A fully masked number with separators")
    func groupedMask() {
        #expect(ReceiptCardParser.cardEnding(in: "XXXX-XXXX-XXXX-4470") == "4470")
    }

    @Test("Mask glyphs separated from the digits by a space")
    func spacedMask() {
        #expect(ReceiptCardParser.cardEnding(in: "**** **** **** 1234") == "1234")
    }

    /// A split payment prints one card per tender, and which matters is for whoever holds
    /// the statements to decide.
    @Test("Every card on the receipt is reported, in order")
    func splitPayment() {
        let text = "סיבוס *5514 47.84\n****4470 23.90"

        #expect(ReceiptCardParser.cardEndings(in: text) == ["5514", "4470"])
    }

    @Test("The same card printed twice is reported once")
    func repeatedCard() {
        #expect(ReceiptCardParser.cardEndings(in: "****4470\n****4470") == ["4470"])
    }

    // MARK: - Not a card

    /// Absence is the common case, not a failure: Apple and Wolt print "Apple Pay" or
    /// nothing, and a cash receipt has no card.
    @Test("A receipt with no card reports none")
    func noCard() {
        #expect(ReceiptCardParser.cardEnding(in: "Apple Pay\n32.90") == nil)
        #expect(ReceiptCardParser.cardEnding(in: "מזומן 52.90") == nil)
        #expect(ReceiptCardParser.cardEnding(in: nil) == nil)
    }

    /// The mask is what makes four digits a card, so a bare number is not one. A receipt
    /// is full of four-digit runs -- years, branch numbers, item codes.
    @Test("Unmasked digits are not treated as a card")
    func bareDigitsAreNotACard() {
        #expect(ReceiptCardParser.cardEnding(in: "4470") == nil)
        #expect(ReceiptCardParser.cardEnding(in: "Branch 1234 Till 7") == nil)
    }

    @Test("An amount is not mistaken for a card")
    func amountIsNotACard() {
        #expect(ReceiptCardParser.cardEnding(in: "*12.50") == nil)
        #expect(ReceiptCardParser.cardEnding(in: "****52.30") == nil)
    }

    @Test("A longer digit run is not truncated into a card")
    func longerRunIsNotACard() {
        #expect(ReceiptCardParser.cardEnding(in: "****123456") == nil)
    }
}
