#!/bin/bash
# Read-only inventory for SimpleMDM Auto Attributes. Produces exactly one line.
# Does not execute DiskEncrypter, mount disks, change launchd, or read audit reasons.
# Baseline: official 2.4.12 NO-ERASE script and package LaunchDaemon.
# READY means expected installation/configuration; it is NOT a live disk test.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export LC_ALL=C

main() {
    local script='/Library/Application Support/Custom/DiskEncrypter_Enhanced.sh'
    local plist='/Library/LaunchDaemons/com.custom.diskencrypter.plist'
    local settings='/Library/Managed Preferences/com.custom.diskencrypter.plist'
    local expected_script='6c669bfc6dd0fd8116baa0b05c3611b8a72ba79d395dc96b09cf0c5e0f3aefd8'
    local expected_plist='c55caad0c57aec8d9290ec07f75f12f82bc8b7fe819b6d6fa92e366270381e47'
    local status=REVIEW version=missing receipt=none integrity=missing config=missing
    local daemon=unloaded enabled=unknown legacy=absent permissions=unknown dryrun=no
    local app=absent helper=unloaded issues='' value output disabled hash

    receipt=$(pkgutil --pkg-info com.custom.diskencrypter 2>/dev/null |
        awk '/^version: / {print $2; exit}')
    receipt=${receipt:-none}
    if [[ -r "$script" ]]; then
        # Use the runtime log banner, not the historical changelog at the top.
        version=$(sed -nE 's/^[[:space:]]*log_info "Version: ([0-9]+(\.[0-9]+)+).*$/\1/p' "$script" | head -1)
        version=${version:-unknown}
        hash=$(shasum -a 256 "$script" | awk '{print $1}')
        integrity=unrecognized
        [[ "$hash" == "$expected_script" ]] && integrity=verified-2.4.12-no-erase
    elif [[ -e "$script" ]]; then
        version=unreadable
        integrity=unreadable
    fi
    if [[ -r "$plist" ]]; then
        hash=$(shasum -a 256 "$plist" | awk '{print $1}')
        config=custom
        [[ "$hash" == "$expected_plist" ]] && config=verified
    fi

    output=$(launchctl print system/com.custom.diskencrypter 2>&1)
    if [[ $? -eq 0 ]]; then
        daemon=loaded
        if ! printf '%s\n' "$output" | grep -Fqx "$(printf '\t')program = $script"; then
            daemon=loaded-other-program
        fi
    elif ! printf '%s' "$output" | grep -q 'Could not find service'; then
        daemon=unknown
    fi
    disabled=$(launchctl print-disabled system 2>/dev/null)
    if [[ $? -eq 0 ]]; then
        enabled=yes
        printf '%s\n' "$disabled" | grep -Eq '"com\.custom\.diskencrypter"[[:space:]]*=>[[:space:]]*(true|disabled)' && enabled=no
    fi
    if launchctl print system/com.custom.diskencrypter.volumewatcher >/dev/null 2>&1; then
        legacy=loaded
    elif [[ -e /Library/LaunchDaemons/com.custom.diskencrypter.volumewatcher.plist ]]; then
        legacy=installed
    fi

    permissions=basic-ok
    for value in '/Library/Application Support/Custom' "$script" "$plist"; do
        if [[ -L "$value" || ! -e "$value" ]]; then
            permissions=review
            continue
        fi
        output=$(stat -f '%u %Lp' "$value" 2>/dev/null)
        local owner=${output%% *} mode=${output##* }
        if [[ "$owner" != 0 || ! "$mode" =~ ^[0-7]{3,4}$ ]]; then
            permissions=review
        elif (( (8#$mode & 8#022) != 0 )); then
            permissions=review
        fi
    done
    if [[ -e "$settings" ]]; then
        if ! plutil -lint "$settings" >/dev/null 2>&1; then
            dryrun=unknown
        else
            value=$(/usr/libexec/PlistBuddy -c 'Print :dryRun' "$settings" 2>/dev/null)
            [[ "$value" == yes ]] && dryrun=yes
        fi
    fi
    if [[ -r '/Applications/Disk Encrypter Access.app/Contents/Info.plist' ]]; then
        value='/Applications/Disk Encrypter Access.app/Contents/Info.plist'
        app="$(plutil -extract CFBundleShortVersionString raw -o - "$value" 2>/dev/null)+$(plutil -extract CFBundleVersion raw -o - "$value" 2>/dev/null)"
    fi
    launchctl print system/com.macvfx.DiskEncrypterAccess.Helper >/dev/null 2>&1 && helper=loaded

    [[ "$version" != 2.4.12 ]] && issues="${issues}script,"
    [[ "$receipt" != 2.4.12 ]] && issues="${issues}receipt,"
    [[ "$integrity" != verified-2.4.12-no-erase ]] && issues="${issues}hash,"
    [[ "$config" != verified ]] && issues="${issues}config,"
    [[ "$daemon" != loaded ]] && issues="${issues}daemon,"
    [[ "$enabled" != yes ]] && issues="${issues}disabled,"
    [[ "$legacy" != absent ]] && issues="${issues}legacy,"
    [[ "$permissions" != basic-ok ]] && issues="${issues}permissions,"
    [[ "$dryrun" != no ]] && issues="${issues}dryrun,"
    if [[ -z "$issues" ]]; then status=READY; issues=none; fi
    printf 'status=%s;script=%s;receipt=%s;hash=%s;daemon=%s;enabled=%s;config=%s;legacy=%s;permissions=%s;dryrun=%s;access=%s;helper=%s;issues=%s;checked=%s\n' \
        "$status" "$version" "$receipt" "$integrity" "$daemon" "$enabled" "$config" "$legacy" "$permissions" "$dryrun" "$app" "$helper" "${issues%,}" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
}

main
exit 0
