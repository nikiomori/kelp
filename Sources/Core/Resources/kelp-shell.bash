# Kelp's shell integration for bash: marks the prompt and each command (OSC 133) so Kelp can tell how a command ended.
# Kelp starts bash with this as its startup file (--rcfile); it reads the files a login bash reads, as it would, and
# then adds the marks. Nothing of yours is changed.
# The terminal's own tag on its marks, which output from elsewhere can't know.
_kelp_aid=$KELP_SHELL_MARKS
builtin unset KELP_SHELL_MARKS
# The agents Kelp knows by their commands, and Kelp's `kelp` (below).
_kelp_agent_names=${KELP_AGENTS-} _kelp_agent_bin=${KELP_AGENTS_BIN-}
builtin unset KELP_AGENTS KELP_AGENTS_BIN
[ -r /etc/profile ] && builtin source /etc/profile
for _kelp_rc in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
    if [ -r "$_kelp_rc" ]; then
        builtin source "$_kelp_rc"
        break
    fi
done
builtin unset _kelp_rc
# On a host, Kelp's `kelp` there goes first on PATH, after the login files, which may set PATH anew.
[ -z "${KELP_BIN-}" ] || PATH=$KELP_BIN:$PATH
builtin unset KELP_BIN

# An agent typed at the prompt is a chat in Kelp: its command goes through `kelp`, which becomes the agent. A function
# of yours by that name stays, and `command claude` goes past Kelp's.
_kelp_agent() {
    if [ -x "$_kelp_agent_bin" ]; then "$_kelp_agent_bin" __agent "$@"; else builtin command "$@"; fi
}
for _kelp_name in $_kelp_agent_names; do
    if builtin type -P "$_kelp_name" >/dev/null && ! builtin declare -F "$_kelp_name" >/dev/null; then
        # `function`, because an alias of yours by that name would be expanded before `()`.
        builtin eval "function $_kelp_name { _kelp_agent $_kelp_name \"\$@\"; }"
    fi
done
builtin unset _kelp_name _kelp_agent_names

_kelp_ran=0 _kelp_at_prompt=0
# First in PROMPT_COMMAND, for the command's exit code; `_kelp_prompt` last, so the commands between aren't taken for
# the one you typed.
_kelp_status() {
    _kelp_ret=$?
    _kelp_at_prompt=0
}
_kelp_prompt() {
    local line
    line=$(HISTTIMEFORMAT= builtin history 1)
    # A new line the DEBUG trap never saw ran nothing in this shell itself, only a subshell, `(exit 5)`: it's marked
    # now, as it ends. Limit: one history didn't keep (HISTCONTROL) goes unmarked.
    if [ "$_kelp_ran" = 0 ] && [ -n "${_kelp_prompted-}" ] && [ "$line" != "$_kelp_last" ]; then
        _kelp_start "$line"
        _kelp_ran=1
    fi
    [ "$_kelp_ran" = 1 ] && builtin printf '\e]133;D;%s;aid=%s\a' "$_kelp_ret" "$_kelp_aid"
    _kelp_ran=0 _kelp_prompted=1
    _kelp_last=$line
    case $PS1 in
        *"133;A;aid=$_kelp_aid"*) ;;
        *) PS1='\[\e]133;A;aid='$_kelp_aid'\a\]'$PS1'\[\e]133;B;aid='$_kelp_aid'\a\]' ;;
    esac
    _kelp_at_prompt=1
}
# Percent-encodes $1 into _kelp_reply, byte by byte.
_kelp_url() {
    local LC_ALL=C c n hex i
    _kelp_reply=
    for ((i = 0; i < ${#1}; i++)); do
        c=${1:i:1}
        case $c in
            [A-Za-z0-9._~/-]) _kelp_reply+=$c ;;
            *)  # bash 3.2 reads a byte over 127 as negative
                builtin printf -v n %d "'$c"
                builtin printf -v hex %%%02X $((n & 255))
                _kelp_reply+=$hex
                ;;
        esac
    done
}
# bash has no hook before a command, so the first one the DEBUG trap sees after a prompt is the line you typed.
_kelp_command() {
    [ "$_kelp_at_prompt" = 1 ] || return
    _kelp_at_prompt=0
    local line cwd
    line=$(HISTTIMEFORMAT= builtin history 1)
    _kelp_ran=1
    _kelp_url "$PWD"
    cwd=$_kelp_reply
    # A line history didn't keep (HISTCONTROL, a space before it) leaves the last one there, which isn't this one.
    if [ "$line" = "$_kelp_last" ]; then
        builtin printf '\e]133;C;aid=%s;cwd_url=%s\a' "$_kelp_aid" "$cwd"
        return
    fi
    _kelp_start "$line"
}
# Marks the line `history 1` printed ($1) as started, in this folder.
_kelp_start() {
    local line=${1#*[0-9] } cwd
    _kelp_url "$PWD"
    cwd=$_kelp_reply
    _kelp_url "${line#"${line%%[! ]*}"}"
    builtin printf '\e]133;C;aid=%s;cmdline_url=%s;cwd_url=%s\a' "$_kelp_aid" "$_kelp_reply" "$cwd"
}
# Limit: a DEBUG trap of your own (bash-preexec) is kept, and then commands aren't marked.
if [ -z "$(builtin trap -p DEBUG)" ]; then
    PROMPT_COMMAND="_kelp_status${PROMPT_COMMAND:+; $PROMPT_COMMAND}; _kelp_prompt"
    builtin trap '[ "$BASH_COMMAND" = _kelp_status ] || _kelp_command' DEBUG
fi
