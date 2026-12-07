# PROTOTYPE: a millisecond clock for claims.sh and bench.sh, sourced.
# now_ms sets now to milliseconds since an arbitrary start: date +%N where
# date has it (GNU, uutils), else /proc/uptime in hundredths of a second
# (BusyBox systems such as Alpine; Linux only).
# shellcheck shell=sh disable=SC2034 # now and timing_source are for the sourcing script
case $(date +%N 2> /dev/null) in
  '' | *[!0-9]*)
    if [ ! -r /proc/uptime ]; then
      echo 'timing.sh: needs date +%N or /proc/uptime' >&2
      exit 2
    fi
    timing_source=/proc/uptime
    now_ms() {
      read -r now _ < /proc/uptime
      # Hundredths such as 08 would read as octal: drop the leading 0.
      timing_c=${now#*.}
      now=$((${now%.*} * 1000 + ${timing_c#0} * 10))
    } ;;
  *)
    timing_source='date +%N'
    now_ms() {
      now=$(date +%s%N)
      now=$((now / 1000000))
    } ;;
esac
