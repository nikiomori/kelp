#!/bin/bash
# Runs test bundles that `swift build` made, side by side. Each argument is one process: a bundle, then what its run is
# given ("CoreTests", "KelpAppTests --no-parallel --skip x"). "KelpAppTests/3 --no-parallel" is three processes with a
# third of the bundle's tests each: every third of its list, so a new test always runs somewhere.
# Not `swift test --skip-build`: on a CI runner that takes 20 s to start its first test, runs the bundles one after
# another, and wants every bundle of the package built.
# Prints each run's output whole, in the order given, then the issues of all of them; fails when any run did. One that
# hung is stopped after LIMIT seconds (scripts/within.pl), one that quit before its summary fails (scripts/whole-run.sh).
# Up to three tests that failed in a run are run once more, by themselves: a busy runner stalls now and then, and a whole
# job again costs half an hour and another wait for a Mac. One that passes then is told as flaky, in a warning on the pull
# request. A run that crashed, hung or broke in more places fails at once, and so does one the sanitizer (SANITIZE,
# nightly) saw a data race in.
# One crash is WebKit's own: rarely, as a page closes, it ends the program that shows it. A run that this cut off starts
# again from its first test, once and right away, and a warning says so.
# SANITIZE=thread: the bundles were built with --sanitize=thread. KELP_TEST_HELPER: a stand-in for the helper, in tests.
# Limit: the helper is SwiftPM's own, not an interface; if it moves, go back to `swift test`.
here=$(dirname "$0")
xcode=$(xcode-select -p)
usr=$xcode/Toolchains/XcodeDefault.xctoolchain/usr
platform=$xcode/Platforms/MacOSX.platform/Developer
helper=${KELP_TEST_HELPER:-$usr/libexec/swift/pm/swiftpm-testing-helper}
libraries=(DYLD_FRAMEWORK_PATH="$platform/Library/Frameworks" DYLD_LIBRARY_PATH="$platform/usr/lib")
if [ "$SANITIZE" = thread ]; then
    libraries+=(DYLD_INSERT_LIBRARIES="$(ls "$usr"/lib/clang/*/lib/darwin/libclang_rt.tsan_osx_dynamic.dylib | head -1)")
fi
logs=$(mktemp -d)
binary() { echo ".build/debug/$1.xctest/Contents/MacOS/$1"; }
runs=()
for run in "$@"; do
    read -r name rest <<< "$run"
    if [[ $name != */* ]]; then runs+=("$run"); continue; fi
    parts=${name#*/} name=${name%/*} bundle=$(binary "${name%/*}")
    # Suite/function, without its arguments' labels: "OneAtATime/aTabCloses".
    if ! perl "$here/within.pl" 60 env "${libraries[@]}" "$helper" --test-bundle-path "$bundle" --build-system swiftbuild \
        "$bundle" --testing-library swift-testing --list-tests > "$logs/list" \
        || ! sed -n "s/^$name\.\([^(]*\)(.*/\1/p" "$logs/list" | sort -u > "$logs/names" || [ ! -s "$logs/names" ]; then
        echo "::error::$name listed no tests"
        exit 1
    fi
    for ((part = 0; part < parts; part++)); do
        names=$(awk -v n="$parts" -v i="$part" 'NR % n == i' "$logs/names" | paste -sd '|' -)
        runs+=("$name $rest --filter ^$name\.($names)\(")
    done
done
# Runs a bundle with what follows it as arguments. The first argument is the run's own name.
start() {
    local own=$logs/swiftpm-testing-helper-$1 bundle
    bundle=$(binary "$2")
    # A name of its own for each process, which is its UserDefaults domain: in one they share, a test that clears the
    # window's saved frame would move another process's window.
    ln -s "$helper" "$own"
    # env after perl: /usr/bin/perl is the system's, which drops DYLD_ variables.
    "$here/whole-run.sh" perl "$here/within.pl" "${LIMIT:-600}" env "${libraries[@]}" "$own" \
        --test-bundle-path "$bundle" --build-system swiftbuild "$bundle" --testing-library swift-testing "${@:3}" 2>&1
}
# Runs a bundle as `start` does, its output to its log, and once more when WebKit cut it off.
whole() {
    local log=$logs/$1 status
    start "$@" > "$log"
    status=$?
    cutOff "$log" "$status" || return "$status"
    sed -i '' 's/^::error::/cut off: /' "$log"
    { echo "Once more, from its first test: $2"; start "$1-whole" "${@:2}"; } >> "$log"
    status=$?
    local crash="a crash in WebKit as a page closed (IPC::Connection::dispatcher) cut a run of $2 off"
    if [ "$status" = 0 ]; then
        echo "::warning title=A run started twice::$crash; its second one passed" >> "$log"
    else
        echo "::error::$crash; its second one failed" >> "$log"
    fi
    return "$status"
}
# Whether the run with log $1 and exit status $2 ended by that crash (scripts/crash-report.py), with no test failed before.
cutOff() {
    [ -z "$SANITIZE" ] && [ "$2" = 137 ] && ! grep -q '✘' "$1" && awk '
        /^  thread [0-9]+/ { crashed = / crashed$/ }
        crashed && / IPC::Connection::dispatcher\(\)/ { closing = 1 }
        crashed && / IPC::StreamConnectionWorkQueue::processStreams\(\)/ { queue = 1 }
        END { exit !(closing && queue) }' "$1"
}
# Whether the tests that failed in run $1 pass by themselves.
again() {
    local log=$logs/$1 names count name
    ! grep -qE '^::error::|WARNING: ThreadSanitizer' "$log" || return 1
    names=$(sed $'s/\x1b\\[[0-9;]*m//g' "$log" \
        | sed -nE 's/^✘ Test ([A-Za-z0-9_]+)\(.*\) (with [0-9]+ test cases? )?failed after .*/\1/p' | sort -u)
    count=$(grep -c . <<< "$names")
    [ "$count" -ge 1 ] && [ "$count" -le 3 ] || return 1
    read -r name _ <<< "${runs[$1]}"
    echo "Once more, by themselves: $(paste -sd ' ' - <<< "$names")"
    start "$1-again" "$name" --no-parallel --filter "^$name\.(.*/)?($(paste -sd '|' - <<< "$names"))\(" \
        > "$logs/$1-again"
    local status=$? ran
    cat "$logs/$1-again"
    ran=$(sed -nE 's/^[^ ]+ Test run with ([0-9]+) tests? .*/\1/p' "$logs/$1-again" | tail -1)
    [ "$status" = 0 ] && [ "${ran:-0}" -ge "$count" ] || return 1   # a filter that finds no test passes too
    while read -r name; do echo "::warning title=Flaky test::$name failed, then passed by itself"; done <<< "$names"
}
pids=()
for run in "${runs[@]}"; do
    read -ra words <<< "$run"
    whole "${#pids[@]}" "${words[@]}" &
    pids+=($!)
done
broken=() failed=()
for i in "${!pids[@]}"; do
    wait "${pids[$i]}" || broken+=("$i")
    cat "$logs/$i"
done
for i in "${broken[@]}"; do again "$i" || failed+=("$i"); done
for i in "${failed[@]}"; do
    echo "::error::failed: $(cut -c1-200 <<< "${runs[$i]}")"
    grep -aE '✘ Test .* recorded an issue|^timed out' "$logs/$i"
done
rm -rf "$logs"
[ ${#failed[@]} = 0 ]
