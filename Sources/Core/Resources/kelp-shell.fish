# Kelp's shell integration for fish: marks the prompt and each command (OSC 133) so Kelp can tell how a command ended.
# Kelp starts fish with its folder first in XDG_DATA_DIRS, where fish reads this; this puts XDG_DATA_DIRS back as it
# was. Nothing of yours is changed.
if set -q KELP_XDG_DATA_DIRS
    set -gx XDG_DATA_DIRS $KELP_XDG_DATA_DIRS
    set -e KELP_XDG_DATA_DIRS
else
    set -e XDG_DATA_DIRS
end

# The terminal's own tag on its marks, which output from elsewhere can't know.
set -g __kelp_aid "$KELP_SHELL_MARKS"
set -e KELP_SHELL_MARKS
# The agents Kelp knows by their commands, and Kelp's `kelp` (__kelp_agent).
set -g __kelp_agent_names (string split -n ' ' -- "$KELP_AGENTS")
set -g __kelp_agent_bin "$KELP_AGENTS_BIN"
set -e KELP_AGENTS KELP_AGENTS_BIN

status is-interactive; or exit

function __kelp_prompt --on-event fish_prompt
    # On a host, Kelp's `kelp` there goes first on PATH once your files, which may set PATH anew, have run.
    if set -q KELP_BIN
        set -gx PATH $KELP_BIN $PATH
        set -eg KELP_BIN
    end
    # An agent typed at the prompt is a chat in Kelp: its command goes through `kelp`, which becomes the agent. A
    # function of yours by that name stays, and `command claude` goes past Kelp's.
    for name in $__kelp_agent_names
        if command -q $name; and not functions -q $name
            eval "function $name --wraps $name; __kelp_agent $name \$argv; end"
        end
    end
    set -g __kelp_agent_names
    # Your prompt is defined after this file is read, so it gets its marks at the first prompt.
    if not functions -q __kelp_your_prompt; and functions -q fish_prompt
        functions -c fish_prompt __kelp_your_prompt
        function fish_prompt
            printf '\e]133;A;aid=%s\a' $__kelp_aid
            __kelp_your_prompt
            printf '\e]133;B;aid=%s\a' $__kelp_aid
        end
    end
end

function __kelp_agent
    if test -x "$__kelp_agent_bin"
        $__kelp_agent_bin __agent $argv
    else
        command $argv
    end
end

function __kelp_preexec --on-event fish_preexec
    printf '\e]133;C;aid=%s;cmdline_url=%s;cwd_url=%s\a' $__kelp_aid (string escape --style=url -- $argv[1]) \
        (string escape --style=url -- $PWD)
end

function __kelp_postexec --on-event fish_postexec
    printf '\e]133;D;%s;aid=%s\a' $status $__kelp_aid
end
