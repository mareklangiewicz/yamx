#!/bin/sh
# YAMX CLI (#21) over the shell library and add-ons beside this file, for
# dash, bash, native zsh and BusyBox ash:
#   sh yamx-cli.sh [--profile M|B] [--resolver raw|typed|PATH] [--sep C] [--rs C] validate|parse|generate|json FILE|-
# The same flags and records as yamx-cli.mjs and yamx-cli.lua. Records are
# `depth SEP kind SEP key SEP value RS`, in preorder, with the value last;
# RS is LF by default.
# - parse without a resolver prints raw `scalar` records; typed prints str,
#   int, bool and null records.
# - validate with a resolver also resolves every scalar.
# - generate reads records; json reads a document. Both require --resolver.
# A PATH (any value containing /) is an awk resolver file (see yamx.sh).
# Exit status: 0 success, 1 invalid data, 2 usage or I/O error.
LC_ALL=C
export LC_ALL

usage() {
  printf 'usage: sh yamx-cli.sh [--profile M|B] [--resolver raw|typed|PATH] [--sep C] [--rs C] validate|parse|generate|json FILE|-\n' >&2
  [ -z "$1" ] || printf '%s\n' "$1" >&2
  exit 2
}
# The library files sit beside this one, independent of the caller's cwd.
case $0 in */*) directory=${0%/*} ;; *) directory=. ;; esac
for library in yamx.sh yamx-json.sh; do
  if [ ! -f "$directory/$library" ] || [ ! -r "$directory/$library" ]; then
    printf 'E_IO: expected %s beside yamx-cli.sh\n' "$library" >&2
    exit 2
  fi
done
# Both are linted as files of their own; the path is known only at run time.
# shellcheck source=/dev/null
. "$directory/yamx.sh"
# shellcheck source=/dev/null
. "$directory/yamx-json.sh"

profile=B
resolver=
sep='|'
rs=$(printf '\nx')
rs=${rs%x}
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
operation=$1
file=$2
case $operation in validate|parse|generate|json) ;; *) usage '' ;; esac
case $profile in M|B) ;; *) usage "unknown profile: $profile" ;; esac
yamx__sep "$sep" || usage 'unsupported separator'
yamx__rs "$rs" || usage 'unsupported record terminator'
case $operation in generate|json) [ -n "$resolver" ] || usage "$operation requires --resolver" ;; esac
case $resolver in
  ''|raw|*/*) ;;
  typed) resolver=$directory/yamx-typed.awk ;;
  *) usage "unknown resolver: $resolver" ;;
esac
if [ "$operation" != json ]; then
  # No unquoted expansions: native zsh does not split words.
  if [ -n "$resolver" ]; then
    yamx_"$operation" --profile "$profile" --sep "$sep" --rs "$rs" --resolver "$resolver" "$file"
  else
    yamx_"$operation" --profile "$profile" --sep "$sep" --rs "$rs" "$file"
  fi
  exit
fi
# json: parse with the resolver, then export the records; stdout stays empty
# unless both succeed. The records are private, so they use TAB and \036,
# which no key and no value can hold: like the JS and Lua json, this never
# meets a transport limit (#22).
umask 077
workspace=$(yamx__workspace) || { printf 'E_IO: cannot create temporary directory\n' >&2; exit 2; }
trap 'rm -rf "$workspace"' 0
trap 'exit 2' HUP INT TERM PIPE
tab=$(printf '\t')
rs=$(printf '\036')
yamx_parse --profile "$profile" --sep "$tab" --rs "$rs" --resolver "$resolver" "$file" > "$workspace/records" || exit
yamx_json --sep "$tab" --rs "$rs" "$workspace/records"
