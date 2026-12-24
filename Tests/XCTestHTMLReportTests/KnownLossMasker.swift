//
//  KnownLossMasker.swift
//
//  Removes exactly the differences declared in differential-allowlist.json
//  from a rendered report, so the differential test can assert that what
//  remains is identical across backends.
//
//  Each rule here corresponds 1:1 to an allow-list entry, by name. Adding a
//  rule without adding the entry (or vice versa) fails
//  testEveryAllowListRuleIsImplemented.
//

import Foundation

enum KnownLossMasker {
    /// Three rules are gone because their divergence is. `activityTypeClasses`
    /// went when the port dropped `activityType`; `durations` went when the
    /// modern reader started adding up a suite's tests (#537). Durations are
    /// compared now, by `reconcilingDurations`. `wrapperGroups` went when the
    /// report stopped drawing those levels (#267); they are still in `--json`,
    /// where `JsonClassMask` accounts for them.
    static let implementedRules: Set<String> = [
        "attachmentDisplayNames",
        "failureTitlePrefix",
    ]

    static func mask(_ html: String, rules: [String]) -> String {
        var masked = html
        for rule in rules {
            masked = apply(rule, to: masked)
        }
        // Canonicalize line shape before comparing. Template concatenation
        // joins adjacent sibling blocks onto one line (`</div>  <div …>`), and
        // *which* boundaries join depends on what precedes them. Splitting adjacent tags onto their
        // own lines removes
        // the artifact symmetrically without touching content; the earlier
        // rules have already masked every unescaped text line this could
        // otherwise bite (attachment names). Then collapse the whitespace-only
        // lines the removals leave behind.
        masked = replace(masked, #">[ \t]+<"#, with: ">\n<")
        return masked
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// Both renders, masked by `rules` and with their durations reconciled:
    /// the two strings the differential requires to be equal.
    static func maskedPair(
        legacy: String, modern: String, rules: [String]
    ) -> (legacy: String, modern: String) {
        let maskedLegacy = mask(legacy, rules: rules)
        return (
            maskedLegacy,
            reconcilingDurations(in: mask(modern, rules: rules), with: maskedLegacy)
        )
    }

    /// `render` with each `(N.NNs)` written as `reference` writes it, where
    /// the two are at most one display step (0.01s) apart.
    ///
    /// The two formats measure a repetition independently, and add up a
    /// parameterized test differently (#477), so a duration can differ by about
    /// a millisecond and land on either side of a rounding boundary. Anything
    /// further apart is a real difference and is left to fail the comparison,
    /// as are all of them when the renders hold different numbers of durations.
    static func reconcilingDurations(in render: String, with reference: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\((\d+\.\d+)s\)"#) else {
            return render
        }
        func matches(_ text: String) -> [NSTextCheckingResult] {
            regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        }
        let ours = matches(render)
        let theirs = matches(reference)
        guard ours.count == theirs.count else {
            return render
        }
        let source = render as NSString
        let target = reference as NSString
        let result = NSMutableString(string: render)
        // Backwards, so a replacement never moves a range still to be used.
        for (our, their) in zip(ours, theirs).reversed() {
            guard
                let ourValue = Double(source.substring(with: our.range(at: 1))),
                let theirValue = Double(target.substring(with: their.range(at: 1))),
                // Half a step of slack for binary floating point.
                abs(ourValue - theirValue) < 0.015
            else {
                continue
            }
            result.replaceCharacters(in: our.range, with: target.substring(with: their.range))
        }
        return result as String
    }

    /// Which rules actually mask a real divergence between these two renders.
    ///
    /// A rule "fires" when leaving it out (with every other rule still
    /// applied) leaves the two renders unequal — i.e. the rule is necessary,
    /// not merely matching. This is the anti-rot probe: once Apple fills a
    /// gap, the divergence disappears, the rule stops being necessary, and
    /// `testEveryAllowListEntryStillMasksARealDivergence` fails until the
    /// entry is deleted. Only meaningful once the fully-masked renders are
    /// equal — while they differ, omitting any rule trivially leaves them
    /// unequal and every rule reports as firing.
    static func firedRules(legacy: String, modern: String, rules: [String]) -> Set<String> {
        var fired: Set<String> = []
        for rule in rules {
            let others = rules.filter { $0 != rule }
            let pair = maskedPair(legacy: legacy, modern: modern, rules: others)
            if pair.legacy != pair.modern {
                fired.insert(rule)
            }
        }
        return fired
    }

    private static func apply(_ rule: String, to html: String) -> String {
        switch rule {
        case "attachmentDisplayNames":
            // The `[[NAME]]` line inside `<p class="attachment list-item">`.
            // It is the third template line — the type-icon `<span>` sits
            // between the `<p>` and the name — so the anchor spans both
            // preceding lines. Anchoring on the icon span also keeps the rule
            // from ever touching a non-attachment `<p>`.
            //
            // The type icon's `left` float class is gone: A2 (#439) made the
            // row a flex line. Deleted from the anchor rather than made
            // optional. The masker only ever sees two renders of the *same*
            // build — `DifferentialTests` compares two readers of one binary —
            // so an anchor that also matched a pre-A2 report would widen the
            // rule to buy a cross-revision property that nothing in the repo
            // consumes.
            //
            // The replacement is anchored on the `row-name` wrapper A2 added
            // and takes only the text inside it, not the whole line. The
            // entry declares that attachment display *names* diverge; the
            // wrapper markup around them is not part of that claim and stays
            // compared, so a future divergence in the wrapper itself cannot
            // hide under an entry that never covered it.
            let nameInsideWrapper = #"(<p class="attachment[^"]*">\n"#
                + #"\s*<span class="icon [a-z-]*icon"[^\n]*></span>\n"#
                + #"\s*<span class="row-name">)[^<]*(</span>)"#
            let namedLines = replace(html, nameInsideWrapper, with: "$1ATTACHMENT_NAME$2")
            // One divergence, two sites since #462: the same display name is
            // also the `alt` of every attachment-derived image. Masking only
            // the text line would let the `alt` reintroduce the difference
            // this entry already accounts for. Matched on an exact class so
            // the two `displayed-*` preview panes — whose `alt` is empty in
            // both backends — stay compared.
            return replace(
                namedLines,
                #"(<img class="(?:screenshot|screenshot-flow|screenshot-tail|gif)"[^\n]*?)alt="[^"]*""#,
                with: "$1alt=\"ATTACHMENT_NAME\""
            )
        case "failureTitlePrefix":
            // Two shapes, not one. Verified on `TestResults`:
            //   legacy  "Assertion Failure at FirstSuite.swift:86:XCTAssertTrue failed - Test
            //   failed"
            //   modern  "FirstSuite.swift:86: XCTAssertTrue failed - Test failed"
            // An earlier revision stripped only the legacy form, so modern's
            // own `<file>:<line>: ` prefix survived and every failing test
            // still differed after masking — the entry's justification claimed
            // a convergence the rule did not deliver.
            let legacyStripped = replace(
                html, #"[A-Za-z ]+ at [^\s:]+:\d+:\s*"#, with: ""
            )
            return replace(legacyStripped, #"[\w.+-]+\.swift:\d+:\s*"#, with: "")
        default:
            return html
        }
    }

    private static func replace(
        _ text: String, _ pattern: String, with template: String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: template
        )
    }
}
