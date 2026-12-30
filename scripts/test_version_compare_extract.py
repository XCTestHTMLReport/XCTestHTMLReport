#!/usr/bin/env python3
"""Tests for scripts/version-compare/extract.py.

The readers are tested against synthetic documents that follow the two
documented shapes: report.junit as 3.0.0's JUnitReport.swift renders it, and
report.json as docs/json-schema.md specifies. Task 8's end-to-end run checks
the same readers against real binaries' output; these tests pin the mapping
rules (status fold, id normalization, aggregation) precisely.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import copy
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPT = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "version-compare", "extract.py"
)

JUNIT = """<?xml version='1.0' encoding='UTF-8'?>
<testsuites name='All' tests='4' failures='1' skipped='1'>
  <testsuite name='FirstSuite' tests='4' failures='1' skipped='1'>
  <testcase classname='FirstSuite' name='testPass()' time='0.05'/>
  <testcase classname='FirstSuite' name='testFail()' time='0.10'>
    <failure message='XCTAssertEqual failed: (&quot;0&quot;) is not equal to (&quot;1&quot;)'>
    </failure>
  </testcase>
  <testcase classname='FirstSuite' name='testSkip()' time='0.00'>
    <skipped/>
  </testcase>
  <testcase classname='FirstSuite' name='testRetry() (Iteration 1)' time='0.20'>
    <failure message='flaked'>
    </failure>
  </testcase>
  <testcase classname='FirstSuite' name='testRetry() (Iteration 2)' time='0.30'/>
  </testsuite>
</testsuites>
"""

REPORT_JSON = {
    "schemaVersion": "1.0.0",
    "runs": [{
        "destination": {"displayName": "iPhone 16 Pro",
                        "deviceIdentifier": "ABC", "modelName": "iPhone 16 Pro",
                        "operatingSystemVersion": "26.2"},
        "testables": [{
            "targetName": "SampleAppUITests",
            "groups": [{
                "kind": "group", "name": "FirstSuite",
                "identifier": "FirstSuite", "duration": 0,
                "children": [
                    {"kind": "testCase", "name": "testPass()",
                     "identifier": "FirstSuite/testPass()", "arguments": [],
                     "iterations": [{
                         "iterationNumber": None, "status": "passed",
                         "duration": 0.05,
                         "activities": [{
                             "title": "Start", "isFailure": False,
                             "start": None,
                             "attachments": [
                                 {"name": None, "filename": "aa.png",
                                  "filenameExtension": "png"},
                                 {"name": None, "filename": "bb.png",
                                  "filenameExtension": "png"},
                             ],
                             "subActivities": [{
                                 "title": "nested", "isFailure": False,
                                 "start": None,
                                 "attachments": [
                                     {"name": None, "filename": "cc.txt",
                                      "filenameExtension": "txt"}],
                                 "subActivities": [],
                             }],
                         }],
                     }]},
                    {"kind": "testCase", "name": "testRetry()",
                     "identifier": "FirstSuite/testRetry()", "arguments": [],
                     "iterations": [
                         {"iterationNumber": 1, "status": "failed",
                          "duration": 0.2,
                          "activities": [{"title": "x:1: flaked",
                                          "isFailure": True, "start": None,
                                          "attachments": [],
                                          "subActivities": []}]},
                         {"iterationNumber": 2, "status": "passed",
                          "duration": 0.3, "activities": []},
                     ]},
                ],
            }],
        }],
    }],
}


# As 3.0.0 writes two targets: one suite, named after the first of them.
TWO_TARGET_JUNIT = """<?xml version='1.0' encoding='UTF-8'?>
<testsuites name='All' tests='4' failures='1'>
  <testsuite name='KitTests' tests='4' failures='1'>
  <testcase classname='S' name='testOwn()' time='0.10'/>
  <testcase classname='S' name='testShared()' time='0.10'>
    <failure message='kit'>
    </failure>
  </testcase>
  <testcase classname='System Failures' name='System Failures' time='0.00'/>
  <testcase classname='S' name='testShared()' time='0.10'/>
  </testsuite>
</testsuites>
"""


def legacy_graph(targets):
    """The old lineage's report.json, reduced to what names the targets.

    KitTests also gets an empty group, which those versions render as a test.
    """
    testables = []
    for target, identifiers in targets:
        groups = [{"identifier": "All tests", "subtestGroups": [
            {"identifier": "S", "subtestGroups": [],
             "subtests": [{"identifier": i} for i in identifiers]}]}]
        if target == "KitTests":
            groups.append({"identifier": "System Failures"})
        testables.append({"targetName": target, "tests": groups})
    return [{"actions": [
        {"actionResult": {}},  # a build action has no tests
        {"actionResult": {"testsRef": {"referencedObject": {
            "summaries": [{"testableSummaries": testables}]}}}},
    ]}]


class ExtractTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(lambda: shutil.rmtree(self.dir, ignore_errors=True))
        self.render = os.path.join(self.dir, "render")
        self.out = os.path.join(self.dir, "extract")
        self.cells = []

    def add_cell(self, tool, fixture, status="ok", junit=None, report=None):
        rel = os.path.join(tool, fixture)
        cell_dir = os.path.join(self.render, rel)
        os.makedirs(cell_dir, exist_ok=True)
        artifacts = {"html": True, "junit": False, "json": False}
        if junit is not None:
            with open(os.path.join(cell_dir, "report.junit"), "w") as handle:
                handle.write(junit)
            artifacts["junit"] = True
        if report is not None:
            with open(os.path.join(cell_dir, "report.json"), "w") as handle:
                json.dump(report, handle)
            artifacts["json"] = True
        self.cells.append({"tool": tool, "fixture": fixture, "status": status,
                           "exitCode": 0 if status == "ok" else 3,
                           "wallSeconds": 1.0, "dir": rel,
                           "artifacts": artifacts})

    def run_extract(self):
        os.makedirs(self.render, exist_ok=True)
        with open(os.path.join(self.render, "cells.json"), "w") as handle:
            json.dump({"cells": self.cells, "provenance": {}}, handle)
        return subprocess.run(
            [sys.executable, SCRIPT, "--render", self.render,
             "--out", self.out],
            capture_output=True, text=True, check=False,
        )

    def cell_doc(self, tool, fixture):
        path = os.path.join(self.out, tool, f"{fixture}.json")
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)

    def index(self):
        with open(os.path.join(self.out, "index.json"),
                  encoding="utf-8") as handle:
            return json.load(handle)["cells"]

    def test_junit_cell_maps_statuses_and_merges_iterations(self):
        self.add_cell("2.5.1", "TestResults", junit=JUNIT)
        result = self.run_extract()
        self.assertEqual(result.returncode, 0, result.stderr)
        doc = self.cell_doc("2.5.1", "TestResults")
        # There is no graph here to name a target.
        by_id = {t["id"].removeprefix("unknown target in 2.5.1/"): t
                 for t in doc["tests"]}
        self.assertEqual(by_id["FirstSuite/testPass()"]["status"], "passed")
        self.assertEqual(by_id["FirstSuite/testFail()"]["status"], "failed")
        self.assertIn("is not equal to",
                      by_id["FirstSuite/testFail()"]["failureMessages"][0])
        self.assertEqual(by_id["FirstSuite/testSkip()"]["status"], "skipped")
        retry = by_id["FirstSuite/testRetry()"]  # two iterations, one row
        self.assertEqual(retry["status"], "mixed")
        self.assertAlmostEqual(retry["duration"], 0.5)
        self.assertIsNone(retry["attachmentCount"])
        self.assertEqual(doc["totals"]["mixed"], 1)
        self.assertEqual(doc["totals"]["passed"], 1)

    def test_schema_json_cell_counts_nested_attachments(self):
        self.add_cell("4.0.0rc1", "TestResults", report=REPORT_JSON)
        result = self.run_extract()
        self.assertEqual(result.returncode, 0, result.stderr)
        doc = self.cell_doc("4.0.0rc1", "TestResults")
        by_id = {t["id"]: t for t in doc["tests"]}
        test_pass = by_id["SampleAppUITests/FirstSuite/testPass()"]
        self.assertEqual(test_pass["attachmentCount"], 3)
        retry = by_id["SampleAppUITests/FirstSuite/testRetry()"]
        self.assertEqual(retry["status"], "mixed")
        self.assertIn("x:1: flaked", retry["failureMessages"])
        (entry,) = [c for c in self.index() if c["tool"] == "4.0.0rc1"]
        self.assertEqual(entry["source"], "json")

    def test_legacy_raw_graph_json_is_not_mistaken_for_the_schema(self):
        # Old versions' report.json is the raw xcresulttool graph: a top-level
        # array, no schemaVersion. The junit next to it must win.
        self.add_cell("3.0.0", "TestResults",
                      junit=JUNIT, report=[{"_values": []}])
        result = self.run_extract()
        self.assertEqual(result.returncode, 0, result.stderr)
        (entry,) = [c for c in self.index() if c["tool"] == "3.0.0"]
        self.assertEqual(entry["source"], "junit")

    def test_schema_json_keeps_same_named_tests_of_two_targets_apart(self):
        report = copy.deepcopy(REPORT_JSON)
        testables = report["runs"][0]["testables"]
        other = copy.deepcopy(testables[0])
        other["targetName"] = "KitTests"
        other["groups"][0]["children"][0]["iterations"][0]["status"] = "failed"
        testables.append(other)
        self.add_cell("4.0.0rc1", "TestResults", report=report)
        self.assertEqual(self.run_extract().returncode, 0)
        doc = self.cell_doc("4.0.0rc1", "TestResults")
        statuses = {t["id"]: t["status"] for t in doc["tests"]}
        self.assertEqual(statuses, {
            "KitTests/FirstSuite/testPass()": "failed",
            "KitTests/FirstSuite/testRetry()": "mixed",
            "SampleAppUITests/FirstSuite/testPass()": "passed",
            "SampleAppUITests/FirstSuite/testRetry()": "mixed",
        })

    def test_schema_json_uses_the_tests_own_status(self):
        # Since schema 2.0.0. The attempts differ, which alone reads as mixed,
        # but nothing was retried, so the test failed.
        report = copy.deepcopy(REPORT_JSON)
        report["schemaVersion"] = "2.0.0"
        cases = report["runs"][0]["testables"][0]["groups"][0]["children"]
        cases[0]["status"], cases[1]["status"] = "passed", "failed"
        self.add_cell("HEAD", "TestResults", report=report)
        self.assertEqual(self.run_extract().returncode, 0)
        doc = self.cell_doc("HEAD", "TestResults")
        self.assertEqual([t["status"] for t in doc["tests"]],
                         ["passed", "failed"])

    def test_schema_1_and_2_are_read_side_by_side(self):
        # In 2.0.0 a test outside any suite is right under its target, a
        # target can have no groups, and attempts can share a number.
        report = copy.deepcopy(REPORT_JSON)
        report["schemaVersion"] = "2.0.0"
        testables = report["runs"][0]["testables"]
        cases = testables[0]["groups"][0]["children"]
        for case in cases:
            case["status"] = "passed"
            for iteration in case["iterations"]:
                iteration["expectedFailureReasons"] = []
        outside = copy.deepcopy(cases[0])
        outside["name"] = outside["identifier"] = "outside()"
        outside["iterations"] *= 2
        testables[0]["groups"].insert(0, outside)
        testables.append({"targetName": "EmptyTests", "groups": []})
        self.add_cell("4.0.1", "TestResults", report=REPORT_JSON)
        self.add_cell("HEAD", "TestResults", report=report)
        result = self.run_extract()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual({c["source"] for c in self.index()}, {"json"})
        old, new = ({t["id"] for t in self.cell_doc(tool, "TestResults")["tests"]}
                    for tool in ("4.0.1", "HEAD"))
        self.assertEqual(len(old), 2)
        self.assertEqual(new - old, {"SampleAppUITests/outside()"})
        self.assertLessEqual(old, new)

    def test_junit_tests_get_their_target_from_the_legacy_graph(self):
        # The graph lists KitTests last and the JUnit lists it first: the old
        # versions sort a run's targets by name. testShared() ran twice in
        # SampleAppUITests, which is still one <testcase>.
        self.add_cell("3.0.0", "TestResults", junit=TWO_TARGET_JUNIT,
                      report=legacy_graph([
                          ("SampleAppUITests", ["S/testShared()"] * 2),
                          ("KitTests", ["S/testShared()", "S/testOwn()"]),
                      ]))
        result = self.run_extract()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        doc = self.cell_doc("3.0.0", "TestResults")
        statuses = {t["id"]: t["status"] for t in doc["tests"]}
        self.assertEqual(statuses, {
            "KitTests/S/testOwn()": "passed",
            "KitTests/S/testShared()": "failed",
            "KitTests/System Failures/System Failures": "passed",
            "SampleAppUITests/S/testShared()": "passed",
        })

    def test_junit_test_of_an_uncertain_target_is_not_guessed(self):
        # Two targets have testShared() but the JUnit has three rows of it.
        # Both versions are unsure, and must not match each other either.
        extra = "<testcase classname='S' name='testShared()' time='0.10'/>"
        junit = TWO_TARGET_JUNIT.replace("</testsuite>",
                                         extra + "</testsuite>")
        graph = legacy_graph([
            ("KitTests", ["S/testShared()", "S/testOwn()"]),
            ("SampleAppUITests", ["S/testShared()"]),
        ])
        for tool in ("2.5.1", "3.0.0"):
            self.add_cell(tool, "TestResults", junit=junit, report=graph)
        result = self.run_extract()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("no target known for 3 of 5", result.stderr)
        for tool in ("2.5.1", "3.0.0"):
            doc = self.cell_doc(tool, "TestResults")
            self.assertEqual({t["id"] for t in doc["tests"]}, {
                f"unknown target in {tool}/S/testShared()",
                "KitTests/S/testOwn()",
                "KitTests/System Failures/System Failures",
            })

    def test_failed_render_and_missing_artifacts_degrade_to_no_data(self):
        self.add_cell("2.5.1", "CrashResults", status="failed")
        self.add_cell("3.0.0", "CrashResults")  # ok but no junit, no json
        result = self.run_extract()
        self.assertEqual(result.returncode, 0, result.stderr)
        entries = {c["tool"]: c for c in self.index()}
        self.assertFalse(entries["2.5.1"]["extracted"])
        self.assertEqual(entries["2.5.1"]["reason"], "render failed")
        self.assertFalse(entries["3.0.0"]["extracted"])

    def test_truncated_schema_json_degrades_gracefully_with_index_written(self):
        # Schema-tagged but truncated report.json (missing required keys like "runs")
        # should degrade to extracted: false with a reason, not crash the batch
        truncated_json = {"schemaVersion": "1.0.0"}
        self.add_cell("4.0.0rc1", "Truncated", report=truncated_json)
        # Add a healthy sibling to verify the batch continues
        self.add_cell("4.0.0rc1", "Healthy", report=REPORT_JSON)
        result = self.run_extract()
        self.assertEqual(result.returncode, 0, result.stderr)
        entries = {c["fixture"]: c for c in self.index()}
        # Truncated cell must degrade
        self.assertFalse(entries["Truncated"]["extracted"])
        self.assertIn("json", entries["Truncated"]["reason"])
        # Healthy sibling must still extract
        self.assertTrue(entries["Healthy"]["extracted"])
        self.assertEqual(entries["Healthy"]["source"], "json")


if __name__ == "__main__":
    unittest.main()
