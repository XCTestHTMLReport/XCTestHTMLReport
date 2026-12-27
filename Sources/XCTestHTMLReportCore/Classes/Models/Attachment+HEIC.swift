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
    /// `-z`, which deletes an original it exported itself.
    ///
    /// `linkingJPEG` covers other attachments and runs using the same files.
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
            return try .url(linkingJPEG(
                replacing: link,
                reference: reference,
                file: file,
                keepsOriginal: downsizeScaleFactor == nil,
                jpeg: jpeg(from:)
            ))
        }
    }
}
