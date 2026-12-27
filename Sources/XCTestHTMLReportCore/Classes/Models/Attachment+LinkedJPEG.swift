//
//  Attachment+LinkedJPEG.swift
//  XCTestHTMLReportCore
//

import Foundation

extension Attachment {
    /// Writes a JPEG made from an exported image beside it in the bundle, and
    /// returns the report's link to it. `link` is the link to the original.
    ///
    /// The bundle may be shared: attachments with one payload are built
    /// concurrently, and another `-z` run over the bundle deletes the originals
    /// this one has just exported (#570). So the original is read once, a
    /// missing or unreadable one is made up for with the provider's own bytes,
    /// the JPEG is written in one step, and only then is the original deleted.
    /// Finding it already gone is no failure.
    ///
    /// An original that was in the bundle before this run exported it stays:
    /// an earlier report may link it (#628). One already named `.jpeg` cannot
    /// stay, since the result has its name; that report then shows the result.
    static func linkingJPEG(
        replacing link: URL,
        reference: String,
        file: PayloadProviding,
        keepsOriginal: Bool,
        jpeg: (Data) throws -> Data
    ) throws -> URL {
        // `link` is the report's relative link (see `ReportLinks`), not a path
        // the process can open. The exported file is in the bundle under the
        // same name.
        let exported = file.url.appendingPathComponent(link.lastPathComponent)
        let destination = exported.deletingPathExtension().appendingPathExtension("jpeg")
        // What is at `exported` may then be the result of an earlier or
        // concurrent run, and converting that again would shrink it twice.
        let sharesName = exported == destination

        let converted: Data
        if !sharesName, let fromFile = try? jpeg(Data(contentsOf: exported)) {
            converted = fromFile
        } else if let payload = file.exportPayloadData(reference: reference) {
            converted = try jpeg(payload)
        } else {
            throw ImageConversionError.unreadableImage
        }
        try converted.write(to: destination, options: .atomic)
        if !keepsOriginal, !sharesName, file.createdExport(named: exported.lastPathComponent) {
            try? FileManager.default.removeItem(at: exported)
        }
        return link.deletingLastPathComponent()
            .appendingPathComponent(destination.lastPathComponent)
    }

    /// Downsizes an exported PNG or JPEG for `-z`, which replaces an original
    /// it exported itself.
    /// HEIC goes through `convertingHEIC`.
    ///
    /// An image that cannot be downsized is linked as it is. If it is not there
    /// either, the content is `.none`, which `Summary.validate()` reports.
    static func downsizing(
        _ content: RenderingContent,
        reference: String,
        file: PayloadProviding,
        scaleFactor: CGFloat
    ) -> RenderingContent {
        do {
            switch content {
            case .none:
                throw ResizeError.contentNotImage
            case let .data(data):
                return try .data(
                    RenderingContent.downsize(data, downsizeScaleFactor: scaleFactor)
                )
            case let .url(link):
                return try .url(linkingJPEG(
                    replacing: link, reference: reference, file: file, keepsOriginal: false
                ) {
                    try RenderingContent.downsize($0, downsizeScaleFactor: scaleFactor)
                })
            }
        } catch {
            Logger.error("Image resize failed with error: \(error.localizedDescription)")
            if case let .url(link) = content,
               !FileManager.default.fileExists(
                   atPath: file.url.appendingPathComponent(link.lastPathComponent).path
               )
            {
                return .none
            }
            return content
        }
    }
}
