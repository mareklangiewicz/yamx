Here is the complete, updated Markdown specification centered around extracting sh-staged.sh first as a standalone, reusable POSIX micro-library and building yamx (as well as sh-argparse-style scanners) cleanly on top of it.

RFC: sh-staged.sh — Staged Pattern-Matching Compiler & POSIX Stack Architecture for YAMX


1. Executive Summary & Architectural Vision

YAMX is a parameterized family of YAML subsets designed so that small profiles (YAM(M), YAM(B), and future YAM(X) configurations) have correspondingly small, fast, and inspectable implementations across POSIX shells (dash, bash, native zsh, and BusyBox ash) using shell builtins alone.
Currently, standalone yamx.sh is ~31.8 KB (M) and ~37.3 KB (B) (roughly 2.5×–3× larger than yamx.mjs and yamx.lua), largely due to repetitive manual checks for indentation depths, profile rules, and scalar validation.
Instead of scattering raw eval string concatenation across yamx.sh, this RFC proposes a two-layer architecture:
1. Layer 1 — sh-staged.sh (~55 lines of pure POSIX sh):
A tiny, standalone, zero-dependency micro-library that abstracts staged code generation (inspired by ko1nksm-shlab/sh-argparse) into four clean, audited primitives (shc_quote, shc_set, shc_repeat, shc_compile_matcher, plus shc_compile_scanner). Every eval in the entire codebase is isolated inside this library.
2. Layer 2 — Declarative YAM(X) Rule Compilers:
yamx.sh, yamx-typed.sh, and yamx-generate express their grammars as readable PATTERN => ACTION rule tables compiled once at startup into flat, single-pass case functions in memory—combined with positional-parameter stack reduction (set -- / shift) for zero-subshell nesting and token loops.

Expected Outcomes

• Dramatically smaller yamx.sh footprint by unifying M, B, and future YAM(X) profiles under a single ~40-line rule generator.
• Zero runtime parameter branching (indentation width, max depth, and scalar rules resolve via C-level glob matching inside compiled case blocks).
• Single security audit surface: Domain code never touches eval directly.
• General-purpose reusability: sh-staged.sh can be published independently and used to implement sh-argparse, lexers, or config parsers in ~15–30 lines.

2. Core Security & Portability Invariants

All implementations must strictly satisfy these constraints:
1. eval Trust Boundary:
	• Only sh-staged.sh primitives may invoke eval.
	• Target function names and output variable names must pass strict POSIX identifier validation ([a-zA-Z_][a-zA-Z0-9_]*) before eval.
	• Untrusted user YAML input must never be interpolated into compiled code strings.
2. Zero Subshells ($(...)):
	• All compilation, string quoting, parsing, stack transitions, and resolver callbacks must execute in the current shell process.
3. Strict POSIX Builtin Portability (dash, ash, bash, native zsh):
	• Do not rely on local (use _shc_* / _yamx_* prefixed globals), indexed arrays, printf -v, or Bash/zsh-only [[ ... ]] extensions.
	• Positional parameters (set -- / shift) work identically across all four target shells without zsh SH_WORD_SPLIT quirks.
4. Strict Syntax Rejection:
	• Disallowed syntax, invalid indentation widths, and ambiguous scalars must fail fast (return 1), never silently degrade.

3. Layer 1: The sh-staged.sh Micro-Library Specification

Create src/sh-staged.sh (or lib/sh-staged.sh) implementing the following five primitives:

3.1 Primitives Overview


Primitive	Signature	Responsibility
shc_set	shc_set <var_name> <value>	Safe nameref emulation; assigns <value> to <var_name> without subshells.
shc_quote	shc_quote <out_var> <raw_str>	Safely single-quotes <raw_str> (' → '\'') so arbitrary literals can be embedded in rules.
shc_repeat	shc_repeat <out_var> <unit> <count>	Generates repeated strings (e.g., indentation prefixes) in memory without subshells.
shc_compile_matcher	shc_compile_matcher <fn> <subj> <rules...>	Compiles a list of GLOB => BODY rules into a single flat case function <fn>.
shc_compile_scanner	shc_compile_scanner <fn> <rules...>	Compiles a while [ $# -gt 0 ]; do case $1 in ... shift done token/argument loop (generalizing sh-argparse).


3.2 Reference Implementation (src/sh-staged.sh — ~55 lines)

sh
# sh-staged.sh — Minimal POSIX staged pattern-matching & scanner compiler
# Compatible with dash, bash, native zsh, and BusyBox ash. Zero subshells.

# 1. Safe indirect variable assignment (POSIX nameref equivalent)
shc_set() {
  case $1 in ''|[!a-zA-Z_]*|*[!a-zA-Z0-9_]*) return 1 ;; esac
  eval "$1=\$2"
}

# 2. Safely single-quote $2 into variable named $1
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

# 3. Repeat string $2 ($3 times) into variable $1
shc_repeat() {
  _sr_out=$1; _sr_unit=$2; _sr_n=$3; _sr_acc=''; _sr_i=0
  while [ "$_sr_i" -lt "$_sr_n" ]; do
    _sr_acc="$_sr_acc$_sr_unit"
    _sr_i=$((_sr_i + 1))
  done
  shc_set "$_sr_out" "$_sr_acc"
}

# 4. Compile a flat case-dispatcher function from "GLOB => BODY" arguments
# Usage: shc_compile_matcher <fn_name> <subject_expr> <rule1> <rule2> ...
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

# 5. Compile a positional-parameter scanner loop (generalizes sh-argparse)
# Usage: shc_compile_scanner <fn_name> <rule1> <rule2> ...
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
Use code with caution.

4. Layer 2: Applying sh-staged.sh Across YAMX


4.1 Parameterized Indentation & Line Dispatcher (yamx.sh)

Using positional parameters (set -- "$@" ...) to accumulate rules avoids any delimiter collisions when patterns contain spaces, quotes, or pipes (|):
sh
# Compiles _yamx_strip_indent and _yamx_dispatch for a given YAM(X) profile
# Usage: yamx_compile_profile <profile: M|B> <indent_width> <max_depth>
yamx_compile_profile() {
  _yp_prof=$1; _yp_step=$2; _yp_max=$3
  case $_yp_prof in M|B) ;; *) return 1 ;; esac
  case $_yp_step in ''|*[!0-9]*|0) return 1 ;; esac
  case $_yp_max  in ''|*[!0-9]*|0) return 1 ;; esac

  shc_repeat _yp_unit ' ' "$_yp_step"
  shc_repeat _yp_pad  "$_yp_unit" "$_yp_max"

  # 1. Build exact indentation matcher arms from max_depth down to 0
  set --
  _yp_d=$_yp_max
  while [ "$_yp_d" -gt 0 ]; do
    shc_quote _yp_qpad "$_yp_pad"
    set -- "$@" "$_yp_qpad* => _yamx_ind=$_yp_d; _yamx_rest=\${1#$_yp_qpad}"
    _yp_pad=${_yp_pad%"$_yp_unit"}
    _yp_d=$((_yp_d - 1))
  done
  # Reject odd/misaligned leading spaces immediately; default to depth 0
  set -- "$@" \
    "' '* => return 1" \
    "*    => _yamx_ind=0; _yamx_rest=\$1"

  shc_compile_matcher _yamx_strip_indent '$1' "$@"

  # 2. Build profile-specific structural line dispatcher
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
Use code with caution.

4.2 Typed Scalar Resolver (yamx-typed.sh)

All YAML 1.1/1.2 intersection rules compile into a single flat case function:
sh
yamx_compile_typed_resolver() {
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
}
Use code with caution.

4.3 YAML Generator Indentation Lookup (yamx_generate)

For yamx_generate (converting depth|kind|key|value records back into YAML), shc_compile_matcher can generate an O(1) depth-to-padding lookup function _yamx_pad_for_depth from 0..max_depth, eliminating repeated string-building loops during serialization:
sh
yamx_compile_generator() {
  _yg_step=$1; _yg_max=$2
  shc_repeat _yg_unit ' ' "$_yg_step"
  _yg_pad=''; _yg_d=0
  set --
  while [ "$_yg_d" -le "$_yg_max" ]; do
    shc_quote _yg_qpad "$_yg_pad"
    set -- "$@" "$_yg_d => _yamx_pad=$_yg_qpad"
    _yg_pad="$_yg_pad$_yg_unit"
    _yg_d=$((_yg_d + 1))
  done
  set -- "$@" '* => return 1'
  shc_compile_matcher _yamx_pad_for_depth '$1' "$@"
}
Use code with caution.

4.4 Positional Parameters (set -- / shift) as the Block Nesting Stack

Inside the streaming parser function, use positional parameters ($1, $2, ...) as the native POSIX stack for container frames (depth:kind:key), avoiding dynamic variable indirection (eval "_stack_${d}=..."):
sh
# Initialize empty stack at start of stream
set --

# Push frame (O(1), zero eval, zero subshells)
set -- "${_yamx_ind}:${_kind}:${_key}" "$@"

# Pop frames when indentation decreases
while [ $# -gt 0 ]; do
  _top_ind=${1%%:*}
  if [ "$_top_ind" -gt "$_yamx_ind" ]; then
    shift
  else
    break
  fi
done
Use code with caution.

4.5 Bonus Proof of Generalization: sh-argparse in ~15 Lines

To verify sh-staged.sh's generality, shc_compile_scanner expresses sh-argparse directly:
sh
argparse_compile() {
  _ap_fn=$1; shift
  set -- '-- => shift && break'
  for _ap_spec in "$@"; do
    case $_ap_spec in
      --*=) _v=${_ap_spec#--}; _v=${_v%=}
            set -- "$@" "--$_v=* => $_v=\${1#*=}" ;;
      --*)  _v=${_ap_spec#--}
            set -- "$@" "--$_v => $_v=true" ;;
    esac
  done
  set -- "$@" '-* => return 1' '* => break'
  shc_compile_scanner "$_ap_fn" "$@"
}
Use code with caution.

5. Step-by-Step Implementation Plan for the Agent

1. Step 1 — Create src/sh-staged.sh & Unit Specs:
	• Implement shc_set, shc_quote, shc_repeat, shc_compile_matcher, and shc_compile_scanner.
	• Add a focused ShellSpec file verifying identifier rejection (security), single-quote escaping with embedded quotes/newlines/globs, and identical behavior across dash, bash, zsh, and BusyBox ash.
2. Step 2 — Prototype yamx_compile_profile & yamx_compile_typed_resolver:
	• Wire src/sh-staged.sh into an experimental branch or build target of src/yamx.sh and src/yamx-typed.sh.
	• Ensure CLI --profile M and --profile B invoke yamx_compile_profile once at startup.
3. Step 3 — Replace Dynamic Stack Indirection with set -- / shift:
	• Refactor container depth tracking in the streaming parser to use positional parameters inside the parser scope.
4. Step 4 — Run Quality Gate & Measure Footprint:
	• Execute sh scripts/check.sh across all shells (dash, bash, zsh, BusyBox ash), bounded shellcheck, and scaling workloads.
	• Rebuild dist/ bundles and compare file sizes against baseline (31,854 B for M, 37,294 B for B).

6. Verification Checklist

• Security Audit: Confirm eval appears only inside shc_set, shc_compile_matcher, and shc_compile_scanner, and all three reject invalid identifier names.
• Cross-Shell Parity: Full ShellSpec suite passes on dash, bash, native zsh, and BusyBox ash.
• Encoding & Control-Char Parity: Multi-byte UTF-8 scalars and forbidden ASCII control bytes behave identically on byte-oriented dash and UTF-8 bash/zsh.
• ShellCheck Compliance: Zero warnings under repository docs/quality.md ShellCheck rules.
• Size & Speed Benchmarks: Document dist/minimal/yamx.sh and dist/balanced/yamx.sh byte reductions and scaling workload timings in the PR description.
If you want to include anything else before handing this off, let me know if you'd like:
• Ready-to-run ShellSpec unit tests for src/sh-staged.sh (covering edge cases like embedded quotes, empty patterns, and invalid identifiers)
• A concrete mapping of which functions in current src/yamx.sh get replaced by yamx_compile_profile
