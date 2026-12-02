#!/bin/bash
# Reads the script; never executes or sources it. Only the known hash proves 2.4.11.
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
        printf '2.4.11\n'
    else
        # The runtime banner can be stale in historical copies; do not certify it.
        version=$(/usr/bin/sed -nE 's/^[[:space:]]*log_info "Version: ([0-9]+(\.[0-9]+)+).*$/\1/p' "$script" | /usr/bin/head -1)
        if [[ "$version" =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
            printf 'unverified-%s\n' "$version"
        else
            printf 'unrecognized\n'
        fi
    fi
fi
exit 0
