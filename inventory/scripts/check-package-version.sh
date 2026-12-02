#!/bin/bash
# One SimpleMDM attribute: package receipt only, not script integrity or service health.
export LC_ALL=C
output=$(/usr/sbin/pkgutil --pkg-info com.custom.diskencrypter 2>/dev/null)
if [[ $? -ne 0 ]]; then
    printf 'missing\n'
else
    version=$(printf '%s\n' "$output" | /usr/bin/awk '/^version: / {print $2; exit}')
    if [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
        printf '%s\n' "$version"
    else
        printf 'unknown\n'
    fi
fi
exit 0
