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

    /// For text in an attribute whose line breaks and tabs must survive: a
    /// parser turns a raw one into a space, but keeps a character reference
    /// (#155). By scalar, because `\r\n` is a single `Character`.
    var stringByEscapingXMLAttribute: String {
        stringByEscapingXMLChars.unicodeScalars.reduce(into: "") { result, scalar in
            switch scalar {
            case "\n", "\r", "\t":
                result += "&#\(scalar.value);"
            default:
                result.unicodeScalars.append(scalar)
            }
        }
    }
}
