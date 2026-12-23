//
//  ImageHelpers.swift
//  XCTestHTMLReport
//

import Cocoa
import Foundation
import ImageIO

enum ResizeError: Error {
    case largerThanOriginal
    case contentNotImage
    case imageFileNotFound
    case imageEncodingFailed
}

enum ImageConversionError: Error {
    case unreadableImage
    case encodingFailed
}

/// Re-encodes a HEIC image as a JPEG at its full pixel size, keeping its
/// orientation and colour profile.
///
/// JPEG rather than PNG because a report can hold thousands of screenshots and
/// a PNG of one is several times larger. JPEG has no transparency, so a
/// transparent image is flattened onto white; ImageIO would make it black.
func jpegData(fromHEIC heic: Data) throws -> Data {
    guard let source = CGImageSourceCreateWithData(heic as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else {
        throw ImageConversionError.unreadableImage
    }

    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        output, "public.jpeg" as CFString, 1, nil
    ) else {
        throw ImageConversionError.encodingFailed
    }
    let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
    switch image.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast:
        CGImageDestinationAddImageFromSource(destination, source, 0, options as CFDictionary)
    default:
        // The source's properties carry its orientation.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
            as? [CFString: Any] ?? [:]
        try CGImageDestinationAddImage(
            destination,
            flattenedOntoWhite(image),
            properties.merging(options) { $1 } as CFDictionary
        )
    }

    // ImageIO decodes lazily and reports success for a truncated HEIC while
    // writing a JPEG that holds no image, so check that the result decodes.
    guard CGImageDestinationFinalize(destination),
          let written = CGImageSourceCreateWithData(output, nil),
          CGImageSourceCreateImageAtIndex(written, 0, nil) != nil
    else {
        throw ImageConversionError.encodingFailed
    }
    return output as Data
}

private func flattenedOntoWhite(_ image: CGImage) throws -> CGImage {
    let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        ?? CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else {
        throw ImageConversionError.encodingFailed
    }
    let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    context.setFillColor(CGColor.white)
    context.fill(bounds)
    context.draw(image, in: bounds)
    guard let flattened = context.makeImage() else {
        throw ImageConversionError.encodingFailed
    }
    return flattened
}

extension RenderingContent {
    static let imageCompression: Float = 0.8

    static func downsizeFrom(
        _ content: RenderingContent,
        downsizeScaleFactor: CGFloat
    ) throws -> RenderingContent {
        switch content {
        case let .data(data):
            return try .data(RenderingContent.resize(
                content: data,
                downsizeScaleFactor: downsizeScaleFactor
            ))
        case let .url(url):
            return try .url(RenderingContent.resize(
                content: url,
                downsizeScaleFactor: downsizeScaleFactor
            ))
        case .none:
            throw ResizeError.contentNotImage
        }
    }

    static func downsize(_ data: Data, downsizeScaleFactor: CGFloat) throws -> Data {
        try resize(content: data, downsizeScaleFactor: downsizeScaleFactor)
    }

    /// Performs an  resize for the image data, scaling to 0.25 of the size while maintaining aspect
    /// ratio
    /// - Parameter content: NSImageResizable-conforming object, typically Data
    /// - Returns: A representation of the resized image
    private static func resize<C: NSImageResizable>(
        content: C,
        downsizeScaleFactor: CGFloat
    ) throws -> C {
        let image = try content.asNSImage()
        let originalSize = image.size
        let newSize = CGSize(
            width: originalSize.width * downsizeScaleFactor,
            height: originalSize.height * downsizeScaleFactor
        )

        let newImage = NSImage(size: newSize, flipped: false) { rect in
            image.draw(
                in: rect,
                from: CGRect(origin: .zero, size: originalSize),
                operation: .copy,
                fraction: 1
            )
            return true
        }

        return try C.from(content: content, image: newImage)
    }
}

protocol NSImageResizable {
    associatedtype Format = Self

    func asNSImage() throws -> NSImage

    static func from(content: Self, image: NSImage) throws -> Self
}

extension Data: NSImageResizable {
    static func from(content _: Data, image: NSImage) throws -> Data {
        guard let data = image.jpegData(compression: RenderingContent.imageCompression) else {
            throw ResizeError.imageEncodingFailed
        }
        return data
    }

    func asNSImage() throws -> NSImage {
        guard let image = NSImage(data: self) else {
            throw ResizeError.contentNotImage
        }
        return image
    }
}

extension URL: NSImageResizable {
    static func from(content url: URL, image: NSImage) throws -> URL {
        try FileManager.default.removeItem(at: url)
        // The bytes written below are JPEG whatever the original was. HEIC does
        // not come through here: `Attachment.convertingHEIC` handles it.
        let jpegUrl = url.deletingPathExtension().appendingPathExtension("jpeg")
        try image.jpegData(compression: RenderingContent.imageCompression)?
            .write(to: jpegUrl, options: .atomic)
        // The file actually written. Turning it into the report's link is the
        // caller's job (`Attachment.init`): only it knows where the report is
        // written relative to the bundle (#538).
        return jpegUrl
    }

    func asNSImage() throws -> NSImage {
        guard let image = NSImage(contentsOf: self) else {
            throw ResizeError.imageFileNotFound
        }
        return image
    }
}

extension NSImage {
    static func from(image: NSImage, scaledTo newSize: CGSize) -> NSImage {
        let newImage = NSImage(size: newSize)
        newImage.lockFocus()
        image.draw(
            in: NSRect(origin: .zero, size: newSize),
            from: NSRect(origin: .zero, size: image.size),
            operation: .sourceOver,
            fraction: 1
        )
        newImage.unlockFocus()
        return newImage
    }

    func jpegData(compression: Float) -> Data? {
        guard let tiffRepresentation = tiffRepresentation,
              let bitmapImage = NSBitmapImageRep(data: tiffRepresentation)
        else {
            return nil
        }
        return bitmapImage.representation(
            using: .jpeg,
            properties: [NSBitmapImageRep.PropertyKey
                .compressionFactor: NSNumber(value: compression)]
        )
    }

    @discardableResult
    func jpegWrite(
        to url: URL,
        options: Data.WritingOptions = .atomic,
        compression: Float
    ) -> Bool {
        do {
            try jpegData(compression: compression)?.write(to: url, options: options)
            return true
        } catch {
            Logger.error("Image write error: " + error.localizedDescription)
            return false
        }
    }
}

extension CGSize: Comparable {
    public static func scaleFrom(_ size: CGSize, usingMaxWidth width: CGFloat) -> CGSize {
        let ratio = width / size.width
        return CGSize(width: size.width * ratio, height: size.height * ratio)
    }

    /// Compares by area
    public static func < (lhs: CGSize, rhs: CGSize) -> Bool {
        (lhs.width * lhs.height) < (rhs.width * rhs.height)
    }
}
