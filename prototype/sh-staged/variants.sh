# PROTOTYPE: build the shell implementations the benchmarks and the suite
# compare, each a directory with yamx.sh, yamx-typed.sh, yamx-json.sh and
# yamx-cli.sh, so YAMX_DIR can point at it. From the repo root:
#
#   sh prototype/sh-staged/variants.sh OUTDIR [NAME...]
#
# src          main's src/ on this branch
# r3           this prototype at round 3 (commit d2e93c2; needs its history)
# r4           this prototype as it is
# r4-nofresh   r4, with every name a `local` declares set empty when an
#              operation starts, so no local is fresh (claims.sh, claim 3)
# r4-adaptive  r4, with main's adaptive duplicate buckets (coarse, then fine
#              past 32 keys) in place of round 3's always-fine ones
# r3-adaptive  r3, with the same buckets: r3-adaptive against r4-adaptive is
#              round 4's own cost, apart from the buckets
# shellcheck shell=sh
set -eu
here=prototype/sh-staged
[ -f "$here/variants.sh" ] || { echo 'run from the repo root' >&2; exit 2; }
[ "$#" -ge 1 ] || { echo 'usage: sh prototype/sh-staged/variants.sh OUTDIR [NAME...]' >&2; exit 2; }
out=$1
shift
[ "$#" -gt 0 ] || set -- src r3 r4 r4-nofresh r4-adaptive r3-adaptive
files='yamx.sh yamx-typed.sh yamx-json.sh yamx-cli.sh'

copy() { # copy DIR NAME: the four files of DIR into OUT/NAME
  mkdir -p "$out/$2"
  for f in $files; do cp "$1/$f" "$out/$2/$f"; done
}

# The names every `local` in yamx.sh and yamx-typed.sh of $1 declares.
locals() {
  cat "$1/yamx.sh" "$1/yamx-typed.sh" | sed -n 's/^[[:space:]]*local \([^;|&]*\).*/\1/p' |
    tr ' ' '\n' | sed 's/=.*//' | grep '^[A-Za-z_][A-Za-z0-9_]*$' | sort -u | tr '\n' ' '
}

# Function $2 of file $1, from its first line to the next line that is }.
function_of() {
  awk -v f="$2() {" '$0 == f { on = 1 } on { print } on && $0 == "}" { exit }' "$1"
}

for v do
  case $v in
    src) copy src src ;;
    r3)
      mkdir -p "$out/r3"
      for f in $files; do git show "d2e93c2:$here/src/$f" > "$out/r3/$f"; done ;;
    r4) copy "$here/src" r4 ;;
    r4-nofresh)
      copy "$here/src" r4-nofresh
      names=$(locals "$here/src")
      # The assignments go first in yamx__main's subshell body.
      assign=$(printf '%s' "$names" | sed 's/\([^ ]*\) */\1= /g')
      awk -v assign="  $assign" '{ print }
        $0 == "yamx__main() (" { print "  # variants.sh: no fresh locals."; print assign; done = 1 }
        END { if (!done) exit 1 }' "$here/src/yamx.sh" > "$out/r4-nofresh/yamx.sh"
      # The assignments must be code, not part of the comment.
      grep -A 1 '^  # variants.sh: no fresh locals.$' "$out/r4-nofresh/yamx.sh" | grep -q '^  [A-Za-z_][A-Za-z0-9_]*= ' || { echo 'r4-nofresh: assignments not inserted' >&2; exit 1; } ;;
    r3-adaptive | r4-adaptive)
      base=${v%-adaptive}
      sh "$0" "$out" "$base"
      [ "$base" = "$v" ] || cp -R "$out/$base" "$out/$v"
      {
        printf '\n# variants.sh: main'"'"'s duplicate buckets.\n'
        function_of src/yamx.sh yamx__dupcheck
        function_of src/yamx.sh yamx__close
      } >> "$out/$v/yamx.sh"
      grep -q '_n=1' "$out/$v/yamx.sh" || { echo "$v: no adaptive dupcheck found in src/yamx.sh" >&2; exit 1; } ;;
    *) printf 'unknown variant: %s\n' "$v" >&2; exit 2 ;;
  esac
done
