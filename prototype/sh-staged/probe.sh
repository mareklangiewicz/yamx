# PROTOTYPE, throwaway: checks sh-staged v2 itself. From the repo root:
#   dash prototype/sh-staged/probe.sh     (also bash, busybox ash, zsh)
# The v1 probe of the proposal as written is in commit 6dc4536.
# shellcheck shell=sh disable=SC2034,SC2154,SC2016,SC1087,SC1007
set -f
. ./prototype/sh-staged/sh-staged.sh
fails=0
check() { if [ "$2" = "$3" ]; then printf 'PASS %s\n' "$1"; else printf 'FAIL %s: want [%s] got [%s]\n' "$1" "$3" "$2"; fails=$((fails + 1)); fi; }

# Names: everything that reaches eval is checked first.
r=
for n in 'a;b' 1x '' 'x y' 'x$(id)' 'a-b'; do
  shc_set "$n" v 2> /dev/null && r="$r[$n]"
  shc_define "$n" ':' 2> /dev/null && r="$r[$n]"
  echo '* => :' | shc_matcher "$n" '$1' 2> /dev/null && r="$r[$n]"
done
check 'bad names rejected' "$r" ''

# Literals survive quoting and eval.
lf='
'
r=
for s in "it's" "''" '$(echo x)' '`x`' 'a\b' "$lf" '*?[' '"' ''; do
  shc_quote q "$s"
  eval "v=$q"
  [ "$v" = "$s" ] || r="$r[$s]"
done
check 'quote round-trip' "$r" ''

# The lint: no backslash outside quotes in a pattern; quoted ones are fine.
lint() { printf '%s => :\n' "$1" | shc_matcher t '$1' 2> /dev/null && echo ok || echo rejected; }
check 'lint *:[\ ]*' "$(lint '*:[\ ]*')" rejected
check 'lint \#*' "$(lint '\#*')" rejected
check "lint *\"'\"*" "$(lint "*\"'\"*")" ok
check "lint '\\'" "$(lint "'\\'")" ok
check 'lint [$class]*' "$(lint '[$cls]*')" ok
check 'missing =>' "$(printf 'abc\n' | shc_matcher t '$1' 2>&1)" 'sh-staged: t rule 1: expected PATTERN => ACTION: abc'

# Rules in order, variables in patterns expand when matching.
cls='A-Za-z_'
shc_matcher kind '$1' <<'RULES'
# comments and blank lines are skipped

''           => echo empty
'- '* | -    => echo item
[$cls]*:*    => echo key
*            => echo other
RULES
check 'order and classes' "$(kind ''; kind '- x'; kind -; kind 'a: 1'; kind '1: x'; kind '\x')" "empty
item
item
key
other
other"
check 'a:\b on musl-safe class' "$(kind 'a:\b')" key

# shc_show prints the table and the code.
check 'show' "$(shc_show kind | sed -n '1p;2p;/^kind()/p')" '# rules
# comments and blank lines are skipped
kind() {'

# Splicing: an argument scanner from a table, no extra primitive.
shc_rules args '$1' <<'RULES'
--verbose     => verbose=1
--name=*      => name=${1#*=}
--            => shift; break
-*            => echo "unknown option: $1" >&2; return 2
*             => break
RULES
shc_splice parse_args <<'CODE'
  while [ $# -gt 0 ]; do
  @rules
    shift
  done
  rest=$*
CODE
verbose= name= rest=
parse_args --verbose --name="it's x" -- a b
check 'argument scanner' "$verbose|$name|$rest" "1|it's x|a b"
check 'scanner rejects' "$(parse_args --bogus 2>&1; echo $?)" 'unknown option: --bogus
2'

check 'spliced show' "$(shc_show parse_args | sed -n '/^parse_args()/,$p' | sed -n '2p;4p')" '  while [ $# -gt 0 ]; do
      --verbose) verbose=1 ;;'
check 'table registry' "$shc_tables" 'kind args'

[ "$fails" -eq 0 ] && echo 'ALL PASS'
