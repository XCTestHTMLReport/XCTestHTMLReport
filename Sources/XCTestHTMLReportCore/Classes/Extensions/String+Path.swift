//
//  String+Path.swift
//  XCTestHTMLReport
//
//  Created by Titouan Van Belle on 26.11.17.
//  Copyright © 2017 Tito. All rights reserved.
//

import Foundation

public extension String {
    /// Empty for an empty path, which `URL(fileURLWithPath:)` would resolve to
    /// the current directory (#607).
    func lastPathComponent() -> String {
        isEmpty ? "" : URL(fileURLWithPath: self).lastPathComponent
    }

    func dropLastPathComponent() -> String {
        URL(fileURLWithPath: self).deletingLastPathComponent().path
    }

    func addPathComponent(_ component: String) -> String {
        URL(fileURLWithPath: self).appendingPathComponent(component).path
    }
}
