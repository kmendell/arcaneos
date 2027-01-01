# shellcheck shell=bash
# Codex uses BASH_ENV. Bash skips it when stdin is a socket, and Claude passes
# one for commands with a heredoc, so its SessionStart hook also sources this
# file before each command. Use only builtins, even on repeats.
# A nested agent inherits both session IDs; ARCANEOS_AGENT comes from the inner agent's
# own settings, so use it to pick the inner session ID.
case ${ARCANEOS_AGENT:-} in
  claude) _arcaneos_key=${CLAUDE_CODE_SESSION_ID:-} ;;
  codex) _arcaneos_key=${CODEX_THREAD_ID:-} ;;
  *) _arcaneos_key=${CLAUDE_CODE_SESSION_ID:-${CODEX_THREAD_ID:-}} ;;
esac
if [[ $_arcaneos_key =~ ^[a-zA-Z0-9-]{1,64}$ ]]; then
  # Older T3 servers can still pass the shared viewer's DISPLAY to agents.
  # Keep explicit displays such as SSH forwarding and xvfb-run.
  if [[ -n ${ARCANEOS_DISPLAY:-} ]]; then
    # Once per session, as with a private screen. A child shell keeps env -u DISPLAY and xvfb-run.
    if [[ ${ARCANEOS_SCREEN:-} != "$_arcaneos_key $ARCANEOS_DISPLAY" ]]; then
      export DISPLAY="$ARCANEOS_DISPLAY" ARCANEOS_SCREEN="$_arcaneos_key $ARCANEOS_DISPLAY"
    fi
  elif [[ ${DISPLAY:-} == :99 ]]; then
    unset DISPLAY
  elif [[ -n ${ARCANEOS_SCREEN:-} && ${DISPLAY:-} == "${ARCANEOS_SCREEN#* }" &&
    ${ARCANEOS_SCREEN% *} != "$_arcaneos_key" ]]; then
    unset DISPLAY # inherited from the outer agent, not set explicitly
  fi
  # Every account can write to /tmp. Trust a screen only in this user's own folder.
  if [[ -z ${DISPLAY:-} && -z ${ARCANEOS_DISPLAY:-} && -O /tmp/arcaneos-spaces && ! -L /tmp/arcaneos-spaces &&
    -r /tmp/arcaneos-spaces/by-key/$_arcaneos_key ]] &&
    read -r _arcaneos_display <"/tmp/arcaneos-spaces/by-key/$_arcaneos_key" &&
    [[ ${ARCANEOS_SCREEN:-} != "$_arcaneos_key $_arcaneos_display" ]] && # removed on purpose, such as env -u DISPLAY
    [[ $_arcaneos_display =~ ^:1[0-9][0-9]$ && -S /tmp/.X11-unix/X${_arcaneos_display#:} ]]; then
    export DISPLAY="$_arcaneos_display" ARCANEOS_SCREEN="$_arcaneos_key $_arcaneos_display"
  fi
fi
unset _arcaneos_key _arcaneos_display
