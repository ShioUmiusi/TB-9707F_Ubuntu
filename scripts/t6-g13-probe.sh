#!/bin/sh
# t6-g13-probe.sh -- ground/device probe for G1#3: "SMB5 can write IINLIM".
#
# Reads the three properties that matter and, only with --write, performs the
# single write this stage is allowed (the input current limit).  Everything
# else stays untouched: one variable per observation.
#
#   --root DIR   sysfs dir of the charger psy
#                (default /sys/class/power_supply/pm8150b_charger)
#   --ua N       value to write, multiple of 50000 (default 500000)
#   --write      actually write (default: read only)
#
# Verdicts, each printed as NAME=pass|fail|unknown:
#   PROG_EQ_WRITTEN  input_current_limit reads back what we wrote    <- G1#3
#   AICL_LE_PROG     current_max (AICL verdict) <= programmed value
#   BEHAV            charge_behaviour is auto or inhibit-charge
# Exit: 0 = no fail, 1 = at least one fail, 2 = refused to run.

set -u

ROOT=/sys/class/power_supply/pm8150b_charger
UA=500000
WRITE=0
FAILS=0

while [ $# -gt 0 ]; do
	case "$1" in
	--root) ROOT=$2; shift ;;
	--ua) UA=$2; shift ;;
	--write) WRITE=1 ;;
	-h|--help) sed -n '2,19p' "$0"; exit 0 ;;
	*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
	shift
done

rd() { [ -r "$ROOT/$1" ] && cat "$ROOT/$1"; }

verdict() { # verdict NAME VALUE REASON
	case "$2" in
	fail) FAILS=$((FAILS + 1)) ;;
	esac
	echo "$1=$2 $3"
}

echo "== t6 G1#3 probe =="
echo "root=$ROOT write=$WRITE ua=$UA"

PROG=$(rd input_current_limit)
AICL=$(rd current_max)
BEHAV=$(rd charge_behaviour)
echo "before: input_current_limit=${PROG:-<absent>} current_max=${AICL:-<absent>} charge_behaviour=${BEHAV:-<absent>}"

if [ -z "$PROG" ]; then
	verdict PROG_EQ_WRITTEN fail "(no input_current_limit attribute: driver predates T6-A)"
	verdict AICL_LE_PROG unknown ""
	verdict BEHAV unknown ""
	exit 1
fi

if [ "$WRITE" = 1 ]; then
	if [ $((UA % 50000)) -ne 0 ]; then
		echo "refused: $UA is not a multiple of 50000, it would be truncated"
		exit 2
	fi
	if [ ! -w "$ROOT/input_current_limit" ]; then
		verdict PROG_EQ_WRITTEN fail "(attribute is not writable)"
		verdict AICL_LE_PROG unknown ""
		verdict BEHAV unknown ""
		exit 1
	fi
	if ! echo "$UA" > "$ROOT/input_current_limit" 2>/dev/null; then
		verdict PROG_EQ_WRITTEN fail "(write returned non-zero)"
		exit 1
	fi
	PROG=$(rd input_current_limit)
	AICL=$(rd current_max)
	echo "after:  input_current_limit=${PROG:-<absent>} current_max=${AICL:-<absent>}"
	if [ "$PROG" = "$UA" ]; then
		verdict PROG_EQ_WRITTEN pass "($UA)"
	else
		verdict PROG_EQ_WRITTEN fail "(wrote $UA, read back ${PROG:-<absent>})"
	fi
else
	verdict PROG_EQ_WRITTEN unknown "(read-only run)"
fi

if [ -z "$AICL" ]; then
	verdict AICL_LE_PROG unknown "(no current_max attribute)"
elif [ -n "$PROG" ] && [ "$AICL" -le "$PROG" ] 2>/dev/null; then
	verdict AICL_LE_PROG pass "(current_max $AICL <= programmed $PROG)"
else
	verdict AICL_LE_PROG fail "(current_max $AICL > programmed ${PROG:-?}: AICL ignored the lower limit)"
fi

case "${BEHAV:-}" in
auto|inhibit-charge) verdict BEHAV pass "($BEHAV)" ;;
"") verdict BEHAV unknown "(no charge_behaviour attribute)" ;;
*) verdict BEHAV fail "(unexpected value $BEHAV)" ;;
esac

echo "fails=$FAILS"
[ "$FAILS" -eq 0 ]
