#!/bin/sh
# Opens the app on a few scenes and writes each window to a PNG (KELP_SNAPSHOT: no screen-recording permission needed):
# the start page, Settings, a file, a terminal that ran a command. Fails when the app doesn't come up, crashes or draws
# nothing, or when the launch or a workspace switch takes longer than its budget. Run after `swift build` (KELP_APP: a
# build elsewhere); the pictures and logs go to $1 (default /tmp/kelp-ui) for a look by eye.
#
# Budgets: about 1.5 times CI's median over seven runs, so a slowdown of half shows. The first launch (daemon start,
# window, the snapshot's 1.5 s wait, quit) took 6.7-8.0 s there (median 6.9), the slowest of four switches 49-86 ms
# (median 66): 11 s and 120 ms, which the slowest run still keeps a quarter under. A local run under load may need
# KELP_LAUNCH_BUDGET_MS / KELP_SWITCH_BUDGET_MS raised.
set -eu
out=${1:-/tmp/kelp-ui}
mkdir -p "$out"
home=$(mktemp -d /tmp/kui.XXXX)   # short: the daemon's socket path must fit in 104 bytes
app=${KELP_APP:-.build/debug/KelpApp}
launch_budget_ms=${KELP_LAUNCH_BUDGET_MS:-11000}
switch_budget_ms=${KELP_SWITCH_BUDGET_MS:-120}
now_ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
# A project to show: a repository with a commit and a README.
repo="$home/demo"
mkdir -p "$repo"
git -C "$repo" init -q -b main
printf '# Demo\n\nKelp smoke test.\n' > "$repo/README.md"
git -C "$repo" add README.md
git -C "$repo" -c user.name=kelp -c user.email=kelp@example.com commit -qm init
# A second, to switch to: its workspace is named after its branch.
other="$home/other"
mkdir -p "$other"
git -C "$other" init -q -b other
git -C "$other" -c user.name=kelp -c user.email=kelp@example.com commit -qm init --allow-empty
# A scene takes about 9 s; one that hangs is stopped at 60 s with the app's stacks in its log (one sat 18 min, until
# the job's limit, its log empty).
scene() {
    name=$1
    shift
    started=$(now_ms)
    status=0
    perl scripts/within.pl 60 env KELP_HOME="$home" KELP_SNAPSHOT="$out/$name.png" "$@" "$app" > "$out/$name.log" 2>&1 \
        || status=$?
    if [ "$status" -ne 0 ]; then
        cat "$out/$name.log"
        if [ "$status" -eq 124 ]; then echo "$name: the app didn't finish in 60 s"; else echo "$name: the app failed"; fi
        exit 1
    fi
    size=$(stat -f%z "$out/$name.png" 2>/dev/null || echo 0)
    if [ "$size" -lt 20000 ]; then
        echo "$name: nothing drawn ($size bytes)"
        exit 1
    fi
    took=$(($(now_ms) - started))
    echo "$name: ok ($took ms)"
}
# Added by the app, as Add Project does: CI runs this as a launchd job, which the daemon holds to an agent's rules.
scene start KELP_SNAPSHOT_SHEET="project=$repo"
if [ "$took" -gt "$launch_budget_ms" ]; then
    echo "start: the launch took $took ms, over its $launch_budget_ms ms budget"
    exit 1
fi
# Workspace switches, timed by the app (KELP_SWITCH prints "SWITCH <name> <ms> ms" for each).
scene project2 KELP_SNAPSHOT_SHEET="project=$other"
switch() {
    scene switch KELP_SWITCH=other,main,other,main KELP_SNAPSHOT_DELAY=3
    switches=$(grep -c '^SWITCH .* ms$' "$out/switch.log" || true)
    slowest=$(awk '/^SWITCH .* ms$/ { if ($(NF-1) > max) max = $(NF-1) } END { print max + 0 }' "$out/switch.log")
    if [ "$switches" -ne 4 ]; then
        grep '^SWITCH' "$out/switch.log" || true
        echo "switch: $switches of 4 switches happened"
        exit 1
    fi
}
switch
# Over the budget, the switches are timed once more: a runner that stalls for a moment slows one try (141 ms, then
# 757 ms, where main's run of the same code took 101 ms); an app that got slower is slow in both.
if [ "$slowest" -gt "$switch_budget_ms" ]; then
    grep '^SWITCH' "$out/switch.log"
    echo "switch: the slowest took $slowest ms, over its $switch_budget_ms ms budget; once more"
    switch
fi
if [ "$slowest" -gt "$switch_budget_ms" ]; then
    grep '^SWITCH' "$out/switch.log"
    echo "switch: the slowest took $slowest ms again, over its $switch_budget_ms ms budget"
    exit 1
fi
echo "switch: slowest of 4 $slowest ms"
# The rest side by side: none of them is timed, and one after another they took 45 s.
#
# A terminal running a command: its answer (42) isn't in the command's text, so a pane that shows it ran it. Read off the
# app's own log ("PANE <id> <text>"): a "42" anywhere in the history files passed for it once, with a refusal in the pane.
terminal() {
    scene terminal KELP_SNAPSHOT_OPEN='terminal:?cmd=expr%2040%20%2B%202' KELP_TYPE='{wait}{wait}'
    if ! grep -q '^PANE .* 42$' "$out/terminal.log"; then
        grep '^PANE' "$out/terminal.log" || true
        echo "terminal: the command didn't run"
        exit 1
    fi
}
# The window at the largest text size, in a home of its own because the size is read when the daemon starts: what
# doesn't grow with the text, or grows out of its bar, shows here.
larger() {
    home=$(mktemp -d /tmp/kui.XXXX)
    printf '{"workbench.textSize": "larger"}\n' > "$home/settings.json"
    scene larger KELP_SNAPSHOT_SHEET="project=$repo"
    stop
}
# The daemon the app started goes with the scenes.
stop() {
    printf '{"jsonrpc":"2.0","id":1,"method":"daemon.shutdown"}\n' | nc -U -w 2 "$home/kelp.sock" > /dev/null 2>&1 || true
}
pids=
scene settings KELP_SNAPSHOT_WINDOW=settings & pids="$pids $!"
scene file KELP_SNAPSHOT_OPEN="file://$repo/README.md" & pids="$pids $!"
# The same file in dark: a colour kept from the light window shows here and nowhere else.
scene dark KELP_SNAPSHOT_DARK=1 KELP_SNAPSHOT_OPEN="file://$repo/README.md" & pids="$pids $!"
terminal & pids="$pids $!"
larger & pids="$pids $!"
failed=0
for pid in $pids; do wait "$pid" || failed=1; done
stop
exit $failed
