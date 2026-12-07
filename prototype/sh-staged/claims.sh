# PROTOTYPE: executable claims about shell costs that sh-staged and the yamx
# shell core rely on, measured rather than remembered. From the repo root:
#
#   sh prototype/sh-staged/claims.sh [SHELL...]     # default: dash bash zsh 'busybox ash'
#
# Each claim runs its variants alternately, REPS times (default 3), keeps
# the fastest run of each and checks a ratio against a threshold written in
# the claim. It prints PASS, FAIL or UNSTABLE (the runs of one variant
# disagree by more than SPREAD percent, default 25: a loaded machine; run
# again when idle). Exit status 1 if any claim fails, else 3 if any was
# unstable, else 0. A claim that starts
# failing after a shell update is the point: the README's numbers no longer
# hold. Run it on an idle machine, alone; it takes a few minutes.
#
# CLAIMS (default '1 2 3 4 5') picks claims by number.
# Times with date +%N, or /proc/uptime where date lacks it (timing.sh).
# shellcheck shell=sh disable=SC2016,SC2154,SC2034
# SC2154, SC2034: measure and verdict pass variables by name through eval.
set -f
here=prototype/sh-staged
[ -f "$here/claims.sh" ] || { echo 'run from the repo root' >&2; exit 2; }
# shellcheck source=/dev/null # timing.sh is checked on its own
. ./$here/timing.sh
REPS=${REPS:-3} SPREAD=${SPREAD:-25} CLAIMS=${CLAIMS:-1 2 3 4 5}
work=${TMPDIR:-/tmp}/sh-staged-claims.$$
mkdir "$work" || exit 2
trap 'rm -rf "${work:?}"' EXIT
trap 'exit 2' HUP INT TERM
src=$PWD/$here/src
fails=0 unstable=0

# measure SHELL NAME CODE [NAME CODE...]: run each CODE with SHELL -c,
# alternating, REPS times; sets ms_NAME (fastest, in ms) and ok_NAME
# (empty when its runs spread more than SPREAD percent, or 20 ms).
measure() {
  sh_=$1
  shift
  r=0
  while [ "$r" -lt "$REPS" ]; do
    i=1
    while [ "$i" -lt "$#" ]; do
      eval "n=\${$i} c=\${$((i + 1))}"
      now_ms
      s=$now
      # shellcheck disable=SC2086 # 'busybox ash' is two words
      $sh_ -c "$c" > /dev/null 2> "$work/err" || printf 'ERROR    %s %s: %s\n' "$sh_" "$n" "$(head -n 1 "$work/err")"
      now_ms
      t=$((now - s))
      eval "lo=\${lo_$n-} hi=\${hi_$n-}"
      [ -n "$lo" ] && [ "$lo" -le "$t" ] || lo=$t
      [ -n "$hi" ] && [ "$hi" -ge "$t" ] || hi=$t
      eval "lo_$n=\$lo hi_$n=\$hi"
      i=$((i + 2))
    done
    r=$((r + 1))
  done
  i=1
  while [ "$i" -lt "$#" ]; do
    eval "n=\${$i}"
    eval "lo=\$lo_$n hi=\$hi_$n; unset lo_$n hi_$n"
    [ "$lo" -gt 0 ] || lo=1
    # Runs this short jitter by milliseconds: allow 20 ms at least.
    slack=$((lo * SPREAD / 100))
    [ "$slack" -ge 20 ] || slack=20
    ok=1
    [ $((hi - lo)) -le "$slack" ] || ok=
    eval "ms_$n=\$lo ok_$n=\$ok"
    i=$((i + 2))
  done
}

# verdict CLAIM SHELL A B OP PERCENT: checks 100 * ms_A / ms_B OP PERCENT;
# UNSTABLE when A's or B's runs spread.
verdict() {
  eval "a=\$ms_$3 b=\$ms_$4 oka=\$ok_$3 okb=\$ok_$4"
  ratio=$((a * 100 / b))
  if [ -z "$oka" ] || [ -z "$okb" ]; then v=UNSTABLE unstable=$((unstable + 1))
  elif holds "$ratio" "$5" "$6"; then v=PASS
  else v=FAIL fails=$((fails + 1)); fi
  printf '%-8s %-11s %-40s %s/%s = %d%% (want %s %d; %d ms, %d ms)\n' \
    "$v" "$2" "$1" "$3" "$4" "$ratio" "$5" "$6" "$a" "$b"
}

# net NAME BASE: subtract BASE's time from NAME's (both measured together),
# for a variant that pays a setup cost the claim is not about.
net() {
  eval "ms_$1=\$((ms_$1 - ms_$2)) ok_$1=\${ok_$1:+\$ok_$2}"
  eval "[ \"\$ms_$1\" -gt 0 ] || ms_$1=1"
}

holds() {
  case $2 in
    -lt) [ "$1" -lt "$3" ] ;;
    -le) [ "$1" -le "$3" ] ;;
    -gt) [ "$1" -gt "$3" ] ;;
  esac
}

# Fixtures, as files; each variant sources some of them (use).
fixture() { cat > "$work/$1.sh"; }
fixture table <<'END'
shc_matcher t '$1' <<'RULES'
'"'*          => r=quoted
[0-9]*        => r=number
true | false  => r=bool
*:*           => r=key
*             => r=other
RULES
END
fixture hand <<'END'
t() { case $1 in '"'*) r=quoted ;; [0-9]*) r=number ;; true | false) r=bool ;; *:*) r=key ;; *) r=other ;; esac; }
END
fixture classify <<'END'
i=0; while [ $i -lt 60000 ]; do t "a: $i"; t 12; t '"x'; t true; t word; i=$((i + 1)); done
END
fixture checked <<'END'
X() { shc_set v_3 "$1"; }; Y() { shc_get w v_3; }
END
fixture bare <<'END'
s() { eval "$1=\$2"; }; g() { eval "$1=\${$2-}"; }
X() { s v_3 "$1"; }; Y() { g w v_3; }
END
fixture inline <<'END'
X() { eval "v_3=\$1"; }; Y() { eval "w=\${v_3-}"; }
END
fixture setget <<'END'
i=0; while [ $i -lt 30000 ]; do X $i; Y; i=$((i + 1)); done
END
fixture fill <<'END'
i=0; while [ $i -lt 20000 ]; do eval "filler_$i=x"; i=$((i + 1)); done
END
fixture predeclare <<'END'
a= b= c= d= e= f= g= h=
END
fixture handler <<'END'
h() { local a b c d e f g h; a=$1; }
i=0; while [ $i -lt 10000 ]; do h x; i=$((i + 1)); done
END
fixture nocheck <<'END'
shc_set() { eval "$1=\$2"; }; shc_get() { eval "$1=\${$2-}"; }
END
# A document shaped like AM's catalog: one mapping of 4,000 quoted keys,
# each holding two quoted fields. The keys vary in first letter, length
# and ending, as the catalog's do: keys alike (app-1, app-2...) fill few
# duplicate buckets and hide claim 5. Fixed seed, so every run is alike.
awk 'BEGIN {
  srand(7); a = "abcdefghijklmnopqrstuvwxyz0123456789-"; print "root:"
  for (i = 0; i < 4000; i++) {
    len = 4 + int(rand() * 16); k = substr(a, 1 + int(rand() * 26), 1)
    for (j = 1; j < len; j++) k = k substr(a, 1 + int(rand() * 37), 1)
    if (k in seen) { i--; continue }
    seen[k] = 1
    printf "  \"%s\":\n    sha256: \"60db27105418979658e7ffb3583ecebc8abea799f9836341371ed29b919d2bbd\"\n    observed_at: \"2026-12-05T18:51:15Z\"\n", k
  } }' > "$work/doc.yaml"
printf 'yamx_validate --resolver typed %s\n' "$work/doc.yaml" | fixture validate
# Every name that a `local` in the core or the typed resolver declares,
# set empty, so that no local is fresh.
cat "$src/yamx.sh" "$src/yamx-typed.sh" | sed -n 's/^[[:space:]]*local \([^;|&]*\).*/\1/p' |
  tr ' ' '\n' | sed 's/=.*//' | grep '^[A-Za-z_][A-Za-z0-9_]*$' | sort -u | sed 's/$/=/' | fixture nofresh

# main's adaptive duplicate buckets (coarse, then fine past 32 keys), to
# source over the core in place of its always-fine ones.
for f in yamx__dupcheck yamx__close; do
  awk -v f="$f() {" '$0 == f { on = 1 } on { print } on && $0 == "}" { exit }' src/yamx.sh
done | fixture adaptive
grep -q '_n=1' "$work/adaptive.sh" || { echo 'claims.sh: no adaptive dupcheck in src/yamx.sh' >&2; exit 2; }

# use FIXTURE...: code that sources them in order, in u.
use() { u=; for f do u="$u . $work/$f.sh;"; done; }
lib=". $PWD/$here/sh-staged.sh;"
core=". $src/yamx.sh; . $src/yamx-typed.sh;"

picked() { case " $CLAIMS " in *" $1 "*) ;; *) return 1 ;; esac; }

claims() {
  sh=$1 fam=$1
  case $1 in ash | *' ash') fam=ash ;; esac

  # 1. A compiled rule table runs as fast as the same case written by hand:
  #    shc_matcher only writes that case.
  if picked 1; then
    use table classify; t1=$u
    use hand classify
    measure "$sh" table "$lib $t1" hand "$lib $u"
    verdict 'table costs what a hand case does' "$sh" table hand -le 120
  fi

  # 2. shc_set/shc_get cost a function call each, and their name check
  #    costs less than that call; in Bash and zsh the call costs more than the eval
  #    it wraps. (Claim 3 shows why a micro-benchmark like this one can
  #    understate a real program.)
  if picked 2; then
    use checked setget; c2=$u
    use bare setget; b2=$u
    use inline setget
    measure "$sh" checked "$lib $c2" bare "$b2" inline "$u"
    verdict 'name check costs less than the call' "$sh" checked bare -lt 200
    case $fam in
      bash | zsh) verdict 'a set/get call costs more than eval' "$sh" bare inline -gt 115 ;;
    esac
  fi

  # 3. Locals get dearer with the number of variables the shell holds, in
  #    dash, ash and zsh; in dash and ash a fresh local (one that no caller
  #    has) costs more again. The core's duplicate buckets are thousands of
  #    variables on a large mapping, which an empty micro-benchmark lacks.
  if picked 3; then
    use predeclare handler; e3=$u
    use fill predeclare handler; f3=$u
    use fill handler; r3=$u
    use fill predeclare
    measure "$sh" empty "$e3" full "$f3" fresh "$r3" filling "$u"
    net full filling
    net fresh filling
    case $fam in
      dash | ash)
        verdict 'locals slow down with 20k variables' "$sh" full empty -gt 300
        verdict 'fresh locals cost more with 20k vars' "$sh" fresh full -gt 125 ;;
      zsh)
        verdict 'locals slow down with 20k variables' "$sh" full empty -gt 300
        verdict 'fresh locals cost the same' "$sh" fresh full -le 115 ;;
      bash)
        verdict 'locals barely mind 20k variables' "$sh" full empty -lt 150
        verdict 'fresh locals cost the same' "$sh" fresh full -le 115 ;;
    esac
  fi

  # 4. The core, typed validate of the 4,000-entry catalog-shaped document:
  #    with no fresh locals it is faster in dash and ash and the same in
  #    Bash and zsh; dropping the name check from shc_set/shc_get changes
  #    little anywhere.
  if picked 4; then
    use validate; v4=$u
    use nofresh validate; p4=$u
    use nocheck validate
    measure "$sh" core "$core $v4" nofresh "$core $p4" nocheck "$core $u"
    case $fam in
      dash | ash) verdict 'core: no fresh locals is faster' "$sh" core nofresh -gt 105 ;;
      *) verdict 'core: no fresh locals, no change' "$sh" core nofresh -le 108 ;;
    esac
    verdict 'core: the name check costs little' "$sh" core nocheck -le 115
  fi

  # 5. On the same document, the core's always-fine duplicate buckets (one
  #    variable per key shape, thousands here) cost more than main's
  #    adaptive ones in every shell: claim 3's variable count in dash, ash
  #    and zsh, and something else in Bash, where locals do not mind it.
  if picked 5; then
    use validate; v5=$u
    use adaptive validate
    measure "$sh" core "$core $v5" adaptive "$core $u"
    case $fam in
      bash) verdict 'core: fine buckets cost more' "$sh" core adaptive -gt 115 ;;
      *) verdict 'core: fine buckets cost more' "$sh" core adaptive -gt 130 ;;
    esac
  fi
}

[ "$#" -gt 0 ] || set -- dash bash zsh 'busybox ash'
for sh in "$@"; do
  command -v "${sh%% *}" > /dev/null 2>&1 || { printf 'SKIP     %s (not installed)\n' "$sh"; continue; }
  claims "$sh"
done
[ "$fails" -eq 0 ] || exit 1
[ "$unstable" -eq 0 ] || exit 3
