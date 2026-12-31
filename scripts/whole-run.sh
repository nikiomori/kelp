#!/bin/bash
# Runs a test command (scripts/whole-run.sh swift test …) and fails when a test run ended before its summary. A test
# process that quits midway with exit code 0 (its main run loop stopped: see `testsClickWithoutAppKitsEventLoop`)
# otherwise passes, with the tests after that point never run and the failures before it untold.
# KELP_CRASH_REPORTS: another folder of crash reports and the seconds to wait for one, in tests.
set -o pipefail
log=$(mktemp)
"$@" 2>&1 | tee "$log"
status=$?
# Whole lines only: a test's own arguments can quote them.
started=$(grep -cE '^[^ ]+ Test run started\.' "$log")
ended=$(grep -cE '^[^ ]+ Test run with [0-9]+ tests? ' "$log")
# How a run ended that said nothing: 128 and the signal's number after a crash (scripts/within.pl).
if [ "$started" = 0 ] || [ "$started" != "$ended" ]; then
    echo "the command's exit status: $status"
    [ "$status" -gt 128 ] && python3 "$(dirname "$0")/crash-report.py" $((status - 128)) $KELP_CRASH_REPORTS 2>&1
fi
rm -f "$log"
if [ "$started" = 0 ]; then
    # A bundle that didn't load, or a test helper that left before its first line.
    echo "::error::no test run started"
    [ "$status" = 0 ] && status=1
elif [ "$started" != "$ended" ]; then
    echo "::error::$((started - ended)) of $started test runs ended before their summary:" \
        "the tests after that point didn't run"
    [ "$status" = 0 ] && status=1
fi
exit "$status"
