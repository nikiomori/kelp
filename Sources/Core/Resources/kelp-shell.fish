# Kelp's shell integration for fish: marks the prompt and each command (OSC 133) so Kelp can tell how a command ended.
# Kelp starts fish with its folder first in XDG_DATA_DIRS, where fish reads this; this puts XDG_DATA_DIRS back as it
# was. Nothing of yours is changed.
if set -q KELP_XDG_DATA_DIRS
    set -gx XDG_DATA_DIRS $KELP_XDG_DATA_DIRS
    set -e KELP_XDG_DATA_DIRS
else
    set -e XDG_DATA_DIRS
end

status is-interactive; or exit

function __kelp_prompt --on-event fish_prompt
    # Your prompt is defined after this file is read, so it gets its marks at the first prompt.
    if not functions -q __kelp_your_prompt; and functions -q fish_prompt
        functions -c fish_prompt __kelp_your_prompt
        function fish_prompt
            printf '\e]133;A;aid=kelp\a'
            __kelp_your_prompt
            printf '\e]133;B;aid=kelp\a'
        end
    end
end

function __kelp_preexec --on-event fish_preexec
    printf '\e]133;C;aid=kelp;cmdline_url=%s\a' (string escape --style=url -- $argv[1])
end

function __kelp_postexec --on-event fish_postexec
    printf '\e]133;D;%s;aid=kelp\a' $status
end
