# Kelp's shell integration for zsh: marks the prompt and each command (OSC 133) so Kelp can tell how a command ended.
# Kelp starts zsh with ZDOTDIR pointing here; this puts yours back, reads your .zshenv, and zsh reads the rest of your
# files from there as it always does. Nothing of yours is changed.
if [[ -n "${KELP_ZDOTDIR+x}" ]]; then
    ZDOTDIR=$KELP_ZDOTDIR
    builtin unset KELP_ZDOTDIR
else
    builtin unset ZDOTDIR
fi
# The terminal's own tag on its marks, which output from elsewhere can't know.
builtin typeset -g _kelp_aid=${KELP_SHELL_MARKS-}
builtin unset KELP_SHELL_MARKS
[[ -r "${ZDOTDIR-$HOME}/.zshenv" ]] && builtin source -- "${ZDOTDIR-$HOME}/.zshenv"

if [[ -o interactive ]]; then
    builtin typeset -g _kelp_ran=0
    _kelp_precmd() {
        builtin local ret=$?
        (( _kelp_ran )) && builtin print -rn -- $'\e]133;D;'"$ret;aid=$_kelp_aid"$'\a'
        _kelp_ran=0
        # On a host, Kelp's `kelp` there goes first on PATH once the login files, which may set PATH anew, have run.
        [[ -z ${KELP_BIN-} ]] || { path=($KELP_BIN $path); builtin unset KELP_BIN }
        _kelp_marks
        # A theme may set the prompt anew in a hook of its own, so the marks go on last, from the next prompt.
        [[ ${precmd_functions[-1]} == _kelp_marks ]] || precmd_functions=(${precmd_functions:#_kelp_marks} _kelp_marks)
    }
    _kelp_marks() {
        [[ $PS1 == *"133;A;aid=$_kelp_aid"* ]] ||
            PS1=$'%{\e]133;A;aid='"$_kelp_aid"$'\a%}'$PS1$'%{\e]133;B;aid='"$_kelp_aid"$'\a%}'
    }
    # Percent-encodes $1 into REPLY, byte by byte.
    _kelp_url() {
        builtin local LC_ALL=C c hex
        builtin local -i i
        REPLY=
        for (( i = 1; i <= ${#1}; i++ )); do
            c=${1[i]}
            case $c in
                [A-Za-z0-9._~/-]) REPLY+=$c ;;
                *) builtin printf -v hex '%%%02X' "'$c"; REPLY+=$hex ;;
            esac
        done
    }
    # The line, and the folder it runs in.
    _kelp_preexec() {
        builtin local REPLY line
        _kelp_url "$1"
        line=$REPLY
        _kelp_url "$PWD"
        builtin print -rn -- $'\e]133;C;aid='"$_kelp_aid;cmdline_url=$line;cwd_url=$REPLY"$'\a'
        _kelp_ran=1
    }
    # First, so the exit code it reads is the command's, not another hook's.
    builtin typeset -ga precmd_functions preexec_functions
    precmd_functions=(_kelp_precmd $precmd_functions)
    preexec_functions+=(_kelp_preexec)
fi
