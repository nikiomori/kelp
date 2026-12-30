#!/usr/bin/env python3
"""Prints where the program that just ended crashed, by macOS's report: names of functions, no paths. macOS writes it
some seconds after the crash; an older one is another program's.
Usage: scripts/crash-report.py [FOLDER of the reports]"""
import json
import os
import re
import sys
import time

since = time.time() - 5
folder = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/Library/Logs/DiagnosticReports")


def newest():
    """The newest report that is whole: a line about it, then the report itself."""
    files = [os.path.join(folder, name) for name in os.listdir(folder) if name.endswith(".ips")]
    for path in sorted((f for f in files if os.stat(f).st_mtime >= since), key=os.path.getmtime, reverse=True):
        try:
            report = json.loads(open(path, errors="replace").read().partition("\n")[2])
        except ValueError:
            continue   # still being written, or not of a crash
        if report.get("threads"):
            return report
    return None


report = None
for _ in range(20):
    report = newest() if os.path.isdir(folder) else None
    if report:
        break
    time.sleep(1)
if not report:
    sys.exit("no crash report")

crashed, images = report.get("faultingThread", 0), report.get("usedImages", [])
kind, ended = report.get("exception", {}), report.get("termination", {})
print("crash report:", report.get("procName"), kind.get("type"), kind.get("signal"), ended.get("indicator") or "")
for said in (line for lines in report.get("asi", {}).values() for line in lines):
    print("  said:", re.sub(r"/\S*/", "", said)[:400])
for number in dict.fromkeys([crashed, 0]):
    print(f"  thread {number}" + (" crashed" if number == crashed else ""))
    for frame in report["threads"][number].get("frames", [])[:25]:
        at = frame.get("imageIndex", -1)
        print("   ", images[at].get("name") if 0 <= at < len(images) else "?", frame.get("symbol", "-")[:160])
