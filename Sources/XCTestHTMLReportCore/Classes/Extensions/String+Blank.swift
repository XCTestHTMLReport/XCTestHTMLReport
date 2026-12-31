//
//  String+Blank.swift
//  XCTestHTMLReportCore
//

import Foundation

extension String {
    /// Whether it has nothing but white space, or nothing at all.
    var isBlank: Bool {
        allSatisfy(\.isWhitespace)
    }
}
