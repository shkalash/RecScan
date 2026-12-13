import Foundation
import ZIPFoundation

/// Writes a portable archive of receipts: the original images plus a JSON manifest.
///
/// Responsibilities:
/// - Copy each receipt's image into the archive under a predictable path.
/// - Write `manifest.json` describing every entry.
///
/// ## Why a zip of files rather than a copy of the database
/// A `default.store` copy only restores into this app at this schema version, and is
/// unreadable by anything else. It is also a trap: SwiftData runs SQLite in WAL mode, so
/// the `-wal` sidecar routinely holds more recent data than the `.store` itself and a
/// partial copy silently restores stale rows. An archive of image files and plain JSON
/// has neither problem and is still worth something when the app is gone.
struct ArchiveExporter: Sendable {

    private let fileStore: any ImageFileStoring
    private let logger = LogCategory.export.logger

    init(fileStore: any ImageFileStoring = ImageFileStore()) {
        self.fileStore = fileStore
    }

    /// Builds the archive and returns its location in the temporary directory.
    ///
    /// As with the PDF, the file must stay alive until the share sheet is done with it —
    /// hand over the URL, never in-memory `Data`.
    ///
    /// - Parameter categories: every category in the library. Only those actually used by
    ///   the exported receipts are written, so an archive of one month does not carry a
    ///   vocabulary it never refers to.
    func makeArchive(
        receipts: [ReceiptSnapshot],
        categories: [ArchiveManifest.Category] = [],
        exportedAt: Date = Date()
    ) throws -> URL {
        guard !receipts.isEmpty else { throw ArchiveError.nothingToExport }

        let destination = FileManager.default.temporaryDirectory.appending(
            path: "\(ArchiveManifest.Layout.fileNamePrefix)"
                + "\(ReceiptFormatting.exportTimestamp(for: exportedAt))"
                + ".\(ArchiveManifest.Layout.archiveFileExtension)"
        )
        try? FileManager.default.removeItem(at: destination)

        let archive = try Archive(url: destination, accessMode: .create)
        var entries: [ArchiveManifest.Entry] = []
        entries.reserveCapacity(receipts.count)

        for receipt in receipts {
            let source = fileStore.absoluteURL(forRelativePath: receipt.relativePath)
            let imageName = URL(fileURLWithPath: receipt.relativePath).lastPathComponent
            let path = "\(ArchiveManifest.Layout.imagesDirectoryName)/\(imageName)"

            do {
                // Streamed from disk by ZIPFoundation, so a large library never has more
                // than one image resident at a time.
                try archive.addEntry(with: path, fileURL: source)
            } catch {
                // A receipt whose image has gone missing still has metadata worth keeping.
                // It stays out of the manifest rather than pointing at an absent file,
                // which would make every future import report it as damaged.
                logger.error("Archive: skipping \(receipt.id, privacy: .public), image unreadable")
                continue
            }

            // Best effort: a receipt whose original has gone missing is still worth
            // archiving as its image, so a failure here costs the original, not the row.
            var originalPath: String?
            if let stored = receipt.originalRelativePath {
                let originalName = URL(fileURLWithPath: stored).lastPathComponent
                let candidate = "\(ArchiveManifest.Layout.originalsDirectoryName)/\(originalName)"
                do {
                    try archive.addEntry(
                        with: candidate,
                        fileURL: fileStore.absoluteURL(forRelativePath: stored)
                    )
                    originalPath = candidate
                } catch {
                    logger.error("Archive: original unreadable for \(receipt.id, privacy: .public)")
                }
            }

            entries.append(
                ArchiveManifest.Entry(receipt, fileName: path, originalFileName: originalPath)
            )
        }

        let used = Set(entries.compactMap(\.categoryID))
        let manifest = ArchiveManifest(
            exportedAt: exportedAt,
            entries: entries,
            categories: categories.filter { used.contains($0.id) }
        )
        let manifestData = try ArchiveManifest.makeEncoder().encode(manifest)
        try archive.addEntry(
            with: ArchiveManifest.Layout.manifestFileName,
            type: .file,
            uncompressedSize: Int64(manifestData.count),
            provider: { position, size in
                let start = manifestData.startIndex + Int(position)
                return manifestData.subdata(in: start..<(start + size))
            }
        )

        logger.info("Archived \(entries.count, privacy: .public) receipt(s).")
        return destination
    }
}
