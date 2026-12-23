//
//  Attachment+HEIC.swift
//  XCTestHTMLReportCore
//

import Foundation

extension Attachment {
    /// Converts an exported HEIC payload to JPEG, which every browser shows;
    /// most cannot show HEIC (#322). A scale factor (`-z`) also downsizes it.
    ///
    /// In linking mode the JPEG is written into the bundle beside the exported
    /// `.heic`. That one stays, because `report.json` names it, except under
    /// `-z`, which has always replaced the original.
    ///
    /// Attachments sharing a payload run this concurrently on the same files,
    /// so everything happens in memory and only the finished JPEG is written,
    /// atomically. The exported file can be missing or half-copied for a moment
    /// while another attachment replaces it, so a failure to convert it is
    /// retried on the provider's own bytes before it counts.
    static func convertingHEIC(
        _ content: RenderingContent,
        reference: String,
        file: PayloadProviding,
        downsizeScaleFactor: CGFloat?
    ) throws -> RenderingContent? {
        func jpeg(from heic: Data) throws -> Data {
            let converted = try jpegData(fromHEIC: heic)
            guard let downsizeScaleFactor else {
                return converted
            }
            do {
                return try RenderingContent.downsize(
                    converted, downsizeScaleFactor: downsizeScaleFactor
                )
            } catch {
                Logger.error("Image resize failed with error: \(error.localizedDescription)")
                return converted
            }
        }

        switch content {
        case .none:
            return nil
        case let .data(data):
            return try .data(jpeg(from: data))
        case let .url(link):
            let exported = file.url.appendingPathComponent(link.lastPathComponent)
            let destination = exported.deletingPathExtension().appendingPathExtension("jpeg")
            let converted: Data
            if let fromFile = try? jpeg(from: Data(contentsOf: exported)) {
                converted = fromFile
            } else if let payload = file.exportPayloadData(reference: reference) {
                converted = try jpeg(from: payload)
            } else {
                throw ImageConversionError.unreadableImage
            }
            try converted.write(to: destination, options: .atomic)
            if downsizeScaleFactor != nil {
                try? FileManager.default.removeItem(at: exported)
            }
            return .url(
                link.deletingLastPathComponent()
                    .appendingPathComponent(destination.lastPathComponent)
            )
        }
    }
}
