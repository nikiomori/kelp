# Kelp's shell integration for zsh: marks the prompt and each command (OSC 133) so Kelp can tell how a command ended.
# Kelp starts zsh with ZDOTDIR pointing here; this puts yours back, reads your .zshenv, and zsh reads the rest of your
# files from there as it always does. Nothing of yours is changed.
if [[ -n "${KELP_ZDOTDIR+x}" ]]; then
    ZDOTDIR=$KELP_ZDOTDIR
    builtin unset KELP_ZDOTDIR
else
    builtin unset ZDOTDIR
fi
[[ -r "${ZDOTDIR-$HOME}/.zshenv" ]] && builtin source -- "${ZDOTDIR-$HOME}/.zshenv"

if [[ -o interactive ]]; then
    builtin typeset -g _kelp_ran=0
    _kelp_precmd() {
        builtin local ret=$?
        (( _kelp_ran )) && builtin print -rn -- $'\e]133;D;'"$ret"$';aid=kelp\a'
        _kelp_ran=0
        _kelp_marks
        # A theme may set the prompt anew in a hook of its own, so the marks go on last, from the next prompt.
        [[ ${precmd_functions[-1]} == _kelp_marks ]] || precmd_functions=(${precmd_functions:#_kelp_marks} _kelp_marks)
    }
    _kelp_marks() {
        [[ $PS1 == *'133;A;aid=kelp'* ]] || PS1=$'%{\e]133;A;aid=kelp\a%}'$PS1$'%{\e]133;B;aid=kelp\a%}'
    }
    _kelp_preexec() {
        builtin local LC_ALL=C line=$1 url= c hex
        builtin local -i i
        for (( i = 1; i <= ${#line}; i++ )); do
            c=${line[i]}
            case $c in
                [A-Za-z0-9._~/-]) url+=$c ;;
                *) builtin printf -v hex '%%%02X' "'$c"; url+=$hex ;;
            esac
        done
        builtin print -rn -- $'\e]133;C;aid=kelp;cmdline_url='"$url"$'\a'
        _kelp_ran=1
    }
    # First, so the exit code it reads is the command's, not another hook's.
    builtin typeset -ga precmd_functions preexec_functions
    precmd_functions=(_kelp_precmd $precmd_functions)
    preexec_functions+=(_kelp_preexec)
fi
