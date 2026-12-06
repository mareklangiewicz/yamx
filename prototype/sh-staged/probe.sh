# PROTOTYPE, throwaway: tests the docs/gemini-ideas.md proposal against the
# current shell core. Run from the repo root, once per shell:
#   dash prototype/sh-staged/probe.sh      (also bash, busybox ash)
#   zsh -c 'emulate sh; . prototype/sh-staged/probe.sh'
# Prints PASS/FAIL lines, then timings in milliseconds (N iterations).
# shellcheck shell=sh disable=SC2034,SC2154,SC3043
[ -z "${ZSH_VERSION-}" ] || emulate sh
set -f
LC_ALL=C
. ./src/yamx.sh
. ./src/yamx-typed.sh
. ./prototype/sh-staged/sh-staged.sh
N=${N:-20000}
now() { "${DATE:-date}" +%s%N; }
ok() { printf 'PASS %s\n' "$1"; }
no() { printf 'FAIL %s: %s\n' "$1" "$2"; }

# 1. The eval trust boundary rejects bad names.
for name in 'a;b' '1x' '' 'x y' 'x$(id)'; do
  if shc_set "$name" v 2> /dev/null; then no ident "shc_set took [$name]"; fi
  if shc_compile_matcher "$name" '$1' '* => :' 2> /dev/null; then no ident "matcher took [$name]"; fi
done
ok 'ident rejection'

# 2. shc_quote round-trips arbitrary literals through eval.
lf='
'
bad=
for s in "it's" "''" "a'b'c" '$(echo x)' '`x`' 'a\b' "$lf" '*?[' '"' ''; do
  shc_quote q "$s"
  eval "r=$q"
  [ "$r" = "$s" ] || bad="$bad [$s]->[$r]"
done
if [ -z "$bad" ]; then ok 'quote round-trip'; else no 'quote round-trip' "$bad"; fi

# 3. The 4.1 indentation matcher (two spaces, 32 levels), as proposed.
t0=$(now)
yamx_compile_profile() {
  _yp_prof=$1; _yp_step=$2; _yp_max=$3
  case $_yp_prof in M|B) ;; *) return 1 ;; esac
  case $_yp_step in ''|*[!0-9]*|0) return 1 ;; esac
  case $_yp_max  in ''|*[!0-9]*|0) return 1 ;; esac
  shc_repeat _yp_unit ' ' "$_yp_step"
  shc_repeat _yp_pad  "$_yp_unit" "$_yp_max"
  set --
  _yp_d=$_yp_max
  while [ "$_yp_d" -gt 0 ]; do
    shc_quote _yp_qpad "$_yp_pad"
    set -- "$@" "$_yp_qpad* => _yamx_ind=$_yp_d; _yamx_rest=\${1#$_yp_qpad}"
    _yp_pad=${_yp_pad%"$_yp_unit"}
    _yp_d=$((_yp_d - 1))
  done
  set -- "$@" \
    "' '* => return 1" \
    "*    => _yamx_ind=0; _yamx_rest=\$1"
  shc_compile_matcher _yamx_strip_indent '$1' "$@"
  if [ "$_yp_prof" = "M" ]; then
    shc_compile_matcher _yamx_dispatch '$_yamx_rest' \
      '*:[\ ]\"*\" => _yamx_on_kv 0 "${_yamx_rest%%: *}" "${_yamx_rest#*: }"' \
      '*           => return 1'
  else
    shc_compile_matcher _yamx_dispatch '$_yamx_rest' \
      '""|\#*     => return 0' \
      '-\ *       => _yamx_on_seq "$_yamx_ind" "${_yamx_rest#- }"' \
      '*:|*:[\ ]* => _yamx_on_kv  "$_yamx_ind" "${_yamx_rest%%:*}" "${_yamx_rest#*:}"' \
      '*          => return 1'
  fi
}
yamx_compile_profile B 2 32
t1=$(now)
printf 'TIME compile-profile %s ms\n' $(((t1 - t0) / 1000000))
_yamx_on_kv() { got="kv $1 [$2] [$3]"; }
_yamx_on_seq() { got="seq $1 [$2]"; }
# line | expected (reject = the line is outside YAM(B))
bad=
while IFS='|' read -r line want; do
  got=
  if _yamx_strip_indent "$line"; then
    _yamx_dispatch || got=reject
    [ -n "$got" ] || got=skip
  else
    got=reject
  fi
  [ "$got" = "$want" ] || bad="$bad${lf}    [$line] want [$want] got [$got]"
done <<'EOF'
a: 1|kv 0 [a] [ 1]
  a: 1|kv 1 [a] [ 1]
 a: 1|reject
   a: 1|reject
     - x|reject
- x|seq 0 [x]
a:\b|reject
a:b|reject
#c|skip
EOF
if [ -z "$bad" ]; then ok 'indent+dispatch'; else no 'indent+dispatch' "$bad"; fi

# 4. The 4.2 compiled typed resolver against the real yamx_typed_from_scalar.
_yamx_unescape_dq() { _yamx_val=$1; }
shc_compile_matcher yamx_resolve_typed '$1' \
  "''                    => return 1" \
  "null                  => _yamx_type=null; _yamx_val=null" \
  "true|false            => _yamx_type=bool; _yamx_val=\$1" \
  "0[0-9]*|+[0-9]*|~     => return 1" \
  "yes|Yes|YES|no|No|NO  => return 1" \
  "on|On|ON|off|Off|OFF  => return 1" \
  "True|TRUE|False|FALSE => return 1" \
  "\"*\"                 => _yamx_type=str; _yamx_unescape_dq \"\$1\"" \
  "*[!0-9-]*             => _yamx_type=str; _yamx_val=\$1" \
  "?-*-*                 => return 1" \
  "*                     => _yamx_type=int; _yamx_val=\$1"
bad=
for s in null true false 0 -0 12 -5 007 +3 '~' yes y n NULL nUll yEs 1.5 abc _x /p \
  2024-01-01 '"q"' 9007199254740992 12a a-b - -- 1-2 -abc key.x 'a b' '.x' '$x'; do
  if yamx_typed_from_scalar "$s"; then real=$yamx_kind; else real=reject; fi
  yamx_kind=scalar yamx_code=
  if yamx_resolve_typed "$s"; then prop=$_yamx_type; else prop=reject; fi
  [ "$real" = "$prop" ] || bad="$bad [$s] real=$real proposed=$prop;"
done
if [ -z "$bad" ]; then ok 'typed resolver'; else no 'typed resolver' "$bad"; fi

# 5. Speed: depth by compiled matcher versus the core's arithmetic.
i=0 t0=$(now)
while [ "$i" -lt "$N" ]; do
  case $((i % 4)) in 0) l='a: 1' ;; 1) l='  a: 1' ;; 2) l='    a: 1' ;; 3) l='      - x' ;; esac
  _yamx_strip_indent "$l"
  i=$((i + 1))
done
t1=$(now)
i=0
while [ "$i" -lt "$N" ]; do
  case $((i % 4)) in 0) l='a: 1' ;; 1) l='  a: 1' ;; 2) l='    a: 1' ;; 3) l='      - x' ;; esac
  ind=${l%%[! ]*}
  ilen=${#ind}
  [ $((ilen % 2)) -eq 0 ] || exit 9
  d=$((ilen / 2)) rest=${l#"$ind"}
  i=$((i + 1))
done
t2=$(now)
printf 'TIME depth matcher=%s arithmetic=%s ms\n' $(((t1 - t0) / 1000000)) $(((t2 - t1) / 1000000))

# 6. Speed: the open-collection stack in $@ versus per-depth variables.
stack_args() {
  set --
  i=0
  while [ "$i" -lt "$N" ]; do
    d=$((i % 8 + 1))
    while [ "$#" -gt 0 ] && [ "${1%%:*}" -ge "$d" ]; do shift; done
    set -- "$d:map" "$@"
    k=${1#*:}
    i=$((i + 1))
  done
}
stack_vars() {
  i=0
  while [ "$i" -lt "$N" ]; do
    d=$((i % 8 + 1))
    eval "T_$d=map"
    eval "k=\$T_$d"
    i=$((i + 1))
  done
}
t0=$(now); stack_args; t1=$(now); stack_vars; t2=$(now)
printf 'TIME stack args=%s vars=%s ms\n' $(((t1 - t0) / 1000000)) $(((t2 - t1) / 1000000))
