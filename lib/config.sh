# BashMaster whitelist config reader/writer. Pure Bash, Bash 3.2 compatible.
# Config files are data only: never sourced or eval'd; values are assigned
# with printf -v, so command substitutions in a file stay literal text.

# Indexed array (no associative arrays); BM_CONFIG_FILE is the path that
# bm_config_set rewrites, recorded by the last successful bm_config_load.
BM_CONFIG_KEYS=()
BM_CONFIG_FILE=""

# 0 = the key is registered (and therefore safe to use with printf -v).
bm_config_is_allowed() {
    local __bmc_k
    [[ -n ${1:-} ]] || return 1
    for __bmc_k in "${BM_CONFIG_KEYS[@]}"; do
        [[ $__bmc_k == "$1" ]] && return 0
    done
    return 1
}

# Append valid, not-yet-registered keys. Initialise each variable so that
# indirect reads work even when the suite runs with `set -u`.
bm_config_register_keys() {
    local __bmc_k __bmc_existing __bmc_dup
    for __bmc_k in "$@"; do
        [[ $__bmc_k =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
        __bmc_dup=0
        for __bmc_existing in "${BM_CONFIG_KEYS[@]}"; do
            if [[ $__bmc_existing == "$__bmc_k" ]]; then
                __bmc_dup=1
                break
            fi
        done
        (( __bmc_dup )) && continue
        BM_CONFIG_KEYS+=( "$__bmc_k" )
        if ! declare -p "$__bmc_k" >/dev/null 2>&1; then
            printf -v "$__bmc_k" '%s' ''
        fi
    done
}

bm_config_defaults() {
    printf -v BM_ENABLED_PLUGINS '%s' 'banner quickcmd autocomplete'
    printf -v BANNER_ART_FILE '%s' ''
    printf -v QUICKCMD_STARTUP_SHOW '%s' '0'
    printf -v AUTOCOMPLETE_GHOST '%s' '0'
}

# Read KEY=VALUE lines from <file>. Blank lines/comments and unknown keys are
# skipped; one matching pair of surrounding quotes is removed from the value.
bm_config_load() {
    local __bmc_file=${1:-} __bmc_line __bmc_key __bmc_value __bmc_first __bmc_last
    [[ -n $__bmc_file && -f $__bmc_file ]] || return 1
    [[ -L $__bmc_file ]] && return 1
    bm_assert_private_file "$__bmc_file" || return 1

    while IFS= read -r __bmc_line || [[ -n $__bmc_line ]]; do
        [[ -z $__bmc_line || $__bmc_line == \#* ]] && continue
        [[ $__bmc_line == *=* ]] || continue
        __bmc_key=${__bmc_line%%=*}
        __bmc_value=${__bmc_line#*=}
        bm_config_is_allowed "$__bmc_key" || continue

        if (( ${#__bmc_value} >= 2 )); then
            __bmc_first=${__bmc_value:0:1}
            __bmc_last=${__bmc_value: -1}
            if [[ ( $__bmc_first == '"' && $__bmc_last == '"' ) ||
                  ( $__bmc_first == "'" && $__bmc_last == "'" ) ]]; then
                __bmc_value=${__bmc_value:1:${#__bmc_value}-2}
            fi
        fi
        printf -v "$__bmc_key" '%s' "$__bmc_value"
    done < "$__bmc_file"

    BM_CONFIG_FILE=$__bmc_file
    return 0
}

bm_config_get() {
    local __bmc_key=${1:-}
    bm_config_is_allowed "$__bmc_key" || return 1
    printf '%s\n' "${!__bmc_key}"
}

# Update one key, then rewrite the whole file in registration order as
# KEY="value" lines via the atomic bm_write_file primitive.
bm_config_set() {
    local __bmc_key=${1:-} __bmc_value=${2:-} __bmc_k __bmc_v __bmc_out=''
    local __bmc_line __bmc_uk
    local __bmc_lock __bmc_status=0
    bm_config_is_allowed "$__bmc_key" || return 1
    [[ $__bmc_value != *$'\n'* ]] || return 1
    if [[ -z $BM_CONFIG_FILE ]]; then
        printf 'bashmaster: no config file loaded; cannot set %s\n' "$__bmc_key" >&2
        return 1
    fi

    # Read-modify-write under the shared lock: re-read the file so another
    # writer's values are preserved, then apply this update and rewrite it.
    __bmc_lock="$BM_CONFIG_FILE.lock"
    bm_lock_acquire "$__bmc_lock" || {
        printf 'bashmaster: cannot lock config: %s\n' "$BM_CONFIG_FILE" >&2
        return 1
    }
    bm_config_load "$BM_CONFIG_FILE" || __bmc_status=1
    if (( __bmc_status == 0 )); then
        printf -v "$__bmc_key" '%s' "$__bmc_value"
        for __bmc_k in "${BM_CONFIG_KEYS[@]}"; do
            __bmc_v=${!__bmc_k}
            __bmc_out+="${__bmc_k}=\"${__bmc_v}\""$'\n'
        done
        # Keys registered by a plugin that is now disabled must not be lost.
        while IFS= read -r __bmc_line || [[ -n $__bmc_line ]]; do
            [[ $__bmc_line == *=* ]] || continue
            __bmc_uk=${__bmc_line%%=*}
            bm_config_is_allowed "$__bmc_uk" && continue
            __bmc_out+="$__bmc_line"$'\n'
        done < "$BM_CONFIG_FILE"
        printf '%s' "$__bmc_out" | bm_write_file "$BM_CONFIG_FILE" || __bmc_status=1
    fi
    bm_lock_release "$__bmc_lock"
    return "$__bmc_status"
}
