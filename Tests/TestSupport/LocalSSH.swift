import Foundation

/// `ssh` that runs the command here (the host is this Mac). One for the whole test process, at the path KELP_SSH names
/// from the start (TestSupportC), made before a test's daemon asks for it: two tests making their own could overwrite
/// each other's. A file `down-<host>` beside it: that host has no shared connection open (`ssh -O check` fails);
/// `unreachable-<host>`: it can't be reached (ssh fails, 255).
public let localSSH: String = {
    let shim = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KELP_SSH"] ?? "")
    try? """
    #!/bin/sh
    eval "h=\\${$#}"; case "$*" in *"-O check"*) [ -e "$(dirname "$0")/down-$h" ] && exit 255;; esac   # no connection to $h
    if [ "$1" = -G ]; then   # ssh's expanded socket path; an offline host's socket is missing
        socket=$0
        [ ! -e "$(dirname "$0")/down-$h" ] || socket="$0.offline"
        printf 'controlpath %s\\n' "$socket"
        exit 0
    fi
    while [ $# -gt 1 ]; do
        case "$1" in
            -o|-S) shift 2;;
            -T|-tt|--) shift;;
            -O) printf '%s\\n' "$*" >> "$(dirname "$0")/ssh.log"; exit 0;;
            *) h=$1; shift; break;;
        esac
    done
    [ -e "$(dirname "$0")/unreachable-$h" ] && { echo "ssh: Could not resolve hostname $h" >&2; exit 255; }
    printf '%s\\n' "$1" >> "$(dirname "$0")/ssh.log"
    case "$1" in *cut-short*) head -c 3 | exec /bin/sh -c "$1";; esac   # a connection dropped part way through
    slow="$(dirname "$0")/slow-host"   # held, saying so, when asked to be
    case "$1" in *slow-host*) [ -e "$slow" ] && : > "$slow-asked"; while [ -e "$slow" ]; do sleep 0.1; done;; esac
    case "$1" in *held-host*) while [ -e "$(dirname "$0")/held-host" ]; do sleep 0.1; done;; esac   # no answer, while asked for none
    unset KELP_SHELL_MARKS OSC7577_TOKEN   # ssh sends no environment: the host gets them only in the command
    exec /bin/sh -c "$1"
    """.write(to: shim, atomically: true, encoding: .utf8)
    chmod(shim.path, 0o755)
    return shim.path
}()
