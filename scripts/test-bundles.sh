#!/bin/bash
# Runs test bundles that `swift build` made, side by side. Each argument is one process: a bundle, then what its run is
# given ("CoreTests", "KelpAppTests --no-parallel --skip x"). "KelpAppTests/4 --no-parallel" is four processes with a
# quarter of the bundle's tests each: every fourth of its list, so a new test always runs somewhere. Not `swift test --skip-build`: on a CI runner that takes
# 20 s to start its first test, runs the bundles one after another, and wants every bundle of the package built.
# Prints each run's output whole, in the order given, then the issues of all of them; fails when any run did. One that
# hung is stopped after LIMIT seconds (scripts/within.pl), one that quit before its summary fails (scripts/whole-run.sh).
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
pids=()
for run in "${runs[@]}"; do
    read -ra words <<< "$run"
    bundle=$(binary "${words[0]}")
    # A name of its own for each process, which is its UserDefaults domain: in one they share, a test that clears the
    # window's saved frame would move another process's window.
    own=$logs/swiftpm-testing-helper-${#pids[@]}
    ln -s "$helper" "$own"
    # env after perl: /usr/bin/perl is the system's, which drops DYLD_ variables.
    "$here/whole-run.sh" perl "$here/within.pl" "${LIMIT:-600}" env "${libraries[@]}" "$own" \
        --test-bundle-path "$bundle" --build-system swiftbuild "$bundle" --testing-library swift-testing \
        "${words[@]:1}" > "$logs/${#pids[@]}" 2>&1 &
    pids+=($!)
done
failed=()
for i in "${!pids[@]}"; do
    wait "${pids[$i]}" || failed+=("$i")
    cat "$logs/$i"
done
for i in "${failed[@]}"; do
    echo "::error::failed: $(cut -c1-200 <<< "${runs[$i]}")"
    grep -aE '✘ Test .* recorded an issue|^timed out' "$logs/$i"
done
rm -rf "$logs"
[ ${#failed[@]} = 0 ]
