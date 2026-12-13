import Foundation
import UIKit

/// One image on its way into the library.
///
/// Responsibilities:
/// - Carry an image with whatever the source could tell us about it.
///
/// Produced by every import route — Photos, Files, a shared document — so the store has a
/// single shape to accept regardless of where a receipt came from.
///
/// One item is one receipt. A multi-page PDF is stitched into a single image before it
/// gets here (see `ImageStitcher`); a multi-page camera scan arrives as one item per page.
/// Either way nothing downstream has to know about pages.
struct ReceiptImportItem: Sendable {

    let image: UIImage
    let capturedAt: Date
    /// Text already present in the source, for PDFs. Real text beats OCR.
    let ocrText: String?
    /// The source file's own bytes, kept when it was something better than a picture.
    ///
    /// Only PDFs supply this. A photograph's bytes are already what the image is, so
    /// storing them twice would double the library for nothing.
    let originalData: Data?
    /// The source's file extension, so the stored copy stays openable.
    let originalFileExtension: String?

    init(
        image: UIImage,
        capturedAt: Date,
        ocrText: String? = nil,
        originalData: Data? = nil,
        originalFileExtension: String? = nil
    ) {
        self.image = image
        self.capturedAt = capturedAt
        self.ocrText = ocrText
        self.originalData = originalData
        self.originalFileExtension = originalFileExtension
    }
}
