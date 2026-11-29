#!/bin/sh
# PROTOTYPE, throwaway (branch prototype/pure-shell-core): the CLI over the
# pure-shell core in prototype/yamx.sh, so the shared ShellSpec suite can run
# against it (YAMX_DIR=prototype YAMX_PROFILE=B). B only; validate and parse
# only. Standard input is staged with cat and rm, which only this CLI uses.
#   sh prototype/yamx-cli.sh [--profile B] [--resolver raw|typed] [--sep C] [--rs C] validate|parse FILE|-
usage() {
  printf 'usage: sh yamx-cli.sh [--profile B] [--resolver raw|typed] [--sep C] [--rs C] validate|parse FILE|-\n' >&2
  [ -z "$1" ] || printf '%s\n' "$1" >&2
  exit 2
}
case $0 in */*) directory=${0%/*} ;; *) directory=. ;; esac
# shellcheck source=/dev/null
. "$directory/yamx.sh"

profile=B resolver=raw sep='|' rs='
'
while [ "$#" -gt 2 ]; do
  case $1 in
    --profile) profile=$2 ;;
    --resolver) resolver=$2 ;;
    --sep) sep=$2 ;;
    --rs) rs=$2 ;;
    *) break ;;
  esac
  shift 2
done
[ "$#" -eq 2 ] || usage ''
operation=$1 file=$2
case $operation in validate | parse) ;; generate | json) usage "$operation: not in the prototype" ;; *) usage '' ;; esac
case $profile in B) ;; M) usage 'M: not in the prototype' ;; *) usage "unknown profile: $profile" ;; esac
case $resolver in raw | typed) ;; *) usage "unknown resolver: $resolver" ;; esac
tab=$(printf '\t')
case $sep in
  "$tab") ;;
  ? ) case $sep in [!\ A-Za-z0-9_\$./-]) case $sep in [[:print:]]) ;; *) usage 'unsupported separator' ;; esac ;; *) usage 'unsupported separator' ;; esac ;;
  *) usage 'unsupported separator' ;;
esac
case $rs in
  ?) case $rs in "$tab" | "$(printf '\r')") usage 'unsupported record terminator' ;; esac
     case $rs in "$(printf '\177')") usage 'unsupported record terminator' ;; [[:cntrl:]]) ;; *) usage 'unsupported record terminator' ;; esac ;;
  *) [ "$rs" = '
' ] || usage 'unsupported record terminator' ;;
esac
[ -n "$rs" ] || rs='
'
lf='
'
if [ "$file" = - ]; then
  staged=${TMPDIR:-/tmp}/yamx-prototype.$$
  cat > "$staged" || exit 2
  trap 'rm -f "$staged"' 0
  file=$staged
elif [ ! -f "$file" ] || [ ! -r "$file" ]; then
  printf 'E_IO: expected a readable regular file or -\n' >&2
  exit 2
fi

record() {
  printf '%s%s%s%s%s%s%s%s' "$1" "$sep" "$2" "$sep" "$3" "$sep" "$5" "$rs" 2>/dev/null ||
    { printf 'E_IO: cannot write output\n' >&2; exit 2; }
}
# Pass 1's check hook: what the record format cannot carry is E_RECORD.
record_check() {
  case $3 in *"$sep"*) yamx_code=E_RECORD yamx_message='a key holds the --sep byte; choose another --sep'; return 1 ;; esac
  if [ "$rs" = "$lf" ]; then
    case $5 in *"$lf"*) yamx_code=E_RECORD yamx_message='a value holds LF; choose another --rs'; return 1 ;; esac
  fi
}
if [ "$operation" = validate ]; then
  yamx_validate --resolver "$resolver" "$file"
else
  yamx_each --resolver "$resolver" --check record_check "$file" record
fi
