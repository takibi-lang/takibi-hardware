# pnr_bounded.sh: sourced by fmax_seed.sh and pnr_seeds.sh (#59, #63).
#
# pnr_bounded LIMIT LOG CMD...: run the nextpnr command CMD (which logs to
# LOG) for at most LIMIT seconds, killing it 60 s after the bound if it
# ignores SIGTERM. Returns CMD's status, or 124 when it hit the bound; a
# timed-out run's partial log is moved from LOG to <LOG without .log>
# .timeout.log, so its placement estimates are never read as a result.
pnr_bounded() {
  local limit=$1 log=$2 status
  shift 2
  rm -f "${log%.log}.timeout.log"
  timeout -k 60 "$limit" "$@"
  status=$?
  case $status in
    124|137)
      [ -f "$log" ] && mv "$log" "${log%.log}.timeout.log"
      return 124 ;;
  esac
  return $status
}
