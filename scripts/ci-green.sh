#!/bin/zsh
# Refuses to go on unless CI passed on main for the commit about to be published (HEAD, or the one given): a release
# cut on a red main ships what the tests caught. Thread Sanitizer and the Release build run in Nightly (nightly on main,
# or workflow_dispatch on main), not on every push, so publish also wants Nightly green for the same commit.
# Run by `make publish` and `make publish-beta`.
set -euo pipefail
SHA=$(git rev-parse "${1:-HEAD}")

check() {
  local workflow=$1 label=$2 hint=$3
  local STATUS CONCLUSION URL
  read -r STATUS CONCLUSION URL <<< "$(gh run list --workflow "$workflow" --branch main --commit "$SHA" -L 1 \
    --json status,conclusion,url --jq '.[0] | "\(.status) \(.conclusion) \(.url)"')" || true
  if [[ -z "${STATUS:-}" || $STATUS == null ]]; then
    echo "$label hasn't run on main for ${SHA:0:7}: $hint"
    exit 1
  elif [[ $STATUS != completed ]]; then
    echo "$label is still running on main for ${SHA:0:7}: publish once it passes ($URL)."
    exit 1
  elif [[ $CONCLUSION != success ]]; then
    echo "$label failed on main for ${SHA:0:7}: fix it first ($URL)."
    exit 1
  fi
}

check CI CI "push it and wait for the run, then publish."
check nightly.yml Nightly "dispatch the Nightly workflow on main and wait for it, then publish."
