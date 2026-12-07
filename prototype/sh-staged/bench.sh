# PROTOTYPE: benchmark the implementations variants.sh builds, in one shell,
# and check that they agree. From the repo root:
#
#   sh prototype/sh-staged/bench.sh OUTDIR SHELL [CATALOG]
#
# SHELL runs the implementations (dash, bash, zsh, 'busybox ash'). CATALOG
# is AM's catalog/apps.yaml; without it those workloads are skipped. Every
# workload is a typed validate of one file, run REPS times (default 2) for
# every implementation in turn; the fastest run counts. Workloads:
#   catalog           AM's catalog (1.77 MB, 48,130 lines)
#   numkeys           16,000 numbered keys in one mapping
#   diverse           8,000 keys that vary as the catalog's do
#   backslash, escquote, trailing, nescape
#                     200 lines near the 1,024-byte cap
#   startup           20 runs on a one-line file
# and, once, catalog-parse: parse output of every implementation, which
# must be byte-identical to src's (PARSE=0 skips it).
# Writes OUTDIR/results.tsv (workload, shell, implementation, rep, ms,
# status) and OUTDIR/summary.md. Exit 1 if a run fails or outputs differ.
# IMPLS (default: src r3 r4 r4-nofresh r4-adaptive r3-adaptive) and
# WORKLOADS narrow it.
# shellcheck shell=sh disable=SC2016,SC2154
# SC2016: workload lines are code for eval; SC2154: now and timing_source
# come from timing.sh.
set -f
here=prototype/sh-staged
[ -f "$here/bench.sh" ] || { echo 'run from the repo root' >&2; exit 2; }
[ "$#" -ge 2 ] || { echo 'usage: sh prototype/sh-staged/bench.sh OUTDIR SHELL [CATALOG]' >&2; exit 2; }
# shellcheck source=/dev/null # timing.sh is checked on its own
. "./$here/timing.sh"
out=$1 sh=$2 catalog=${3-}
REPS=${REPS:-2} PARSE=${PARSE:-1}
IMPLS=${IMPLS:-src r3 r4 r4-nofresh r4-adaptive r3-adaptive}
WORKLOADS=${WORKLOADS:-catalog numkeys diverse backslash escquote trailing nescape startup}
mkdir -p "$out/data" || exit 2
# shellcheck disable=SC2086 # IMPLS is a list
sh "$here/variants.sh" "$out/impl" $IMPLS || exit 2
data=$out/data failed=0

# Workloads, written once.
gen() { # gen NAME LINES CODE: CODE prints one line for each $i
  i=0
  while [ "$i" -lt "$2" ]; do eval "$3"; i=$((i + 1)); done > "$data/$1.yaml"
}
run=$(printf '%480s' '')
# shellcheck disable=SC2034 # used by the gen code below, through eval
bs=$(printf '%s' "$run" | sed 's/ /\\\\/g') eq=$(printf '%s' "$run" | sed 's/ /\\"/g') nl=$(printf '%s' "$run" | sed 's/ /\\n/g')
gen numkeys 16000 'printf "key_%s: x\n" $((i + 1))'
# 8,000 keys that vary as the catalog's do (first letter, length, ending).
awk 'BEGIN {
  srand(7); a = "abcdefghijklmnopqrstuvwxyz0123456789-"
  for (i = 0; i < 8000; i++) {
    len = 4 + int(rand() * 16); k = substr(a, 1 + int(rand() * 26), 1)
    for (j = 1; j < len; j++) k = k substr(a, 1 + int(rand() * 37), 1)
    if (k in seen) { i--; continue }
    seen[k] = 1; printf "%s: x\n", k
  } }' > "$data/diverse.yaml"
gen backslash 200 'printf "k%s: \"%s\"\n" $i "$bs"'
gen escquote 200 'printf "k%s: \"%s\"\n" $i "$eq"'
gen nescape 200 'printf "k%s: \"%s\"\n" $i "$nl"'
gen trailing 200 'printf "k%s: x%990s\n" $i ""'
printf 'a: x\n' > "$data/one.yaml"
[ -z "$catalog" ] || cp "$catalog" "$data/catalog.yaml" || exit 2

: > "$out/results.tsv"
# shellcheck disable=SC2086 # sh may be two words ('busybox ash')
validate() { # validate IMPL FILE [TIMES]
  d=$out/impl/$1 n=0
  while [ "$n" -lt "${3:-1}" ]; do
    $sh -c ". $d/yamx.sh; . $d/yamx-typed.sh; yamx_validate --resolver typed $2" 2> "$out/err" || return 1
    n=$((n + 1))
  done
}
for w in $WORKLOADS; do
  case $w in catalog) [ -n "$catalog" ] || continue ;; esac
  file=$data/$w.yaml times=1
  [ "$w" != startup ] || file=$data/one.yaml times=20
  r=1
  while [ "$r" -le "$REPS" ]; do
    for impl in $IMPLS; do
      now_ms
      s=$now
      if validate "$impl" "$file" "$times"; then st=0; else st=1 failed=1; printf 'FAILED %s %s: %s\n' "$w" "$impl" "$(head -n 1 "$out/err")" >&2; fi
      now_ms
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$w" "$sh" "$impl" "$r" $((now - s)) "$st" | tee -a "$out/results.tsv"
    done
    r=$((r + 1))
  done
done

# Parse output must not depend on the implementation.
if [ -n "$catalog" ] && [ "$PARSE" = 1 ]; then
  for impl in $IMPLS; do
    d=$out/impl/$impl
    now_ms
    s=$now
    # shellcheck disable=SC2086
    if $sh -c ". $d/yamx.sh; . $d/yamx-typed.sh; yamx_parse --resolver typed $data/catalog.yaml" > "$out/parse-$impl.txt" 2> "$out/err"; then st=0; else st=1 failed=1; fi
    now_ms
    printf 'catalog-parse\t%s\t%s\t1\t%s\t%s\n' "$sh" "$impl" $((now - s)) "$st" | tee -a "$out/results.tsv"
  done
  first=
  for impl in $IMPLS; do
    if [ -z "$first" ]; then first=$impl; continue; fi
    cmp -s "$out/parse-$first.txt" "$out/parse-$impl.txt" ||
      { printf 'DIFFERS: catalog parse of %s and %s\n' "$first" "$impl" >&2; failed=1; }
  done
  rm -f "$out"/parse-*.txt
fi

# The fastest run of each workload and implementation, as a table.
{
  printf '### %s (timing: %s)\n\n| workload |' "$sh" "$timing_source"
  for impl in $IMPLS; do printf ' %s |' "$impl"; done
  printf '\n|---|'
  for impl in $IMPLS; do printf -- '---|'; done
  printf '\n'
  awk -F '\t' -v impls="$IMPLS" '
    { k = $1 SUBSEP $3; if (!(k in m) || $5 < m[k]) m[k] = $5; if ($6 != 0) bad[k] = 1
      if (!($1 in seen)) { seen[$1] = 1; order[++n] = $1 } }
    END { c = split(impls, im, " ")
      for (i = 1; i <= n; i++) { w = order[i]; printf "| %s |", w
        for (j = 1; j <= c; j++) { k = w SUBSEP im[j]; printf " %s |", (k in m) ? sprintf("%.2f s%s", m[k] / 1000, (k in bad) ? " FAILED" : "") : "" }
        printf "\n" } }' "$out/results.tsv"
} > "$out/summary.md"
cat "$out/summary.md"
[ "$failed" -eq 0 ]
