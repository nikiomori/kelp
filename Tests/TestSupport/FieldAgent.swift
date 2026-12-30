import Foundation

/// An agent with a field, as bash runs it: it works on a line sent until its last stop key, which can put the line back
/// into the field, and notes the lines and the keys it got at once. Or it is as Crush is with a line sent as it works
/// (`Queue`).
public struct FieldAgent: Sendable {
    private let notes = tmp().path
    /// The key that stops it, as often as it takes, whether the line is in the field again then, and what the field
    /// begins with.
    private let stops: [String], givesBack: Bool, mark: String, queue: Queue?
    /// What it reports once it was stopped.
    private let after: String
    public init(
        stops: [String] = ["\u{1B}"], givesBack: Bool = true, mark: String = ">", queue: Queue? = nil,
        after: String = "idle"
    ) {
        (self.stops, self.givesBack, self.mark, self.queue, self.after) = (stops, givesBack, mark, queue, after)
    }

    /// It keeps such a line for its next step and shows how many it has. The first stop key drops them and does nothing
    /// else, unless it has just begun them.
    public enum Queue: String, Sendable { case dropped, begun }

    public var args: [String] {
        let script = #"""
            stty raw -echo intr undef; shown=ready; field=; last=; left=$STOPS; kept=0
            draw() {
              printf '\033[2J\033[H%s\r\n' "$shown"
              [ $kept -gt 0 ] && printf '│ ▶ %s Queued │ ctrl+t open\r\n' $kept
              [ -n "$QUEUE" ] && [ "$shown" = working ] && [ $left -lt $STOPS ] &&
                printf ' esc press again to cancel\r\n'
              printf '%s %s' "$MARK" "$field"
            }
            says() { shown=$1; draw; printf '\033]7501;state=%s\007' "$1"; }
            draw
            while IFS= read -rn1 -d '' k; do
              case "$k" in
              $'\r'|$'\n')
                printf '%s\n' "$field" >> "$NOTES-lines"; last=$field; field=
                if [ -n "$QUEUE" ] && [ "$shown" = working ]; then kept=$((kept + 1)); draw; continue; fi
                left=$STOPS
                case "$last" in *\?) says blocked ;; *) says working ;; esac ;;
              $'\177') field=${field%?}; draw ;;
              $'\033'|$'\003')
                printf '%q ' "$k" >> "$NOTES-keys"
                [ "$shown$k" = "working$STOP" ] || continue
                if [ $kept -gt 0 ]; then kept=0; draw; [ "$QUEUE" = dropped ] && continue; fi
                left=$((left - 1)); [ $left -gt 0 ] && { [ -n "$QUEUE" ] && draw; continue; }
                [ -n "$GIVES" ] && field=$last; says "$AFTER" ;;
              *) field=$field$k; draw ;;
              esac
            done
            """#
        return ["-c", script]
    }
    public var env: [String: String] {
        [
            "NOTES": notes, "STOP": stops.first ?? "", "STOPS": String(stops.count), "GIVES": givesBack ? "yes" : "",
            "MARK": mark, "QUEUE": queue?.rawValue ?? "", "AFTER": after
        ]
    }

    /// The lines sent to it.
    public var lines: [String] { noted("lines").split(separator: "\n").map(String.init) }
    /// Its stop keys, as bash quotes them: `$'\E'` and `$'\003'`.
    public var keys: [String] { noted("keys").split(separator: " ").map(String.init) }
    private func noted(_ what: String) -> String {
        FileManager.default.contents(atPath: notes + "-" + what).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
