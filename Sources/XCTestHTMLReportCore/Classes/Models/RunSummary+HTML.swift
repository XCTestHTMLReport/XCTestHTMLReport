//
//  RunSummary+HTML.swift
//  XCTestHTMLReport
//
//  Rendering for the summary header (#439, A1) and, since A3a, for the device
//  picker the header's device bars became. Split from `RunSummary.swift` so the
//  derivation — which is the part with rules about what may be read — is not
//  read alongside the string substitution.
//
//  Two renderings of one view model, deliberately: the band and the picker
//  state the same runs in the same order, from the same tallies, so they cannot
//  disagree. They are separate strings because they land in different parts of
//  the page — see `pickerHTML`.
//

import Foundation

extension RunSummary: HTML {
    var htmlTemplate: String {
        HTMLTemplates.runSummary
    }

    var htmlPlaceholderValues: [String: String] {
        [
            "N_OF_TESTS": String(tally.total),
            "TESTS_LABEL": tally.total == 1 ? "Test" : "Tests",
            "OVERALL_STATUS_CLASS": Self.iconClass(for: overallStatus),
            "RUN_TIMES": timesHTML,
            "DEVICES_LABEL": devices.count == 1 ? "1 device" : "\(devices.count) devices",
            "DONUT": donutHTML,
            "LEGEND": tally.buckets.map(Self.legendRow).joined(),
            "FAILURE_DIGEST": failureDigestHTML,
        ]
    }

    /// The device picker (#439, A3a), rendered separately from the band.
    ///
    /// Separately, because it belongs to a different part of the page: the
    /// band stands down for the Logs view and the picker must not, or reading
    /// a log would mean being unable to choose whose log it is. It is built
    /// here rather than in `RunDestination` because this is the type that
    /// already holds every run's tally, and the bars are half of what an
    /// option says.
    var pickerHTML: String {
        // A one-run report needs no run number and a several-run report can
        // need it badly — see `DeviceRow.ordinal`. Decided once, here, so every
        // option and the collapsed summary agree about whether they carry one.
        let numbered = devices.count > 1
        // Options first, current second — see `deviceOption` for the rule. The
        // other order let a destination named `[[DEVICE_OPTIONS]]` pull the
        // whole panel of buttons into the collapsed summary's one-line span.
        // This way round the only exposure left is a destination named
        // `[[CURRENT_DEVICE]]`, which gets a copy of the current label inside
        // an option: text where the other was controls. `PlaceholderOrderTests`
        // pins both this order and that boundary.
        return HTMLTemplates.devicePicker
            .replacingOccurrences(
                of: "[[DEVICE_OPTIONS]]",
                with: devices.map { Self.deviceOption($0, numbered: numbered) }.joined()
            )
            .replacingOccurrences(
                of: "[[CURRENT_DEVICE]]",
                with: devices.first.map { Self.destinationLabel($0, numbered: numbered) }
                    ?? "No device"
            )
    }

    /// Duration, when the bundles recorded it, then Test time — each in its
    /// masked `(N.NNs)` shape; see `HTMLTemplates.summaryDuration`.
    ///
    /// Without a wall-clock figure the summed one is still shown, under its
    /// own name. Calling it Duration is the mistake #541 was filed about.
    private var timesHTML: String {
        let testTimeHTML = HTMLTemplates.summaryTestTime
            .replacingOccurrences(of: "[[TEST_TIME]]", with: testTime.formattedSeconds)
        guard let duration else {
            return testTimeHTML
        }
        return HTMLTemplates.summaryDuration
            .replacingOccurrences(of: "[[RUN_DURATION]]", with: duration.formattedSeconds)
            + " &middot; " + testTimeHTML
    }

    /// The class the shared icon rules paint the run-wide glyph from. Those
    /// rules are named for the outcome, not for the `Status` case (`.skipped`
    /// draws `.skip`), so the mapping is spelled out rather than reusing
    /// `cssClass`, which names the row classes instead.
    private static func iconClass(for status: Status) -> String {
        switch status {
        case .failure: return "failure"
        case .success: return "success"
        default: return "skip"
        }
    }

    /// "12 passed, 6 failed, 1 skipped" — the caption under a picker option's
    /// bar, and the only reading of that bar assistive technology gets, since
    /// the bar itself is `aria-hidden`.
    private static func spokenTally(_ tally: RunSummary.Tally) -> String {
        guard tally.total > 0 else {
            return "No tests"
        }
        return tally.buckets.map(\.spoken).joined(separator: ", ")
    }

    private static func legendRow(_ bucket: Bucket) -> String {
        HTMLTemplates.summaryLegendRow
            .replacingOccurrences(of: "[[STATUS_CLASS]]", with: bucket.status.cssClass)
            .replacingOccurrences(
                of: "[[LABEL]]", with: bucket.label.stringByEscapingXMLChars
            )
            .replacingOccurrences(of: "[[COUNT]]", with: String(bucket.count))
    }

    /// One destination's label: the name, then the OS version in a secondary
    /// span rather than folded into it, because the version is the field that
    /// tells two otherwise identical destinations apart in a multi-runtime
    /// test plan.
    ///
    /// Rendered markup, not leaf text — both leaves inside it are escaped
    /// here.
    private static func destinationLabel(_ device: DeviceRow, numbered: Bool) -> String {
        var label = device.name.stringByEscapingXMLChars
        if !device.osVersion.isEmpty {
            label += " <span class=\"device-row-os\">"
                + device.osVersion.stringByEscapingXMLChars + "</span>"
        }
        guard numbered else {
            return label
        }
        // Inside the label rather than beside it, so the collapsed summary —
        // which the script fills from this element's text — carries the run
        // number too. A picker that can only tell two identical destinations
        // apart while it is open is not telling the reader which one they are
        // reading.
        return label + " <span class=\"device-row-run\">Run \(device.ordinal)</span>"
    }

    /// One option in the picker: the run's outcome glyph, its destination, the
    /// proportional bar and the same split in words, then the model.
    ///
    /// The bar is `aria-hidden` for the reason the ring is — the tally beside
    /// it is the accessible reading of the identical fact.
    ///
    /// What the device sidebar showed and this does not is its `Identifier:`
    /// line. Since #430 that line has carried the report's own element handle
    /// — a 32-character digest of the run's path through the report — rather
    /// than the destination's identifier, so it named nothing a reader could
    /// use or match against anything outside the page. The handle is still
    /// there, in `data-device` and in the ids it addresses, where it is
    /// machinery rather than content.
    private static func deviceOption(_ device: DeviceRow, numbered: Bool) -> String {
        // Order is a rule here, not a style: a chain of replacements fills
        // placeholders that earlier replacements *inserted* as readily as the
        // ones the template author wrote, so a value ends up protected by
        // going in after every placeholder it could contain the literal text
        // of — never before. This ran the other way round until the A3a
        // review: the identifier was substituted last "so a model or a device
        // name containing this placeholder could not be filled by it", which
        // is exactly backwards, since by then the name is already in the
        // string and its `[[DEVICE_IDENTIFIER]]` is a placeholder like any
        // other. Nothing unsafe reached the page — the digest is opaque hex
        // and every leaf is escaped before it is inserted — but a destination
        // named after the placeholder rendered a digest in its own name.
        //
        // The identifier goes first because it is the one value here that is
        // machine-derived: a 32-character digest that cannot contain a
        // placeholder, so nothing it inserts can be filled by what follows.
        // Of the two test-plan strings, the label goes ahead of the model
        // rather than the other way round: neither can be protected from the
        // other, and the worse of the two exposures is the one that inserts
        // *markup* into leaf text, which is the label.
        HTMLTemplates.deviceOption
            .replacingOccurrences(of: "[[DEVICE_IDENTIFIER]]", with: device.identifier)
            .replacingOccurrences(
                of: "[[DEVICE_STATUS_CLASS]]", with: iconClass(for: device.status)
            )
            .replacingOccurrences(of: "[[SEGMENTS]]", with: barSegments(device.tally))
            .replacingOccurrences(
                of: "[[DEVICE_TALLY]]",
                with: spokenTally(device.tally).stringByEscapingXMLChars
            )
            .replacingOccurrences(
                of: "[[DEVICE_LABEL]]", with: destinationLabel(device, numbered: numbered)
            )
            .replacingOccurrences(
                of: "[[DEVICE_MODEL]]", with: device.model.stringByEscapingXMLChars
            )
    }

    /// The bar's rects, in a 0–100 user-space viewBox so a segment's width is
    /// its percentage.
    private static func barSegments(_ tally: Tally) -> String {
        segments(of: tally).map { segment in
            HTMLTemplates.summaryBarSegment
                .replacingOccurrences(of: "[[STATUS_CLASS]]", with: segment.status.cssClass)
                .replacingOccurrences(of: "[[X]]", with: format(segment.start))
                .replacingOccurrences(of: "[[WIDTH]]", with: format(segment.length))
        }.joined()
    }

    /// The ring, as one stroked circle per non-empty bucket.
    ///
    /// `pathLength="100"` rebases the dash units onto the same 0–100 scale the
    /// bar uses, so both readings share one arithmetic and neither needs π.
    /// Each arc is a *stroke*: `stroke-dasharray` draws exactly its own share
    /// and leaves the rest of the circumference as gap, and
    /// `stroke-dashoffset` rotates that dash to where the previous arc ended.
    /// `rotate(-90 …)` starts the run at twelve o'clock, as Xcode's does.
    private var donutHTML: String {
        let arcs = Self.segments(of: tally).map { segment in
            HTMLTemplates.summaryDonutSegment
                .replacingOccurrences(of: "[[STATUS_CLASS]]", with: segment.status.cssClass)
                .replacingOccurrences(of: "[[DASH]]", with: Self.format(segment.length))
                .replacingOccurrences(
                    of: "[[GAP]]", with: Self.format(100 - segment.length)
                )
                .replacingOccurrences(of: "[[OFFSET]]", with: Self.format(-segment.start))
        }.joined()
        return HTMLTemplates.summaryDonut
            .replacingOccurrences(of: "[[SEGMENTS]]", with: arcs)
    }

    private var failureDigestHTML: String {
        guard !failures.isEmpty else {
            // No failures, no card. The digest exists to answer "what broke";
            // an empty one answers nothing and costs a screenful.
            return ""
        }
        let rows = failures.map { failure in
            HTMLTemplates.summaryFailureRow
                .replacingOccurrences(of: "[[UUID]]", with: failure.uuid)
                .replacingOccurrences(
                    of: "[[TEST_NAME]]", with: failure.testName.stringByEscapingXMLChars
                )
                .replacingOccurrences(
                    of: "[[MESSAGE]]", with: failure.message.stringByEscapingXMLChars
                )
                .replacingOccurrences(
                    of: "[[SUITE_NAME]]", with: failure.suiteName.stringByEscapingXMLChars
                )
        }.joined()
        return HTMLTemplates.summaryFailureDigest
            .replacingOccurrences(of: "[[FAILURE_ROWS]]", with: rows)
            .replacingOccurrences(
                of: "[[FAILURES_LABEL]]",
                with: failures.count == 1 ? "1 failure" : "\(failures.count) failures"
            )
    }

    /// One bucket's share of the ring and of the bar: where it starts and how
    /// far it runs, on a 0–100 scale.
    private struct Segment {
        let status: Status
        let start: Double
        let length: Double
    }

    /// Both ends are computed from the running count rather than by
    /// accumulating the lengths, so rounding can neither leave a hairline gap
    /// between two arcs nor let the last one overshoot the circle.
    private static func segments(of tally: Tally) -> [Segment] {
        guard tally.total > 0 else {
            return []
        }
        var result: [Segment] = []
        var consumed = 0
        for bucket in tally.buckets {
            let start = 100 * Double(consumed) / Double(tally.total)
            consumed += bucket.count
            let end = 100 * Double(consumed) / Double(tally.total)
            result.append(Segment(status: bucket.status, start: start, length: end - start))
        }
        return result
    }

    /// Fixed precision, so a render is reproducible byte for byte (#430) and
    /// two backends that agree on the counts agree on the markup.
    ///
    /// Zero is normalised first: the first arc's offset is `-0`, which `%.4f`
    /// writes as `-0.0000`.
    private static func format(_ value: Double) -> String {
        String(format: "%.4f", value == 0 ? 0 : value)
    }
}
