#!/usr/bin/env bash
# BashMaster single entry point. Pure Bash, Bash 3.2 compatible.
# BM_VERSION is defined here and nowhere else.
# Dual mode: sourced by .bashrc (interactive startup) or executed directly (CLI).

BM_VERSION="0.1.4"

# Physical install directory, resolved with pure Bash (no dirname/readlink).
_bm_entry=${BASH_SOURCE[0]}
if [[ $_bm_entry == */* ]]; then
    _bm_entry_dir=${_bm_entry%/*}
else
    _bm_entry_dir=.
fi
BM_BM_DIR=$(cd -P -- "$_bm_entry_dir" 2>/dev/null && pwd -P) || BM_BM_DIR=''
unset _bm_entry _bm_entry_dir

# Direct execution: load the libs and dispatch the CLI, no startup hooks.
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    source "$BM_BM_DIR/lib/safe.sh" || exit 1
    source "$BM_BM_DIR/lib/config.sh" || exit 1
    source "$BM_BM_DIR/lib/core.sh" || exit 1
    bm_core_bootstrap || exit 1
    # CLI subcommands need the plugin functions; startup hooks are skipped.
    bm_plugin_init_all
    # init hooks may register config keys that were skipped on first load.
    [[ -z ${BM_CONFIG_FILE:-} ]] || bm_config_load "$BM_CONFIG_FILE" || exit 1
    bm_cli_dispatch "$@"
    exit $?
fi

# Sourced mode: guards first — no output and no side effects on these paths.
[[ $- == *i* ]] || return 0
if [[ ${BASHMASTER_DISABLE:-} == 1 ]]; then
    return 0
fi

source "$BM_BM_DIR/lib/safe.sh" ||
    { printf 'bashmaster: cannot load lib/safe.sh\n' >&2; return 0; }
source "$BM_BM_DIR/lib/config.sh" ||
    { printf 'bashmaster: cannot load lib/config.sh\n' >&2; return 0; }
source "$BM_BM_DIR/lib/core.sh" ||
    { printf 'bashmaster: cannot load lib/core.sh\n' >&2; return 0; }
bm_core_bootstrap || return 0

bm_plugin_init_all
[[ -z ${BM_CONFIG_FILE:-} ]] || bm_config_load "$BM_CONFIG_FILE" || return 0
bm_plugin_startup_all

bashmaster() { bm_cli_dispatch "$@"; }
bm() { bashmaster "$@"; }
bmq() {
    if _bm_is_enabled quickcmd; then
        # Bare `bmq` opens the menu (0 exits, 1-10 runs a slot). A numeric
        # argument runs that slot directly; any other argument is forwarded,
        # so `bmq add ...` / `bmq list` keep working.
        if (($# == 0)); then
            bashmaster quickcmd menu
        elif [[ $1 == 0 ]]; then
            return 0
        elif [[ $1 =~ ^[0-9]+$ ]]; then
            bashmaster quickcmd run "$1"
        else
            bashmaster quickcmd "$@"
        fi
    else
        printf 'bashmaster: quickcmd is not enabled\n' >&2
        return 1
    fi
}
