#!/bin/bash
# One short SimpleMDM attribute: the installed DiskEncrypter version and
# whether its LaunchDaemon is loaded, for example "2.4.11 loaded".
# Read-only: never executes or sources DiskEncrypter. The version comes from
# the installed script's own banner, so it is a report, not proof; use
# de_script_integrity to check the bytes are the approved ones.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export LC_ALL=C

script='/Library/Application Support/Custom/DiskEncrypter_Enhanced.sh'
version=''

if [[ -L "$script" ]]; then
    version='symlink-review'
elif [[ -f "$script" && -r "$script" ]]; then
    version=$(sed -nE 's/^[[:space:]]*log_info "Version: ([0-9]+(\.[0-9]+)+).*$/\1/p' "$script" | head -1)
    [[ "$version" =~ ^[0-9]+(\.[0-9]+)+$ ]] || version='unknown'
elif [[ -e "$script" ]]; then
    version='unreadable'
else
    # A package receipt with no script means a broken or partly removed install
    receipt=$(pkgutil --pkg-info com.custom.diskencrypter 2>/dev/null | awk '/^version: / {print $2; exit}')
    [[ "$receipt" =~ ^[0-9]+(\.[0-9]+)*$ ]] && version="receipt-$receipt-no-script"
fi

state='not-loaded'
if launchctl print system/com.custom.diskencrypter >/dev/null 2>&1; then
    state='loaded'
elif launchctl print system/com.custom.diskencrypter.volumewatcher >/dev/null 2>&1; then
    # The old manual install's job name
    state='loaded-legacy'
fi

if [[ -z "$version" && "$state" == 'not-loaded' ]]; then
    printf 'not-installed\n'
else
    printf '%s %s\n' "${version:-no-script}" "$state"
fi
exit 0
