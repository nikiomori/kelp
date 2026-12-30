#!/usr/bin/env python3
"""Prints where the program that just ended crashed, by macOS's report: names of functions, no paths. macOS writes it
some seconds after the crash; an older one is another program's. A program that crashed in the same place before gets no
new report: macOS marks the older one anew. Signal 9 ends a trap in WebKit, or it is macOS, for memory: with no crash to
read, its report of that names the program.
Usage: scripts/crash-report.py SIGNAL [FOLDER of the reports [SECONDS to wait]]"""
import json
import os
import re
import sys
import time

since = time.time() - 5
signal = int(sys.argv[1])
reports = "/Library/Logs/DiagnosticReports"
crashes, memory = sys.argv[2:3] * 2 or [os.path.expanduser("~") + reports, reports]


def newest(folder, part):
    """The newest report with a `part` that is whole: a line about it, then the report itself."""
    if not os.path.isdir(folder):
        return None
    files = [os.path.join(folder, name) for name in os.listdir(folder) if name.endswith(".ips")]
    for path in sorted((f for f in files if os.stat(f).st_mtime >= since), key=os.path.getmtime, reverse=True):
        try:
            report = json.loads(open(path, errors="replace").read().partition("\n")[2])
        except ValueError:
            continue   # still being written, or not a report
        if report.get(part):
            return report
    return None


report = None
for _ in range(int((sys.argv[3:] or [60])[0])):   # one came 20 s after the crash
    report = newest(crashes, "threads")
    if report:
        break
    time.sleep(1)
if not report and signal == 9:
    report = newest(memory, "processes")
if not report:
    sys.exit("no crash report")
if "threads" not in report:
    page = report.get("memoryStatus", {}).get("pageSize", 16384)
    print("macOS ended programs for their memory:")
    for one in report["processes"]:
        if one.get("reason"):
            print(f"  {one.get('name')}: {one['reason']}, it held {one.get('rpages', 0) * page >> 20} MB")
    most = sorted(report["processes"], key=lambda one: -one.get("rpages", 0))[:8]
    print("  most memory:", ", ".join(f"{one.get('name')} {one.get('rpages', 0) * page >> 20} MB" for one in most))
    sys.exit()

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
