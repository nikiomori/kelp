# Kelp's shell integration for bash: marks the prompt and each command (OSC 133) so Kelp can tell how a command ended.
# Kelp starts bash with this as its startup file (--rcfile); it reads the files a login bash reads, as it would, and
# then adds the marks. Nothing of yours is changed.
[ -r /etc/profile ] && builtin source /etc/profile
for _kelp_rc in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
    if [ -r "$_kelp_rc" ]; then
        builtin source "$_kelp_rc"
        break
    fi
done
builtin unset _kelp_rc

_kelp_ran=0 _kelp_at_prompt=0
# First in PROMPT_COMMAND, for the command's exit code; `_kelp_prompt` last, so the commands between aren't taken for
# the one you typed.
_kelp_status() {
    _kelp_ret=$?
    _kelp_at_prompt=0
}
_kelp_prompt() {
    [ "$_kelp_ran" = 1 ] && builtin printf '\e]133;D;%s;aid=kelp\a' "$_kelp_ret"
    _kelp_ran=0
    _kelp_last=$(HISTTIMEFORMAT= builtin history 1)
    case $PS1 in *'133;A;aid=kelp'*) ;; *) PS1='\[\e]133;A;aid=kelp\a\]'$PS1'\[\e]133;B;aid=kelp\a\]' ;; esac
    _kelp_at_prompt=1
}
# bash has no hook before a command, so the first one the DEBUG trap sees after a prompt is the line you typed.
_kelp_command() {
    [ "$_kelp_at_prompt" = 1 ] || return
    _kelp_at_prompt=0
    local LC_ALL=C line url= c n hex i
    line=$(HISTTIMEFORMAT= builtin history 1)
    _kelp_ran=1
    # A line history didn't keep (HISTCONTROL, a space before it) leaves the last one there, which isn't this one.
    if [ "$line" = "$_kelp_last" ]; then
        builtin printf '\e]133;C;aid=kelp\a'
        return
    fi
    line=${line#*[0-9] }
    line=${line#"${line%%[! ]*}"}
    for ((i = 0; i < ${#line}; i++)); do
        c=${line:i:1}
        case $c in
            [A-Za-z0-9._~/-]) url+=$c ;;
            *)  # bash 3.2 reads a byte over 127 as negative
                builtin printf -v n %d "'$c"
                builtin printf -v hex %%%02X $((n & 255))
                url+=$hex
                ;;
        esac
    done
    builtin printf '\e]133;C;aid=kelp;cmdline_url=%s\a' "$url"
}
# Limit: a DEBUG trap of your own (bash-preexec) is kept, and then commands aren't marked.
if [ -z "$(builtin trap -p DEBUG)" ]; then
    PROMPT_COMMAND="_kelp_status${PROMPT_COMMAND:+; $PROMPT_COMMAND}; _kelp_prompt"
    builtin trap '[ "$BASH_COMMAND" = _kelp_status ] || _kelp_command' DEBUG
fi
