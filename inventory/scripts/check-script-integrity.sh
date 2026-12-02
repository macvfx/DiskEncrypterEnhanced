#!/bin/bash
# One SimpleMDM attribute: identifies the approved 2.4.11 NO-ERASE payload.
export LC_ALL=C
script='/Library/Application Support/Custom/DiskEncrypter_Enhanced.sh'
expected='30e10e6ba77ac3616c53061825f11c3507700847a7d7116d75e646ff77884d46'
if [[ ! -e "$script" && ! -L "$script" ]]; then
    printf 'missing\n'
elif [[ -L "$script" ]]; then
    printf 'symlink-review\n'
elif [[ ! -f "$script" || ! -r "$script" ]]; then
    printf 'unreadable\n'
else
    hash=$(/usr/bin/shasum -a 256 "$script" 2>/dev/null | /usr/bin/awk '{print $1}')
    if [[ "$hash" == "$expected" ]]; then
        printf 'verified-2.4.11-no-erase\n'
    elif [[ "$hash" =~ ^[0-9a-f]{64}$ ]]; then
        printf 'unrecognized-%s\n' "$hash"
    else
        printf 'unknown\n'
    fi
fi
exit 0
