# PROTOTYPE, throwaway: docs/gemini-ideas.md section 3.2, kept as proposed
# so probe.sh tests the proposal itself, not a repaired version.
# shellcheck shell=sh

shc_set() {
  case $1 in ''|[!a-zA-Z_]*|*[!a-zA-Z0-9_]*) return 1 ;; esac
  eval "$1=\$2"
}

shc_quote() {
  _sq_out=$1; _sq_s=$2; _sq_res=''
  while :; do
    case $_sq_s in
      *\'*)
        _sq_res="$_sq_res${_sq_s%%\'*}'\\''"
        _sq_s=${_sq_s#*\'}
        ;;
      *)
        _sq_res="'$_sq_res$_sq_s'"
        break
        ;;
    esac
  done
  shc_set "$_sq_out" "$_sq_res"
}

shc_repeat() {
  _sr_out=$1; _sr_unit=$2; _sr_n=$3; _sr_acc=''; _sr_i=0
  while [ "$_sr_i" -lt "$_sr_n" ]; do
    _sr_acc="$_sr_acc$_sr_unit"
    _sr_i=$((_sr_i + 1))
  done
  shc_set "$_sr_out" "$_sr_acc"
}

shc_compile_matcher() {
  case $1 in ''|[!a-zA-Z_]*|*[!a-zA-Z0-9_]*) return 1 ;; esac
  _sm_fn=$1; _sm_subj=$2; shift 2
  _sm_arms=''
  for _sm_rule in "$@"; do
    _sm_pat=${_sm_rule%% => *}
    _sm_act=${_sm_rule#* => }
    _sm_arms="$_sm_arms
      $_sm_pat) $_sm_act ;;"
  done
  eval "$_sm_fn() {
    case $_sm_subj in $_sm_arms
    esac
  }"
}

shc_compile_scanner() {
  case $1 in ''|[!a-zA-Z_]*|*[!a-zA-Z0-9_]*) return 1 ;; esac
  _ss_fn=$1; shift
  _ss_arms=''
  for _ss_rule in "$@"; do
    _ss_pat=${_ss_rule%% => *}
    _ss_act=${_ss_rule#* => }
    _ss_arms="$_ss_arms
        $_ss_pat) $_ss_act ;;"
  done
  eval "$_ss_fn() {
    while [ \$# -gt 0 ]; do
      case \$1 in $_ss_arms
      esac
      shift
    done
  }"
}
