# shellcheck shell=sh disable=SC2034,SC3043
# PROTOTYPE, throwaway (branch prototype/pure-shell-core). A pure-shell YAM(B)
# core: no awk, sort or od. Resolvers and visitors are shell functions called
# in the caller's shell. See prototype/README.md for the question it answers,
# its measurements and its known gaps. Uses `local`, which dash, Bash, zsh
# and BusyBox ash all support.
#
#   . prototype/yamx.sh
#   yamx_each [--resolver raw|typed|FUNCTION] [--check FUNCTION] FILE VISITOR
#   yamx_validate [--resolver ...] FILE
#
# Pass 1 runs in a subshell (one fork): bytes, grammar, duplicate keys, the
# resolver and the optional check hook. Its variables, set -f and LC_ALL die
# with it. Pass 2 runs in the caller's shell only for an accepted document,
# resolving again and calling VISITOR depth kind key index value per node.
#
# eval rule: only text this file generates is spliced into code; data passes
# by name (\$var). Names built from keys are encoded to [A-Za-z0-9_] first.

yamx__bytes() {
  yamx__ctrl=$(printf '\001-\037\177')
  yamx__high=$(printf '\200-\377')
  yamx__lead=$(printf '\302-\364')
  yamx__lead2=$(printf '\302-\337')
  yamx__lead3=$(printf '\340-\357')
  yamx__lead4=$(printf '\360-\364')
  yamx__bad=$(printf '\300\301\365-\377')
  yamx__r809f=$(printf '\200-\237')
  yamx__ra0bf=$(printf '\240-\277')
  yamx__r808f=$(printf '\200-\217')
  yamx__r90bf=$(printf '\220-\277')
  yamx__xc2=$(printf '\302') yamx__xe0=$(printf '\340') yamx__xed=$(printf '\355')
  yamx__xf0=$(printf '\360') yamx__xf4=$(printf '\364')
  yamx__u2028=$(printf '\342\200\250') yamx__u2029=$(printf '\342\200\251')
  yamx__bom=$(printf '\357\273\277') yamx__ufffe=$(printf '\357\277\276') yamx__uffff=$(printf '\357\277\277')
  yamx__contifs=$(printf '\200\201\202\203\204\205\206\207\210\211\212\213\214\215\216\217')
  yamx__contifs=$yamx__contifs$(printf '\220\221\222\223\224\225\226\227\230\231\232\233\234\235\236\237')
  yamx__contifs=$yamx__contifs$(printf '\240\241\242\243\244\245\246\247\250\251\252\253\254\255\256\257')
  yamx__contifs=$yamx__contifs$(printf '\260\261\262\263\264\265\266\267\270\271\272\273\274\275\276\277')
  yamx__tab=$(printf '\t') yamx__cr=$(printf '\r') yamx__lf='
'
}
yamx__bytes

# Chunked concatenation: appending to a short buffer keeps long outputs from
# copying the whole result on every piece.
yamx__cat0() { yamx__acc= yamx__buf=; }
yamx__cat() {
  yamx__buf=$yamx__buf$1
  [ ${#yamx__buf} -lt 4096 ] || { yamx__acc=$yamx__acc$yamx__buf; yamx__buf=; }
}

# Whether $1, the text between a scalar's quotes, is accepted UTF-8 (B's byte
# rule). Excluded and overlong sequences by substring; structure by splitting
# on continuation bytes, one field per lead byte.
yamx__utf8ok() {
  case $1 in
    *[$yamx__bad]* | *"$yamx__xc2"[$yamx__r809f]* | *"$yamx__xe0"[$yamx__r809f]* | \
    *"$yamx__xed"[$yamx__ra0bf]* | *"$yamx__xf0"[$yamx__r808f]* | *"$yamx__xf4"[$yamx__r90bf]* | \
    *"$yamx__u2028"* | *"$yamx__u2029"* | *"$yamx__bom"* | *"$yamx__ufffe"* | *"$yamx__uffff"*) return 1 ;;
  esac
  # GAP: zsh 5.9 does not split on high bytes in IFS (measured), so zsh only
  # gets the substring checks above.
  [ -z "${ZSH_VERSION-}" ] || return 0
  local ifs=$IFS need=0 first=1 f
  IFS=$yamx__contifs
  set -- ${1}x
  IFS=$ifs
  for f do
    if [ -z "$first" ]; then
      [ "$need" -gt 0 ] || return 1
      need=$((need - 1))
    fi
    first=
    [ -n "$f" ] || continue
    [ "$need" -eq 0 ] || return 1
    case $f in *[$yamx__lead]?*) return 1 ;; esac
    case $f in
      *[$yamx__lead2]) need=1 ;;
      *[$yamx__lead3]) need=2 ;;
      *[$yamx__lead4]) need=3 ;;
    esac
  done
  [ "$need" -eq 0 ]
}

# Split a value starting with a double quote at its closing quote: sets
# yamx__scalar (quotes included) and yamx__after. A backslash consumes the
# next character, so a quote closes when an even backslash run precedes it.
yamx__qend() {
  local v=$1 ifs=$IFS f bs
  IFS='"'
  set -- ${v#?}x
  IFS=$ifs
  yamx__cat0
  yamx__cat '"'
  while [ $# -gt 1 ]; do
    f=$1
    shift
    yamx__cat "$f\""
    bs=${f##*[!\\]}
    if [ $((${#bs} % 2)) -eq 0 ]; then
      yamx__scalar=$yamx__acc$yamx__buf
      IFS='"'
      yamx__after=$*
      IFS=$ifs
      yamx__after=${yamx__after%x}
      return 0
    fi
  done
  return 1
}

# Trims stay linear: removing a long literal prefix or suffix (${x#"$long"})
# is quadratic in dash, Bash and BusyBox ash (measured), so a long leading run
# goes through read. A trailing run always does: a cut at the last word's last
# occurrence (${v%"$last"*}) was still quadratic in Bash and ash.
yamx__ltrim() {
  local lead=${1%%[! ]*}
  if [ ${#lead} -le 64 ]; then yamx__out=${1#"$lead"}; return; fi
  IFS=' ' read -r yamx__out <<EOF
$1
EOF
}
yamx__rtrim() {
  case $1 in *' ') ;; *) yamx__out=$1; return ;; esac
  # read trims both ends linearly; put the leading run back.
  local lead=${1%%[! ]*}
  IFS=' ' read -r yamx__out <<EOF
$1
EOF
  [ -z "$yamx__out" ] || yamx__out=$lead$yamx__out
}

# The typed decoding of the text between a scalar's quotes, by splitting on
# backslashes; returns 1 for an escape other than \" \\ \n \t \r.
yamx__decode() {
  case $1 in *\\*) ;; *) yamx_value=$1; return 0 ;; esac
  local ifs=$IFS f esc=1 d
  IFS='\'
  set -- ${1}x
  IFS=$ifs
  yamx__cat0
  yamx__cat "$1"
  shift
  for f do
    if [ -z "$esc" ]; then
      yamx__cat "$f"
      esc=1
    elif [ -z "$f" ]; then
      yamx__cat '\'
      esc=
    else
      case $f in
        n*) d=$yamx__lf ;;
        t*) d=$yamx__tab ;;
        r*) d=$yamx__cr ;;
        '"'*) d='"' ;;
        *) return 1 ;;
      esac
      yamx__cat "$d${f#?}"
    fi
  done
  yamx_value=$yamx__acc$yamx__buf
  yamx_value=${yamx_value%x}
}

# Resolvers: set yamx_kind and yamx_value, or yamx_code and yamx_message and
# return 1.
yamx_raw_from_scalar() { yamx_kind=scalar yamx_value=$1; }
yamx_typed_from_scalar() {
  local t d
  case $1 in
    '"'*)
      t=${1#?}
      yamx__decode "${t%?}" || {
        yamx_code=E_ESCAPE yamx_message='only \" \\ \n \t and \r are escapes'
        return 1
      }
      yamx_kind=str
      return 0 ;;
    null) yamx_kind=null yamx_value=; return 0 ;;
    true | false) yamx_kind=bool yamx_value=$1; return 0 ;;
    -0) yamx_code=E_RANGE yamx_message='-0 is not an integer in every reader'; return 1 ;;
  esac
  d=${1#-}
  case $d in
    0 | [1-9] | [1-9]*[0-9])
      case $d in *[!0-9]*) ;; *)
        if [ "$1" = 0 ] || [ "$d" != 0 ]; then
          if [ ${#d} -gt 16 ] || { [ ${#d} -eq 16 ] && [ "$d" -gt 9007199254740991 ]; }; then
            yamx_code=E_RANGE yamx_message='integers are limited to +-(2^53-1)'
            return 1
          fi
          yamx_kind=int yamx_value=$1
          return 0
        fi ;;
      esac ;;
  esac
  case $1 in
    [Nn][Uu][Ll][Ll] | [Tt][Rr][Uu][Ee] | [Ff][Aa][Ll][Ss][Ee] | [Yy][Ee][Ss] | [Nn][Oo] | \
    [Oo][Nn] | [Oo][Ff][Ff] | [Yy] | [Nn]) ;;
    [A-Za-z_/]*) yamx_kind=str yamx_value=$1; return 0 ;;
  esac
  yamx_code=E_SPELLING yamx_message='unsupported plain spelling; double-quote a string'
  return 1
}

# Every printable ASCII character but letters, digits and _: one IFS split on
# them and a join with _ give a cheap, lossy name for a key.
yamx__punct=' !"#$%&'"'"'()*+,-./:;<=>?@[\]^`{|}~'

# Duplicate check for key $2 in the mapping at depth $1, at line $3. The fast
# name is the key with its punctuation turned to _ (split and join run in C).
# Keys go to a few buckets per mapping, named by the fast name's length and
# first character, each an LF-separated list (no key holds LF) checked with
# one case match. Few variables matter: dash and BusyBox ash slow down on
# every variable access as their variable table grows (45x at 27,000,
# measured), so a mapping's buckets are unset when it closes (yamx__close).
yamx__dupcheck() {
  local depth=$1 key=$2 at=$3 n b stored ifs=$IFS
  case $key in
    *[!A-Za-z0-9_]*)
      IFS=$yamx__punct
      set -- ${key}x
      IFS=_
      n=$*
      IFS=$ifs
      n=${n%x} ;;
    *) n=$key ;;
  esac
  b=yamx__D_${depth}_${#n}_${n%"${n#?}"}
  eval "stored=\${$b-}"
  if [ -z "$stored" ]; then
    eval "$b=\$key yamx__U_$depth=\"\$yamx__U_$depth $b\""
    return
  fi
  case $yamx__lf$stored$yamx__lf in
    *"$yamx__lf$key$yamx__lf"*) yamx__fail "$at" E_DUPLICATE 'repeated key in one mapping' ;;
  esac
  eval "$b=\$stored\$yamx__lf\$key"
}

# A node at depth $1 closes every collection from that depth down: unset
# their buckets.
yamx__close() {
  local d=$1 list ifs=$IFS
  while [ "$d" -le "$yamx__top" ]; do
    eval "list=\${yamx__U_$d-}"
    if [ -n "$list" ]; then
      IFS=' '
      unset $list
      IFS=$ifs
      eval "yamx__U_$d="
    fi
    d=$((d + 1))
  done
  yamx__top=$1
}

yamx__fail() {
  printf '%s line %s: %s\n' "$2" "$1" "$3" >&2
  exit 1
}

# One node, in preorder: duplicate check (pass 1), index, stack, hooks.
yamx__node() {
  local depth=$1 kind=$2 key=$3 value=$4 at=$5 parent idx= ptype pid seen
  if [ "$depth" -gt 0 ]; then
    parent=$((depth - 1))
    eval "ptype=\$yamx__T_$parent pid=\$yamx__I_$parent"
    if [ "$ptype" = map ]; then
      [ "$yamx__mode" != check ] || yamx__dupcheck "$parent" "$key" "$at"
    else
      eval "idx=\$yamx__N_$parent; yamx__N_$parent=\$((idx + 1))"
    fi
  fi
  [ "$yamx__mode" != check ] || yamx__close "$depth"
  yamx__count=$((yamx__count + 1))
  eval "yamx__T_$depth=\$kind yamx__I_$depth=\$yamx__count yamx__N_$depth=0"
  yamx_code= yamx_message=
  if [ "$yamx__mode" = check ]; then
    [ -z "$yamx__check" ] || "$yamx__check" "$depth" "$kind" "$key" "$idx" "$value" ||
      yamx__fail "$at" "${yamx_code:-E_VISIT}" "${yamx_message:-rejected by the check hook}"
  else
    "$yamx__visitor" "$depth" "$kind" "$key" "$idx" "$value" || {
      printf '%s line %s: %s\n' "${yamx_code:-E_VISIT}" "$at" "${yamx_message:-rejected by the visitor}" >&2
      return 1
    }
  fi
}

yamx__leaf() {
  yamx_code= yamx_message=
  "$yamx__resolver" "$3" || yamx__fail "$4" "$yamx_code" "$yamx_message"
  yamx__node "$1" "$yamx_kind" "$2" "$yamx_value" "$4"
}

yamx__emptykind() {
  local t
  yamx__ek=
  case $1 in
    '{}'*) yamx__ek=map t=${1#??} ;;
    '[]'*) yamx__ek=seq t=${1#??} ;;
    *) return ;;
  esac
  case $t in '' | ' '*) ;; *) yamx__ek= ;; esac
  yamx__ltrim "$t"
  case $yamx__out in '' | '#'*) ;; *) yamx__ek= ;; esac
}

yamx__isplain() {
  case $1 in '' | [?:,\[\]{}\#\&\*!\|\>\'\"%@\`\ ]* | - | '- '*) return 1 ;; esac
  case $1 in *': '* | *' #'* | *: | *' ') return 1 ;; esac
}

yamx__plainkey() {
  case $1 in [A-Za-z_\$/]*) ;; *) return 1 ;; esac
  case ${1#?} in *[!A-Za-z0-9_\$./-]*) return 1 ;; esac
  case $1 in
    [Nn][Uu][Ll][Ll] | [Tt][Rr][Uu][Ee] | [Ff][Aa][Ll][Ss][Ee] | [Yy][Ee][Ss] | [Nn][Oo] | \
    [Oo][Nn] | [Oo][Ff][Ff] | [Yy] | [Nn]) return 1 ;;
  esac
}

# The scalar text of an inline value (pass 1 checks it; pass 2 reuses it).
yamx__lex() {
  local v=$1 at=$2
  case $v in
    '"'*)
      yamx__qend "$v" || yamx__fail "$at" E_SYNTAX 'missing closing double quote'
      if [ -n "$yamx__after" ]; then
        yamx__ltrim "$yamx__after"
        case $yamx__after:$yamx__out in ' '*:'#'*) ;; *) yamx__fail "$at" E_SYNTAX 'only a comment may follow a closing quote' ;; esac
      fi
      yamx__lexed=$yamx__scalar ;;
    "'"*) yamx__fail "$at" E_SYNTAX 'single-quoted scalars are unsupported' ;;
    *)
      case $v in
        *' #'*)
          local ifs=$IFS f joined=
          IFS='#'
          set -- ${v}x
          IFS=$ifs
          yamx__cat0
          for f do
            [ -z "$joined" ] || yamx__cat '#'
            joined=1
            yamx__cat "$f"
            case $f in *' ') break ;; esac
          done
          yamx__rtrim "$yamx__acc$yamx__buf"
          yamx__lexed=$yamx__out ;;
        *) yamx__lexed=$v ;;
      esac
      yamx__isplain "$yamx__lexed" || yamx__fail "$at" E_SYNTAX 'unsupported plain scalar; double-quote it' ;;
  esac
}

yamx__scan() {
  [ -z "${ZSH_VERSION-}" ] || { emulate -L sh; setopt localoptions no_multibyte; }
  local mode=$1 line text ind body nonascii ilen depth kind key value r ifs=$IFS
  local count=0 lineno=0 pending= pdepth pkey pline open=0 rootempty= layout eof=
  local lc_set=${LC_ALL+x} lc=${LC_ALL-} noglob=
  case $- in *f*) noglob=1 ;; esac
  yamx__mode=$mode yamx__count=0 yamx__top=0
  LC_ALL=C
  set -f
  while :; do
    if IFS= read -r line; then :; else
      [ -n "$line" ] || break
      eof=1
    fi
    lineno=$((lineno + 1))
    [ -z "$eof" ] || yamx__fail "$lineno" E_NEWLINE 'missing final LF'
    case $line in *[$yamx__ctrl]*) yamx__fail "$lineno" E_CHARACTER 'control byte' ;; esac
    yamx__rtrim "$line"
    text=$yamx__out
    ind=${text%%[! ]*}
    # More than 32 levels is E_DEPTH anyway; a long run never meets the
    # quadratic literal prefix removal.
    [ ${#ind} -le 66 ] || yamx__fail "$lineno" E_DEPTH 'maximum depth is 32'
    body=${text#"$ind"}
    nonascii=
    case $body in *[$yamx__high]*) nonascii=1 ;; esac
    case $body in '' | '#'*)
      [ -z "$nonascii" ] || yamx__fail "$lineno" E_CHARACTER 'UTF-8 only inside a double-quoted scalar'
      continue ;;
    esac
    ilen=${#ind}
    [ $((ilen % 2)) -eq 0 ] || yamx__fail "$lineno" E_SYNTAX 'expected two-space indentation'
    depth=$((ilen / 2 + 1))
    [ "$depth" -le 32 ] || yamx__fail "$lineno" E_DEPTH 'maximum depth is 32'
    case $body in - | '- '*) kind=seq ;; *) kind=map ;; esac
    if [ "$count" -eq 0 ]; then
      [ "$ilen" -eq 0 ] || yamx__fail "$lineno" E_SYNTAX 'root must start at column 1'
      count=1
      yamx__emptykind "$body"
      if [ -n "$yamx__ek" ]; then
        yamx__node 0 "$yamx__ek" '' '' "$lineno" || return 1
        rootempty=1
        continue
      fi
      yamx__node 0 "$kind" '' '' "$lineno" || return 1
      yamx__L_0=$kind
      open=0
    elif [ -n "$rootempty" ]; then
      yamx__fail "$lineno" E_SYNTAX 'content after an empty root'
    fi
    if [ -n "$pending" ]; then
      [ "$depth" -eq $((pdepth + 1)) ] || yamx__fail "$lineno" E_SYNTAX 'expected an indented child collection'
      yamx__node "$pdepth" "$kind" "$pkey" '' "$pline" || return 1
      eval "yamx__L_$pdepth=\$kind"
      open=$pdepth
      pending=
    elif [ "$depth" -gt $((open + 1)) ]; then
      yamx__fail "$lineno" E_SYNTAX 'unexpected indentation'
    fi
    open=$((depth - 1))
    eval "layout=\$yamx__L_$open"
    [ "$layout" = "$kind" ] || yamx__fail "$lineno" E_SYNTAX 'mixed collection kinds'
    key=
    if [ "$kind" = seq ]; then
      yamx__ltrim "${body#-}"
      value=$yamx__out
    else
      case $body in
        '"'*)
          r=${body#?}
          case $r in *'"'*) ;; *) yamx__fail "$lineno" E_KEY 'unsupported quoted key' ;; esac
          IFS='"'
          set -- ${r}x
          key=$1
          shift
          value=$*
          IFS=$ifs
          value=${value%x}
          case $key in *[$yamx__high]*) yamx__fail "$lineno" E_CHARACTER 'UTF-8 only inside a double-quoted scalar' ;; esac
          case $key in '' | *\\*) yamx__fail "$lineno" E_KEY 'unsupported quoted key' ;; esac
          case $value in :*) ;; *) yamx__fail "$lineno" E_KEY 'unsupported quoted key' ;; esac
          value=${value#:} ;;
        *)
          case $body in *:*) ;; *) yamx__fail "$lineno" E_SYNTAX 'expected key: value' ;; esac
          IFS=:
          set -- ${body}x
          key=$1
          shift
          value=:$*
          IFS=$ifs
          value=${value%x}
          value=${value#:}
          case $key in *[$yamx__high]*) yamx__fail "$lineno" E_CHARACTER 'UTF-8 only inside a double-quoted scalar' ;; esac
          case $value in '' | ' '*) ;; *) yamx__fail "$lineno" E_SYNTAX 'expected a space after the colon' ;; esac
          yamx__plainkey "$key" || yamx__fail "$lineno" E_KEY 'unsupported key' ;;
      esac
      case $value in '' | ' '*) ;; *) yamx__fail "$lineno" E_SYNTAX 'expected a space after the colon' ;; esac
      yamx__ltrim "$value"
      value=$yamx__out
    fi
    if [ -n "$nonascii" ]; then
      case $value in
        '"'*)
          if yamx__qend "$value"; then
            case $yamx__after in *[$yamx__high]*) yamx__fail "$lineno" E_CHARACTER 'UTF-8 only inside a double-quoted scalar' ;; esac
            yamx__utf8ok "$yamx__scalar" || yamx__fail "$lineno" E_CHARACTER 'unsupported character'
          fi ;;
        *) case $value in *[$yamx__high]*) yamx__fail "$lineno" E_CHARACTER 'UTF-8 only inside a double-quoted scalar' ;; esac ;;
      esac
    fi
    case $value in '' | '#'*)
      pending=1 pdepth=$depth pkey=$key pline=$lineno
      continue ;;
    esac
    yamx__emptykind "$value"
    if [ -n "$yamx__ek" ]; then
      yamx__node "$depth" "$yamx__ek" "$key" '' "$lineno" || return 1
    else
      yamx__lex "$value" "$lineno"
      yamx__leaf "$depth" "$key" "$yamx__lexed" "$lineno" || return 1
    fi
  done < "$yamx__file"
  [ -z "$pending" ] || yamx__fail "$pline" E_SYNTAX 'missing child collection'
  [ "$count" -gt 0 ] || yamx__fail 1 E_EMPTY 'expected a collection'
  # Pass 2 runs in the caller's shell: restore what pass 1's subshell drops.
  [ -n "$noglob" ] || set +f
  if [ -n "$lc_set" ]; then LC_ALL=$lc; else unset LC_ALL; fi
}

yamx_each() {
  yamx__resolver=yamx_raw_from_scalar yamx__check=
  while :; do
    case $1 in
      --resolver)
        case $2 in
          raw) yamx__resolver=yamx_raw_from_scalar ;;
          typed) yamx__resolver=yamx_typed_from_scalar ;;
          *) yamx__resolver=$2 ;;
        esac
        shift 2 ;;
      --check) yamx__check=$2; shift 2 ;;
      *) break ;;
    esac
  done
  yamx__file=$1 yamx__visitor=$2
  (yamx__scan check) || return 1
  [ -n "$yamx__visitor" ] || return 0
  yamx__scan visit
}
yamx_validate() { yamx_each "$@" ''; }

# The shell-script visitor (Q19): one `visit` call per node with every
# argument single-quoted, so the output can be eval'd or sourced later.
yamx__sq() {
  case $1 in *"'"*) ;; *) yamx__sqv="'$1'"; return ;; esac
  local ifs=$IFS f first=1
  IFS="'"
  set -- ${1}x
  IFS=$ifs
  yamx__cat0
  for f do
    if [ -n "$first" ]; then first=; yamx__cat "$f"; else yamx__cat "'\\''$f"; fi
  done
  yamx__sqv=$yamx__acc$yamx__buf
  yamx__sqv="'${yamx__sqv%x}'"
}
yamx_script_visitor() {
  local a b
  yamx__sq "$3"
  a=$yamx__sqv
  yamx__sq "$5"
  b=$yamx__sqv
  printf 'visit %s %s %s %s %s\n' "$1" "$2" "$a" "'$4'" "$b"
}
