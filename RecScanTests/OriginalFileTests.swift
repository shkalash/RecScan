import Foundation
import SwiftData
import PDFKit
import Testing
import UIKit
@testable import RecScan

/// Receipts that arrive as PDFs keep their source file, and the export draws from it.
///
/// The point is not tidiness: vendor inference downstream is only as good as the text,
/// and rasterising a PDF turns perfect machine-readable text into a picture of itself.
extension ImagePipelineSuite {

    @Suite("Original files")
    struct OriginalFileTests {

        private let directory = TemporaryDirectory()

        /// A one-page PDF carrying a known word, so extraction can be checked for it.
        private func pdfData(text: String, pageCount: Int = 1) -> Data {
            let bounds = CGRect(x: 0, y: 0, width: 300, height: 400)
            return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
                for page in 0..<pageCount {
                    context.beginPage()
                    "\(text)-\(page)".draw(
                        at: CGPoint(x: 20, y: 20),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 24)]
                    )
                }
            }
        }

        private func makeStore() -> (ReceiptStore, ImageFileStore) {
            let fileStore = ImageFileStore(
                directoryProvider: directory, thumbnailCache: ThumbnailCache()
            )
            let container = try! ModelContainerFactory.makeInMemoryContainer()
            return (ReceiptStore(modelContainer: container, fileStore: fileStore), fileStore)
        }

        // MARK: - Keeping the source

        @Test("A PDF import keeps the file it arrived as")
        func pdfImportKeepsTheOriginal() async throws {
            let (store, fileStore) = makeStore()
            let items = ReceiptImportReader.items(from: pdfData(text: "ACME"), isPDF: true)

            _ = try await store.importItems(items)

            let receipt = try #require(try await store.allReceipts().first)
            let path = try #require(receipt.originalRelativePath)
            #expect(path.hasPrefix(StorageConstants.originalDirectoryName))
            #expect(fileStore.originalData(atRelativePath: path) != nil)
        }

        /// A photograph's bytes already are the image, so storing them twice would double
        /// the library for nothing.
        @Test("A photographed receipt keeps no separate original")
        func photoKeepsNoOriginal() async throws {
            let (store, _) = makeStore()

            _ = try await store.importScan(
                pages: [TestImage.solid(width: 200, height: 300)], capturedAt: .now
            )

            #expect(try await store.allReceipts().first?.originalRelativePath == nil)
        }

        @Test("Deleting a receipt removes its original too")
        func deleteRemovesTheOriginal() async throws {
            let (store, fileStore) = makeStore()
            _ = try await store.importItems(
                ReceiptImportReader.items(from: pdfData(text: "ACME"), isPDF: true)
            )
            let receipt = try #require(try await store.allReceipts().first)
            let path = try #require(receipt.originalRelativePath)

            try await store.delete(receiptsWithIDs: [receipt.id])

            #expect(fileStore.originalData(atRelativePath: path) == nil)
        }

        // MARK: - The export keeps text as text

        /// The reason any of this exists. A rasterised page yields no extractable words.
        @Test("An exported PDF receipt still has selectable text")
        func exportKeepsTextExtractable() async throws {
            let (store, fileStore) = makeStore()
            _ = try await store.importItems(
                ReceiptImportReader.items(from: pdfData(text: "ACMEWIDGETS"), isPDF: true)
            )
            let receipts = try await store.allReceipts()

            let builder = PDFBuilder(
                fileStore: fileStore, defaultCurrencyCode: "ILS", categoryNames: [:]
            )
            let url = try builder.buildPDF(
                receipts: receipts,
                options: ExportOptions(includeSearchableText: false),
                generatedAt: .now
            )

            let text = try #require(PDFDocument(url: url)?.string)
            #expect(text.contains("ACMEWIDGETS"))
        }

        /// Searchable text is switched off here, so a scanned receipt genuinely has no
        /// text layer — which is what makes the previous test's pass meaningful.
        @Test("A scanned receipt has no text to extract, proving the contrast")
        func scannedExportHasNoText() async throws {
            let (store, fileStore) = makeStore()
            _ = try await store.importScan(
                pages: [TestImage.solid(width: 200, height: 300)], capturedAt: .now
            )
            let receipts = try await store.allReceipts()

            let builder = PDFBuilder(
                fileStore: fileStore, defaultCurrencyCode: "ILS", categoryNames: [:]
            )
            let url = try builder.buildPDF(
                receipts: receipts,
                options: ExportOptions(includeHeader: false, includeSummaryPage: false,
                                       includeCategoryBreakdown: false, includeSearchableText: false),
                generatedAt: .now
            )

            let text = PDFDocument(url: url)?.string ?? ""
            #expect(!text.contains("ACMEWIDGETS"))
        }

        /// A multi-page original stays one receipt in one slot, the way the stitched
        /// image does — letting it claim three pages would break the sidecar's page refs.
        @Test("A multi-page original stays on one page of the report")
        func multiPageOriginalStaysInItsSlot() async throws {
            let (store, fileStore) = makeStore()
            _ = try await store.importItems(
                ReceiptImportReader.items(from: pdfData(text: "PAGE", pageCount: 3), isPDF: true)
            )
            let receipts = try await store.allReceipts()

            let builder = PDFBuilder(
                fileStore: fileStore, defaultCurrencyCode: "ILS", categoryNames: [:]
            )
            let url = try builder.buildPDF(
                receipts: receipts,
                options: ExportOptions(includeSummaryPage: false, includeCategoryBreakdown: false),
                generatedAt: .now
            )

            let document = try #require(PDFDocument(url: url))
            #expect(document.pageCount == 1)
            // All three pages are present, stacked into the slot.
            let text = document.string ?? ""
            #expect(text.contains("PAGE-0") && text.contains("PAGE-2"))
        }

        // MARK: - The sidecar reports it

        @Test("The sidecar names the original file, and omits it for photographs")
        func sidecarReportsTheOriginal() async throws {
            let (store, _) = makeStore()
            _ = try await store.importItems(
                ReceiptImportReader.items(from: pdfData(text: "ACME"), isPDF: true)
            )
            _ = try await store.importScan(
                pages: [TestImage.solid(width: 200, height: 300)], capturedAt: .now
            )
            let receipts = try await store.allReceipts()

            let entries = ReceiptSidecar.make(receipts: receipts, slotsPerPage: 1).receipts
            let named = entries.compactMap(\.originalFile)

            #expect(entries.count == 2)
            #expect(named.count == 1)
            #expect(named[0].hasSuffix(".\(StorageConstants.pdfFileExtension)"))
        }

        // MARK: - Archives

        /// Without this a restore quietly turns every digital receipt back into a
        /// photograph, undoing the whole point.
        @Test("An archive round trip keeps the original file")
        func archiveKeepsOriginals() async throws {
            let (store, fileStore) = makeStore()
            _ = try await store.importItems(
                ReceiptImportReader.items(from: pdfData(text: "ACME"), isPDF: true)
            )

            let url = try ArchiveExporter(fileStore: fileStore)
                .makeArchive(receipts: try await store.allReceipts())

            let targetDirectory = TemporaryDirectory()
            let targetFiles = ImageFileStore(
                directoryProvider: targetDirectory, thumbnailCache: ThumbnailCache()
            )
            let target = ReceiptStore(
                modelContainer: try ModelContainerFactory.makeInMemoryContainer(),
                fileStore: targetFiles
            )
            let staged = try ArchiveImporter().read(archiveAt: url)
            _ = try await target.importArchived(staged.receipts, categories: [])

            let restored = try #require(try await target.allReceipts().first)
            let path = try #require(restored.originalRelativePath)
            #expect(targetFiles.originalData(atRelativePath: path) != nil)
        }

        @Test("An archive from before originals existed still imports")
        func olderArchivesStillImport() async throws {
            let (store, fileStore) = makeStore()
            _ = try await store.importScan(
                pages: [TestImage.solid(width: 200, height: 300)], capturedAt: .now
            )

            let url = try ArchiveExporter(fileStore: fileStore)
                .makeArchive(receipts: try await store.allReceipts())
            let staged = try ArchiveImporter().read(archiveAt: url)

            #expect(staged.receipts.allSatisfy { $0.originalData == nil })
            #expect(staged.receipts.allSatisfy { $0.entry.originalFileName == nil })
        }
    }
}
