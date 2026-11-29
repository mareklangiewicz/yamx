# PROTOTYPE, throwaway: one AM catalog file through the pure-shell core, three
# ways, in the shell running this script:
#   SHELL_UNDER_TEST prototype/am-file.sh FILE SCRIPT_OUT
# 1. count: yamx_each with a visitor that only counts nodes (parse cost);
# 2. translate: the shell-script visitor writes SCRIPT_OUT (Q19);
# 3. source: SCRIPT_OUT is sourced with a counting `visit` (no parsing).
# Prints the node count of 1 and 3, which must agree.
case $0 in */*) here=${0%/*} ;; *) here=. ;; esac
# shellcheck source=prototype/yamx.sh
. "$here/yamx.sh"
file=$1 out=$2
nodes=0
count() { nodes=$((nodes + 1)); }
mode=${3:-all}
case $mode in
  count) yamx_each --resolver typed "$file" count || exit; echo "count $nodes" ;;
  translate) yamx_each --resolver typed "$file" yamx_script_visitor > "$out" || exit; echo translated ;;
  source)
    visit() { nodes=$((nodes + 1)); }
    # shellcheck source=/dev/null
    . "$out"
    echo "source $nodes" ;;
esac
