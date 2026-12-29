#!/usr/bin/env python3
"""Divide the UI tests into parts that should take equally long; print each part's xcodebuild options on a line of its own.

Usage: scripts/test-parts.py <parts> [log]
Times come from an earlier run's log. A test it doesn't have counts as 15 s.
The opt-in live Studio tests stay in one part: they share a real Studio, and each checks that nothing else is changing it.
"""
import pathlib
import re
import sys

parts = [[0.0, []] for _ in range(int(sys.argv[1]))]
log = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else None
text = log.read_text(errors="replace") if log and log.exists() else ""
took = {(suite, test): float(seconds) for suite, test, seconds in
        re.findall(r"^Test Case '-\[BlygUITests\.(\w+) (\w+)\]' (?:passed|failed|skipped) \(([\d.]+) seconds", text, re.M)}
tests, live = [], []
for path in sorted((pathlib.Path(__file__).parent.parent / "BlygUITests").glob("*.swift")):
    suite = None
    for line in path.read_text().splitlines():
        if found := re.search(r"\bclass (\w+): XCTestCase", line):
            suite = found[1]
        elif found := re.match(r"\s+func (test\w+)\(", line):
            (live if suite == "StudioLiveUITests" else tests).append(
                (took.get((suite, found[1]), 15.0), [f"-only-testing:BlygUITests/{suite}/{found[1]}"]))
if live:
    tests.append((sum(seconds for seconds, _ in live), [option for _, options in live for option in options]))
if not tests:
    sys.exit("No UI tests found.")
for seconds, options in sorted(tests, reverse=True):  # the longest first, each to the part with the least so far
    part = min(parts, key=lambda p: p[0])
    part[0] += seconds
    part[1] += options
for seconds, options in parts:
    print(*options)
    print(f"{len(options)} tests, about {seconds:.0f} s", file=sys.stderr)
