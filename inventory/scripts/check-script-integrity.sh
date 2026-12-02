#!/bin/bash
# One SimpleMDM attribute: identifies the approved 2.4.12 NO-ERASE payload.
export LC_ALL=C
script='/Library/Application Support/Custom/DiskEncrypter_Enhanced.sh'
expected='6c669bfc6dd0fd8116baa0b05c3611b8a72ba79d395dc96b09cf0c5e0f3aefd8'
if [[ ! -e "$script" && ! -L "$script" ]]; then
    printf 'missing\n'
elif [[ -L "$script" ]]; then
    printf 'symlink-review\n'
elif [[ ! -f "$script" || ! -r "$script" ]]; then
    printf 'unreadable\n'
else
    hash=$(/usr/bin/shasum -a 256 "$script" 2>/dev/null | /usr/bin/awk '{print $1}')
    if [[ "$hash" == "$expected" ]]; then
        printf 'verified-2.4.12-no-erase\n'
    elif [[ "$hash" =~ ^[0-9a-f]{64}$ ]]; then
        printf 'unrecognized-%s\n' "$hash"
    else
        printf 'unknown\n'
    fi
fi
exit 0
