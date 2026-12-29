#!/usr/bin/env python3
"""Print xcodebuild options for the tests that haven't passed yet in a test log, one per line; nothing if all have.

Usage: scripts/tests-left.py <log>
A UI test counts as done once it has passed or been skipped (the opt-in live tests), so one that failed, crashed or was
never reached is left. Unit tests take seconds together, so they're left as a whole until a run of all of them passes.
"""
import pathlib
import re
import sys

log = pathlib.Path(sys.argv[1]).read_text(errors="replace")
last = {}
for suite, test, result in re.findall(r"^Test Case '-\[BlygUITests\.(\w+) (\w+)\]' (passed|failed|skipped)", log, re.M):
    last[suite, test] = result
units_passed = False
for run in re.split(r"^Command line invocation:", log, flags=re.M)[1:]:
    if results := re.findall(r"^. Test run with .* (passed|failed) after", run, re.M):
        # The summary doesn't say when only some of the unit tests ran, but the command line does.
        some = re.search(r"-(only|skip)-testing[: \"]+BlygTests/", "".join(run.splitlines()[:3]))
        units_passed = results[-1] == "passed" and (units_passed or not some)
if not units_passed:
    print("-only-testing:BlygTests")
for path in sorted((pathlib.Path(__file__).parent.parent / "BlygUITests").glob("*.swift")):
    suite = None
    for line in path.read_text().splitlines():
        if found := re.search(r"\bclass (\w+): XCTestCase", line):
            suite = found[1]
        elif (found := re.match(r"\s+func (test\w+)\(", line)) and last.get((suite, found[1])) not in ("passed", "skipped"):
            print(f"-only-testing:BlygUITests/{suite}/{found[1]}")
