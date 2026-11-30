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
# A PATH (any value containing /) is a shell file defining the functions
# from_scalar and to_scalar (see yamx.sh).
# Exit status: 0 success, 1 invalid data, 2 usage or I/O error.
LC_ALL=C
export LC_ALL

usage() {
  printf 'usage: sh yamx-cli.sh [--profile M|B] [--resolver raw|typed|PATH] [--sep C] [--rs C] validate|parse|generate|json FILE|-\n' >&2
  [ -z "$1" ] || printf '%s\n' "$1" >&2
  exit 2
}
io_error() {
  printf 'E_IO: %s\n' "$1" >&2
  exit 2
}
# The library files sit beside this one, independent of the caller's cwd.
case $0 in */*) directory=${0%/*} ;; *) directory=. ;; esac
for library in yamx.sh yamx-typed.sh yamx-json.sh; do
  if [ ! -f "$directory/$library" ] || [ ! -r "$directory/$library" ]; then
    io_error "expected $library beside yamx-cli.sh"
  fi
done
# Each is linted as a file of its own; the path is known only at run time.
# shellcheck source=/dev/null
. "$directory/yamx.sh"
# shellcheck source=/dev/null
. "$directory/yamx-typed.sh"
# shellcheck source=/dev/null
. "$directory/yamx-json.sh"

profile=B
resolver=
sep='|'
rs='
' # LF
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
  ''|raw|typed) ;;
  */*)
    if [ ! -f "$resolver" ] || [ ! -r "$resolver" ]; then io_error 'expected a readable resolver file'; fi
    # A file that cannot even be sourced would end this shell; try it in a
    # subshell first.
    case $resolver in /*) ;; *) resolver=./$resolver ;; esac
    # shellcheck source=/dev/null
    (. "$resolver") > /dev/null 2>&1 || io_error 'cannot load the resolver file'
    # shellcheck source=/dev/null
    . "$resolver"
    if ! command -v from_scalar > /dev/null 2>&1 || ! command -v to_scalar > /dev/null 2>&1; then
      io_error 'the resolver file must define from_scalar and to_scalar'
    fi
    # The file's hooks under a resolver NAME.
    yamx_cli_from_scalar() { from_scalar "$@"; }
    yamx_cli_to_scalar() { to_scalar "$@"; }
    resolver=yamx_cli ;;
  *) usage "unknown resolver: $resolver" ;;
esac
if [ "$operation" = json ]; then
  yamx__json_document --profile "$profile" --resolver "$resolver" "$file"
elif [ -n "$resolver" ]; then
  # No unquoted expansions: native zsh does not split words.
  yamx_"$operation" --profile "$profile" --sep "$sep" --rs "$rs" --resolver "$resolver" "$file"
else
  yamx_"$operation" --profile "$profile" --sep "$sep" --rs "$rs" "$file"
fi
