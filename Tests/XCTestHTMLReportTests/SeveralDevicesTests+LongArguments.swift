//
//  SeveralDevicesTests+LongArguments.swift
//
//  Two devices with one ID, and arguments whose names Xcode cut after 256
//  characters (#670). They tell the devices apart, or do not, just as short
//  ones do.
//

import XCTest
@testable import XCTestHTMLReportCore

extension SeveralDevicesTests {
    private var mac: [String] {
        ["M/arm64", "M/x86_64"]
    }

    /// The descriptions of two arguments, and the names of their nodes: short
    /// ones, long ones that begin alike, and long ones that do not.
    private var argumentPairs: [(descriptions: [String], names: [String])] {
        let alike = String(repeating: "x", count: 256)
        let other = String(repeating: "y", count: 256)
        return [
            (["0", "1"], ["0", "1"]),
            ([alike + "0", alike + "1"], [alike, alike]),
            ([alike + "0", other + "1"], [alike, other]),
        ]
    }

    /// The same failure, but of another argument. If the names tell the arguments
    /// apart, there is no fault, which would make the tool exit 3.
    ///
    /// If the long ones begin alike, only the order of the nodes does, and by that
    /// alone no result is given to a device. So the fault stays.
    func testLongArgumentsTellDevicesApart() throws {
        for (descriptions, names) in argumentPairs {
            func argument(_ index: Int, line: Int?) -> JSON {
                node(
                    "Arguments", names[index], line.map { [message("boom", line: $0)] } ?? [],
                    result: line == nil ? "Passed" : "Failed"
                )
            }
            let nodes = [
                device("M", [argument(0, line: 7), argument(1, line: nil)], result: "Failed"),
                device("M", [argument(0, line: nil), argument(1, line: 9)], result: "Failed"),
            ]
            for nodes in [nodes, nodes.reversed()] {
                let read = try read([test(nodes, result: "Failed", duration: 0)], runs: [
                    run("M/arm64", [step("arm64", 1)], arguments: [descriptions[0]]),
                    run("M/arm64", [failure("boom", 2)], arguments: [descriptions[1]]),
                    run("M/x86_64", [failure("boom", 1)], arguments: [descriptions[0]]),
                    run("M/x86_64", [step("x86_64", 2)], arguments: [descriptions[1]]),
                ], devices: mac)

                guard names[0] != names[1] else {
                    XCTAssertEqual(
                        read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices]
                    )
                    continue
                }
                XCTAssertEqual(read.rows, [
                    "M/arm64 t() failed 0.0: arm64, ! F.swift:9: boom",
                    "M/x86_64 t() failed 0.0: ! F.swift:7: boom, x86_64",
                ])
                XCTAssertEqual(read.faults, [])
            }
        }
    }

    /// The test failed on one device only, so the other one's status is right
    /// only if they are told apart.
    func testADeviceOnWhichALongArgumentPassedIsNotFailed() throws {
        for (descriptions, names) in argumentPairs {
            func arguments(_ children: [JSON], result: String) -> [JSON] {
                [
                    node("Arguments", names[0], result: "Passed"),
                    node("Arguments", names[1], children, result: result),
                ]
            }
            let read = try read([test([
                device(
                    "M",
                    arguments([message("boom", line: 7)], result: "Failed"),
                    result: "Failed"
                ),
                device("M", arguments([], result: "Passed"), result: "Passed"),
            ], result: "Failed", duration: 0)], runs: [
                run("M/arm64", arguments: [descriptions[0]]),
                run("M/arm64", arguments: [descriptions[1]]),
                run("M/x86_64", arguments: [descriptions[0]]),
                run("M/x86_64", [failure("boom", 1)], arguments: [descriptions[1]]),
            ], devices: mac)

            XCTAssertEqual(read.rows, [
                "M/arm64 t() passed 0.0: ", "M/x86_64 t() failed 0.0: ! F.swift:7: boom",
            ])
            XCTAssertEqual(read.faults, [])
        }
    }

    /// Both devices failed alike, on different lines. The names match now, but
    /// that does not say whose line is whose, so the fault stays, and with it
    /// exit code 3.
    func testLongArgumentsThatFailedAlikeTellNothing() throws {
        for (descriptions, names) in argumentPairs {
            func arguments(line: Int) -> [JSON] {
                [
                    node(
                        "Arguments", names[0], [message("boom", line: line)], result: "Failed"
                    ),
                    node("Arguments", names[1], result: "Passed"),
                ]
            }
            let read = try read([test([
                device("M", arguments(line: 7), result: "Failed"),
                device("M", arguments(line: 9), result: "Failed"),
            ], result: "Failed")], runs: mac.flatMap {
                [
                    run($0, [failure("boom", 1)], arguments: [descriptions[0]]),
                    run($0, arguments: [descriptions[1]]),
                ]
            }, devices: mac)

            XCTAssertEqual(
                read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices]
            )
            for row in read.rows {
                XCTAssertTrue(row.contains("F.swift:7: boom") && row.contains("F.swift:9: boom"))
            }
        }
    }
}
