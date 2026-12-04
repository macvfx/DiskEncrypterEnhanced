#!/bin/bash
# One SimpleMDM attribute: identifies the approved 2.4.13 NO-ERASE payload.
export LC_ALL=C
script='/Library/Application Support/Custom/DiskEncrypter_Enhanced.sh'
expected='48e2aa8a7ddcbfe54ac4c7204c3e595ce6277836855ef6039645d26f93e94746'
if [[ ! -e "$script" && ! -L "$script" ]]; then
    printf 'missing\n'
elif [[ -L "$script" ]]; then
    printf 'symlink-review\n'
elif [[ ! -f "$script" || ! -r "$script" ]]; then
    printf 'unreadable\n'
else
    hash=$(/usr/bin/shasum -a 256 "$script" 2>/dev/null | /usr/bin/awk '{print $1}')
    if [[ "$hash" == "$expected" ]]; then
        printf 'verified-2.4.13-no-erase\n'
    elif [[ "$hash" =~ ^[0-9a-f]{64}$ ]]; then
        printf 'unrecognized-%s\n' "$hash"
    else
        printf 'unknown\n'
    fi
fi
exit 0
