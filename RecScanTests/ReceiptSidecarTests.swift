import Foundation
import PDFKit
import Testing
@testable import RecScan

/// The export's machine-readable half. These check the data, and — crucially — that it
/// survives a real `PDFBuilder` render, which is the link a probe outside the app cannot
/// prove.
extension ImagePipelineSuite {

    @Suite("Export sidecar")
    struct ReceiptSidecarTests {

        private let directory = TemporaryDirectory()
        private let generatedAt = TestCalendar.date(year: 2026, month: 12, day: 1)

        private func snapshot(
            day: Int = 4,
            amount: Decimal? = Decimal(string: "32.90"),
            amountConfirmed: Bool = true,
            currency: String? = "ILS",
            payment: PaymentMethod? = .card,
            note: String? = nil,
            ocrText: String? = "32.90"
        ) -> ReceiptSnapshot {
            let id = UUID()
            let date = TestCalendar.date(year: 2026, month: 11, day: day, hour: 12)
            return ReceiptSnapshot(
                id: id, capturedAt: date, createdAt: date, modifiedAt: date,
                relativePath: "Receipts/\(id.uuidString).heic",
                merchant: nil, amount: amount, currencyCode: currency,
                note: note, ocrText: ocrText, categoryID: nil,
                paymentMethod: payment, amountConfirmed: amountConfirmed, originalRelativePath: nil, needsReview: false
            )
        }

        private func sidecar(_ receipts: [ReceiptSnapshot], slotsPerPage: Int = 1) -> ReceiptSidecar {
            ReceiptSidecar.make(
                receipts: receipts, slotsPerPage: slotsPerPage, generatedAt: generatedAt
            )
        }

        // MARK: - Shape

        @Test("Each receipt becomes one record carrying what reconciliation needs")
        func recordShape() throws {
            let entry = try #require(sidecar([snapshot(day: 27)]).receipts.first)

            #expect(entry.date == "2026-11-27")
            #expect(entry.amountDue == "32.9")
            #expect(entry.currency == "ILS")
            #expect(entry.payment == "card")
            #expect(entry.pageInReport == 1)
        }

        /// Money as a string, because Decimal through JSONEncoder goes via Double and
        /// 12.50 comes back as 12.499999999999998.
        @Test("Money keeps its exact value through JSON")
        func moneySurvivesEncoding() throws {
            let text = try #require(sidecar([snapshot(amount: Decimal(string: "12.50"))]).encoded())

            #expect(text.contains("\"amount_due\":\"12.5\""))
            #expect(!text.contains("12.4999"))
        }

        @Test("A receipt with no amount says so rather than reporting zero")
        func missingAmountIsNull() throws {
            let entry = try #require(sidecar([snapshot(amount: nil)]).receipts.first)

            #expect(entry.amountDue == nil)
        }

        // MARK: - Verification

        /// The distinction the reader cannot make for itself: a suggestion nobody checked
        /// looks exactly like a figure that was.
        @Test("An unverified amount is marked as such")
        func unverifiedAmountIsFlagged() throws {
            let entry = try #require(sidecar([snapshot(amountConfirmed: false)]).receipts.first)

            #expect(entry.amountDue == "32.9")
            #expect(!entry.amountVerified)
        }

        @Test("A verified amount is marked verified")
        func verifiedAmountIsFlagged() throws {
            let entry = try #require(sidecar([snapshot()]).receipts.first)

            #expect(entry.amountVerified)
        }

        // MARK: - Page references

        /// The page number is what makes "this one matches no statement line" actionable.
        @Test("Page numbers follow the layout's slots per page")
        func pageNumbersFollowLayout() {
            let receipts = (0..<5).map { snapshot(day: $0 + 1) }

            let pages = sidecar(receipts, slotsPerPage: 2).receipts.map(\.pageInReport)

            #expect(pages == [1, 1, 2, 2, 3])
        }

        /// A page number alone does not identify a receipt in a two-up export: 78 pages
        /// held 156 receipts, and "page 7" named a pair rather than one of them.
        @Test("The slot says which receipt on the page is meant")
        func slotIdentifiesTheReceiptOnThePage() {
            let receipts = (0..<5).map { snapshot(day: $0 + 1) }

            let entries = sidecar(receipts, slotsPerPage: 2).receipts

            #expect(entries.map(\.slotInPage) == [1, 2, 1, 2, 1])
            // Page and slot together are unique, which is the property that matters.
            let references = entries.map { "\($0.pageInReport)-\($0.slotInPage)" }
            #expect(Set(references).count == entries.count)
        }

        @Test("One per page puts every receipt in slot one")
        func onePerPageIsAlwaysSlotOne() {
            let receipts = (0..<3).map { snapshot(day: $0 + 1) }

            #expect(sidecar(receipts).receipts.allSatisfy { $0.slotInPage == 1 })
        }

        @Test("Four per page numbers the slots one to four")
        func fourPerPage() {
            let receipts = (0..<6).map { snapshot(day: $0 + 1) }

            let entries = sidecar(receipts, slotsPerPage: 4).receipts

            #expect(entries.map(\.pageInReport) == [1, 1, 1, 1, 2, 2])
            #expect(entries.map(\.slotInPage) == [1, 2, 3, 4, 1, 2])
        }

        // MARK: - The note

        /// The escape hatch for what the record cannot express. A split payment is the
        /// case in hand: `payment` holds one value, so "Cibus 47.84 + cash 23.90" can
        /// only travel here until splits are modelled.
        @Test("A typed note is carried through")
        func noteIsCarried() throws {
            let entry = try #require(
                sidecar([snapshot(note: "Cibus 47.84 + cash 23.90")]).receipts.first
            )

            #expect(entry.note == "Cibus 47.84 + cash 23.90")
        }

        @Test("No note reports nothing rather than an empty string")
        func absentNoteIsNull() throws {
            let blank = try #require(sidecar([snapshot(note: "")]).receipts.first)
            let missing = try #require(sidecar([snapshot(note: nil)]).receipts.first)

            #expect(blank.note == nil)
            #expect(missing.note == nil)
        }

        @Test("One per page numbers them in order")
        func onePerPage() {
            let receipts = (0..<3).map { snapshot(day: $0 + 1) }

            #expect(sidecar(receipts).receipts.map(\.pageInReport) == [1, 2, 3])
        }

        // MARK: - Card digits and payment

        @Test("Masked card digits are carried through from the page")
        func cardDigitsAreCarried() throws {
            let entry = try #require(
                sidecar([snapshot(ocrText: "****4470\n32.90")]).receipts.first
            )

            #expect(entry.cardLast4 == "4470")
        }

        @Test("A receipt predating the payment question reports none")
        func paymentCanBeAbsent() throws {
            let entry = try #require(sidecar([snapshot(payment: nil)]).receipts.first)

            #expect(entry.payment == nil)
        }

        // MARK: - Unreadable and duplicates

        /// Not "has no amount" — a legible receipt can simply be unfilled. This means
        /// recognition found nothing, so the image is the only real record.
        @Test("A receipt whose page yielded no figures is flagged unreadable")
        func unreadableIsFlagged() throws {
            let blank = try #require(sidecar([snapshot(ocrText: nil)]).receipts.first)
            let legible = try #require(sidecar([snapshot(ocrText: "32.90")]).receipts.first)

            #expect(blank.unreadable)
            #expect(!legible.unreadable)
        }

        /// The same invoice sent twice, or two identical coffees. Flagged, never merged.
        @Test("Same date and amount are flagged as possible duplicates")
        func duplicatesAreFlagged() {
            let entries = sidecar([snapshot(day: 27), snapshot(day: 27)]).receipts

            #expect(entries.allSatisfy { $0.possibleDuplicate })
        }

        @Test("Same amount on different days is not a duplicate")
        func differentDaysAreNotDuplicates() {
            let entries = sidecar([snapshot(day: 27), snapshot(day: 28)]).receipts

            #expect(entries.allSatisfy { !$0.possibleDuplicate })
        }

        @Test("Receipts with no amount are not duplicates of each other")
        func missingAmountsAreNotDuplicates() {
            let entries = sidecar([snapshot(amount: nil), snapshot(amount: nil)]).receipts

            #expect(entries.allSatisfy { !$0.possibleDuplicate })
        }

        // MARK: - Survives the real PDF

        /// The link a probe outside the app cannot prove: that `UIGraphicsPDFRenderer`
        /// carries the payload into the file and it comes back out intact.
        @Test("The sidecar round-trips through a real exported PDF")
        func roundTripsThroughPDFBuilder() throws {
            let library = try ImageLibrary(directory: directory)
            let receipts = try (0..<3).map { try library.makeReceipt(day: $0 + 1) }

            let url = try library.builder.buildPDF(
                receipts: receipts, options: ExportOptions(), generatedAt: generatedAt
            )

            let document = try #require(PDFDocument(url: url))
            let payload = try #require(
                document.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String
            )
            let decoded = try JSONDecoder().decode(ReceiptSidecar.self, from: Data(payload.utf8))

            #expect(decoded.version == ReceiptSidecar.currentVersion)
            #expect(decoded.receipts.count == 3)
            #expect(decoded.receipts.map(\.pageInReport) == [1, 2, 3])
        }

        /// A realistic volume, since the payload grows with the selection.
        @Test("A large export still carries every record")
        func largeExportCarriesEverything() throws {
            let library = try ImageLibrary(directory: directory)
            let receipts = try (0..<60).map { try library.makeReceipt(day: $0 % 28 + 1) }

            let url = try library.builder.buildPDF(
                receipts: receipts, options: ExportOptions(), generatedAt: generatedAt
            )

            let document = try #require(PDFDocument(url: url))
            let payload = try #require(
                document.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String
            )
            let decoded = try JSONDecoder().decode(ReceiptSidecar.self, from: Data(payload.utf8))

            #expect(decoded.receipts.count == 60)
        }
    }
}

/// Writes real images so `PDFBuilder` has something to draw.
private struct ImageLibrary {
    let fileStore: ImageFileStore
    let builder: PDFBuilder

    init(directory: TemporaryDirectory) throws {
        fileStore = ImageFileStore(directoryProvider: directory, thumbnailCache: ThumbnailCache())
        builder = PDFBuilder(fileStore: fileStore, defaultCurrencyCode: "ILS", categoryNames: [:])
    }

    func makeReceipt(day: Int) throws -> ReceiptSnapshot {
        let id = UUID()
        let path = try fileStore.write(TestImage.solid(width: 200, height: 300), for: id)
        let date = TestCalendar.date(year: 2026, month: 11, day: day, hour: 12)
        return ReceiptSnapshot(
            id: id, capturedAt: date, createdAt: date, modifiedAt: date,
            relativePath: path,
            merchant: nil, amount: Decimal(string: "32.90"), currencyCode: "ILS",
            note: nil, ocrText: "32.90", categoryID: nil,
            paymentMethod: .card, amountConfirmed: true, originalRelativePath: nil, needsReview: false
        )
    }
}
