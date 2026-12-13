import Foundation
import Testing
@testable import RecScan

/// Cash receipts print payable, tendered and change, and "largest wins" picks the wrong
/// one. These figures are from real receipts, supplied by the person reconciling them.
///
/// A till prints the amount payable twice — as the total and again as the amount paid — so
/// the fixtures repeat it. That repetition is the only thing distinguishing the payable
/// from a banknote handed over, since the labels are Hebrew and unreadable to Vision.
@Suite("Amount payable")
struct ReceiptAmountPayableTests {

    private func amount(_ text: String) -> Decimal? {
        ReceiptAmountParser.bestGuess(in: text)?.value
    }

    private func decimal(_ string: String) -> Decimal { Decimal(string: string)! }

    // MARK: - Real change triples

    @Test("Alma 27/11: 32.90 payable from 52.90 tendered")
    func alma27() {
        let text = "n7H 790\n32.90\nnaaa 52.90\na70 20.00\n32.90"

        #expect(amount(text) == decimal("32.90"))
    }

    /// The case that made this worth fixing: largest gave 100.00 for a 13.20 shop.
    @Test("Carrefour 30/11: 13.20 payable from a 100.00 note")
    func carrefour30() {
        let text = "13.20\nnaaa 100.00\na70 86.80\n13.20"

        #expect(amount(text) == decimal("13.20"))
    }

    @Test("Alma 25/11: 49.30 payable from 50.00 tendered")
    func alma25() {
        let text = "49.30\nnaaa 50.00\na70 0.70\n49.30"

        #expect(amount(text) == decimal("49.30"))
    }

    @Test("Alma 28/11: 112.60 payable from 115.00 tendered")
    func alma28() {
        let text = "112.60\nnaaa 115.00\na70 2.40\n112.60"

        #expect(amount(text) == decimal("112.60"))
    }

    /// Exact money, so the change is 0.00 and there is no triple to find. Largest is
    /// already right, which is what the fallback is for.
    @Test("Alma 25/11: exact money needs no triple")
    func almaExactMoney() {
        let text = "20.00\nnaaa 20.00\na70 0.00\n20.00"

        #expect(amount(text) == decimal("20.00"))
    }

    // MARK: - The VAT trap

    /// `net + VAT = total` satisfies the same equation as a change triple. At 18% the VAT
    /// is 18/118 of the total, so this would otherwise pre-fill 19.32 or 3.48 on a card
    /// receipt whose real total is 22.80.
    @Test("Alma 24/11: a VAT block is not mistaken for change")
    func vatBlockIsRejected() {
        let text = "22.80\n19.32\n3.48\n22.80"

        #expect(amount(text) == decimal("22.80"))
    }

    @Test("Alma 11/11: the other VAT block is also rejected")
    func secondVatBlockIsRejected() {
        let text = "27.80\n23.56\n4.24\n27.80"

        #expect(amount(text) == decimal("27.80"))
    }

    /// 17% was Israel's rate until January 2025, so older receipts carry that block.
    @Test("A 17% VAT block is rejected too")
    func oldRateVatBlockIsRejected() {
        // 100.00 total, net 85.47, VAT 14.53.
        let text = "100.00\n85.47\n14.53\n100.00"

        #expect(amount(text) == decimal("100.00"))
    }

    /// The guard has to be narrow: a real change triple has been seen at 13.2%, and a 15%
    /// VAT rate would sit at 13.04%. A wide band would reject the Carrefour receipt.
    @Test("The VAT guard is narrow enough to leave a 13.2% change triple alone")
    func narrowGuardKeepsRealTriples() {
        #expect(amount("13.20\nnaaa 100.00\na70 86.80\n13.20") == decimal("13.20"))
    }

    // MARK: - Falling back

    @Test("A card receipt with no triple keeps the largest amount")
    func cardReceiptKeepsLargest() {
        let text = "n7H 790 | 12.90 | 7.50 | 24.30 | a70 | naaa | 7.60 | N52.30 | 17%nAN"

        #expect(amount(text) == decimal("52.30"))
    }

    /// Without the repeat there is no way to tell the payable from the banknote, so the
    /// parser declines rather than guessing and the largest-wins default stands.
    @Test("An ambiguous triple is declined rather than guessed")
    func ambiguousTripleIsDeclined() {
        // Every value printed once: 32.90 + 20.00 = 52.90 but nothing says which is which.
        let text = "32.90\n52.90\n20.00"

        #expect(amount(text) == decimal("52.90"))
    }

    @Test("Text with no amounts still yields nothing")
    func noAmounts() {
        #expect(ReceiptAmountParser.bestGuess(in: "TOTAL THANK YOU") == nil)
    }

    // MARK: - Occurrences

    @Test("A repeated amount is counted, not duplicated")
    func repeatsAreCounted() throws {
        let found = ReceiptAmountParser.candidates(in: "32.90\n52.90\n20.00\n32.90")
        let payable = try #require(found.first { $0.value == decimal("32.90") })

        #expect(found.count == 3)
        #expect(payable.occurrences == 2)
        #expect(found.first { $0.value == decimal("52.90") }?.occurrences == 1)
    }

    @Test("Every amount is still offered as a chip, triple or not")
    func allCandidatesSurvive() {
        let found = ReceiptAmountParser.candidates(in: "13.20\nnaaa 100.00\na70 86.80\n13.20")

        #expect(found.map(\.value) == [decimal("100.00"), decimal("86.80"), decimal("13.20")])
    }
}
