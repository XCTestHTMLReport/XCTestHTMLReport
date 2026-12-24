//
//  String+Xml.swift
//  XCTestHTMLReport
//
//  Created by Taisuke HORI on 2018/10/16.
//  Copyright © 2018 Tito. All rights reserved.
//

extension String {
    var stringByEscapingXMLChars: String {
        replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    /// For an attribute of an XML document. A parser turns a raw line break or
    /// tab there into a space, but keeps a character reference (#155).
    var stringByEscapingXMLAttribute: String {
        escapedForXML(referencing: ["\n", "\r", "\t"])
    }

    /// For the text of an element in an XML document. A parser keeps line feeds
    /// and tabs there, but turns a raw carriage return into a line feed.
    var stringByEscapingXMLText: String {
        escapedForXML(referencing: ["\r"])
    }

    /// Works by scalar, because `\r\n` is a single `Character`, and so is `<`
    /// with a combining mark after it, which a search for `<` does not find.
    ///
    /// The result is a `String` for speed: `append(contentsOf:)` on a
    /// `UnicodeScalarView` copies all of it for every escaped character.
    private func escapedForXML(referencing referenced: Set<Unicode.Scalar>) -> String {
        var result = ""
        for scalar in unicodeScalars {
            switch scalar {
            case "&":
                result += "&amp;"
            case "<":
                result += "&lt;"
            case ">":
                result += "&gt;"
            case "\"":
                result += "&quot;"
            case "'":
                result += "&apos;"
            case _ where referenced.contains(scalar):
                result += "&#\(scalar.value);"
            default:
                result.unicodeScalars.append(scalar.isAllowedInXML ? scalar : "\u{FFFD}")
            }
        }
        return result
    }
}

private extension Unicode.Scalar {
    /// The `Char` production of XML 1.0. The rest may not appear in a document
    /// at all, not even as a character reference (#584). Surrogates are left
    /// out of it too, but no `Unicode.Scalar` is one.
    var isAllowedInXML: Bool {
        switch value {
        case 0x9, 0xA, 0xD, 0x20 ... 0xFFFD, 0x10000 ... 0x10FFFF:
            true
        default:
            false
        }
    }
}
