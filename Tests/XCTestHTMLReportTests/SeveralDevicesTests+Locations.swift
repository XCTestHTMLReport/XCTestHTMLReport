//
//  SeveralDevicesTests+Locations.swift
//
//  Two devices with the same ID, and a failure whose location does not look like
//  `File.swift:12: ` (#699).
//

import XCTest
@testable import XCTestHTMLReportCore

extension SeveralDevicesTests {
    private var mac: [String] {
        ["M/arm64", "M/x86_64"]
    }

    /// The row of a failure has no location, whatever the message opens with.
    /// Xcode 26 writes it into the message, and Xcode 27 beside it.
    func testAFailureWithoutASourceFileTellsDevicesApart() throws {
        var beside = message("boom")
        beside["sourceLocation"] = ["filePath": "/tmp/<compiler-generated>", "lineNumber": 0]
        var noExtension = message("boom")
        noExtension["sourceLocation"] = ["filePath": "/src/Makefile", "lineNumber": 3]
        for (message, text) in [
            (message("<compiler-generated>:0: boom"), "<compiler-generated>:0: boom"),
            (beside, "<compiler-generated>:0: boom"),
            (noExtension, "Makefile:3: boom"),
        ] {
            let nodes = [
                device("M", [message], result: "Failed", duration: 1),
                device("M", result: "Passed", duration: 3),
            ]
            for nodes in [nodes, nodes.reversed()] {
                let read = try read([test(nodes, result: "Failed")], runs: [
                    run("M/arm64", [failure("boom", 1)]), run("M/x86_64"),
                ], devices: mac)

                XCTAssertEqual(
                    read.rows, ["M/arm64 t() failed 1.0: ! \(text)", "M/x86_64 t() passed 3.0: "]
                )
                XCTAssertEqual(read.faults, [])
            }
        }
    }

    /// Two such failures with the same text are as unclear as located ones.
    func testEqualFailuresWithoutASourceFileStayUnclear() throws {
        let read = try read([test([
            device("M", [message("<compiler-generated>:0: boom")], result: "Failed", duration: 1),
            device("M", [message("F.swift:9: boom")], result: "Failed", duration: 3),
        ], result: "Failed")], runs: mac.map { run($0, [failure("boom", 1)]) }, devices: mac)

        XCTAssertEqual(
            read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices]
        )
        XCTAssertEqual(read.rows, mac.map {
            "\($0) t() failed 9.0: ! <compiler-generated>:0: boom, ! F.swift:9: boom"
        })
    }
}
