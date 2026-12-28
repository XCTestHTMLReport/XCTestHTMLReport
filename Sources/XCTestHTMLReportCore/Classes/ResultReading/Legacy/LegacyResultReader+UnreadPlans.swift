//
//  LegacyResultReader+UnreadPlans.swift
//  XCTestHTMLReportCore
//
//  Runs whose stored test plan cannot be read (#606), and how they are told
//  apart from actions that never had tests, such as a build.
//

import Foundation
import XCResultKit

extension LegacyResultReader {
    /// An action's stored test plan, or `nil` when it has none or it cannot be
    /// read: see `lostItsPlan` for which of the two it is. What could not be
    /// decoded of a plan that was read goes to `report`.
    func readPlan(
        of action: ActionRecord, report: (LegacyLosses) -> Void
    ) -> ActionTestPlanRunSummaries? {
        let result = action.actionResult
        var losses = LegacyLosses()
        if let id = result.testsRef?.id,
           let plan = file.getTestPlanRunSummaries(
               id: id, logReference: result.logRef?.id,
               inspect: { losses = LegacyLosses.inPlan($0) }
           ),
           !Self.lacksItsTests(plan, of: result)
        {
            report(losses)
            return plan
        }
        // A build has no tests to miss, so it is not worth a warning. Tests
        // that could not start are, and this line is all that is said of them.
        if Self.lostItsPlan(result) || result.status == "failedToStart" {
            Logger.warning("Can't find test reference for action \(action.title ?? "")")
        }
        return nil
    }

    /// Reports the runs whose test plan the bundle should hold and that could
    /// not be read, so the tool exits 3 like for any other degraded report.
    /// Returns whether there were any.
    ///
    /// Called only once some run was read. With none, the whole bundle is
    /// already reported as unreadable, and this would report it twice.
    func recordUnreadablePlans(
        of actions: [ActionRecord], read plans: [ActionTestPlanRunSummaries?]
    ) -> Bool {
        var foundAny = false
        for (index, (action, plan)) in zip(actions, plans).enumerated()
            where plan == nil && Self.lostItsPlan(action.actionResult)
        {
            foundAny = true
            // Merged runs often share a plan and a device, so the position in
            // the bundle is what tells them apart. `relativePath` is the path
            // to the bundle as the user gave it.
            let name = action.testPlanName ?? action.title ?? "unnamed test plan"
            file.faultCollector.record(
                .missingTestPlan,
                "\(name) on \(action.runDestination.displayName), action \(index + 1) of "
                    + "\(actions.count) in \(file.url.relativePath)"
            )
        }
        return foundAny
    }

    /// Whether a plan that was read is not the one the action wrote: it is
    /// empty, and the action counts tests.
    ///
    /// XCResultKit makes an empty plan of any stored object that decodes. Xcode
    /// itself writes one when building the tests failed, and counts no tests.
    static func lacksItsTests(
        _ plan: ActionTestPlanRunSummaries, of result: ActionResult
    ) -> Bool {
        plan.summaries.isEmpty && (result.metrics.testsCount ?? 0) > 0
    }

    /// Whether an action with no readable test plan is missing something.
    ///
    /// Xcode 27.1 writes a reference to the plan for every action that got as
    /// far as testing: also when no test matched, when all were skipped, when
    /// the host app crashed at launch, and when building the tests failed. It
    /// writes none, and counts no tests, for a build, an analyze or an archive,
    /// nor for a test action that could not start.
    static func lostItsPlan(_ result: ActionResult) -> Bool {
        result.testsRef != nil || (result.metrics.testsCount ?? 0) > 0
    }
}
