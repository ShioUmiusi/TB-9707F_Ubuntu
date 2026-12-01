#!/bin/sh
# t6-identify-charger.sh -- first minute of any T6 window: settle WHO owns the
# SMB5 charger before a single write.  Read-only, no arguments, no writes.
#
# Why: two drivers in the tree can program the same 0x370 IINLIM register --
# qcom_pm8150b_charger (built into the image, =m) and qcom_smbx (write only
# when its own write_enable=1).  Two owners on one register means an
# observation that cannot be attributed, so this runs first and its output is
# pasted into the record verbatim.

echo '== t6 charger identity =='
echo '-- kernel'
cat /proc/version
echo '-- psys'
ls /sys/class/power_supply/
echo '-- who is bound to the pmic charger node'
for d in /sys/bus/platform/drivers/*/; do
	case "$d" in
	*qcom-pm8150b-charger*|*pm8150b*charger*)
		echo "driver: $(basename "$d")"
		ls "$d" | grep -v -e '^bind$' -e '^unbind$' -e '^uevent$' -e '^module$' || true
		;;
	esac
done
echo '-- smbx loaded?'
if [ -d /sys/module/qcom_smbx ]; then
	echo 'qcom_smbx: loaded'
	for p in /sys/module/qcom_smbx/parameters/*; do printf '  %s=' "$(basename "$p")"; head -c 120 "$p"; echo; done
	md5sum /sys/module/qcom_smbx/../ 2>/dev/null || true
else
	echo 'qcom_smbx: not loaded'
fi
echo '-- properties of every charger-like psy'
for p in /sys/class/power_supply/*/; do
	n=$(basename "$p")
	case "$n" in
	battery*|*bms*|bq27z561*) continue ;;
	esac
	for attr in input_current_limit current_max charge_behaviour status online usb_type; do
		[ -e "$p$attr" ] && printf '%-28s %-22s %s\n' "$n" "$attr" "$(cat "$p$attr" 2>/dev/null)"
	done
done
echo '-- modprobe/load config that may arm a write gate'
grep -r . --exclude='*.bak*' /etc/modprobe.d/ /etc/modules-load.d/ 2>/dev/null || true
echo '-- loaded power modules'
grep -e '^qcom_' -e '^smb' -e 'charger' /proc/modules || echo '(none)'
echo '== end =='