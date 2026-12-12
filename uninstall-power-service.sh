#!/bin/sh
# Remove only the paired service. Leave the GUI, user data, and the system
# power preference alone. A recovery marker must always be handled first.
set -eu
[ "$(/usr/bin/id -u)" = 0 ] || { echo "Run as administrator." >&2; exit 1; }
label=io.github.homekevin001.BLEUnlockAwake.Power
marker="/private/var/db/$label.active"
plist="/Library/LaunchDaemons/$label.plist"
helper="/Library/PrivilegedHelperTools/$label"
if [ -e "$marker" ]; then
    echo "End the lid session and allow the power service to finish recovery first." >&2
    exit 1
fi
if /bin/launchctl print "system/$label" >/dev/null 2>&1; then
    /bin/launchctl bootout "system/$label"
fi
if [ -e "$marker" ]; then
    /bin/launchctl bootstrap system "$plist"
    echo "Recovery is pending. Quit BLEUnlock Awake and wait before trying again." >&2
    exit 1
fi
/bin/rm -f "$helper" "$plist"
if /usr/sbin/pkgutil --pkg-info "$label" >/dev/null 2>&1; then
    /usr/sbin/pkgutil --forget "$label"
fi
