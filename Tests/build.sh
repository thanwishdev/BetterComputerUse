#!/bin/sh
# build.sh <source.swift> <program>: builds a test window that stays under the desktop picture. Every test window must be built with this.
D=$(mktemp -d) && cat "$(dirname "$0")/target/hide.swift" "$1" > "$D/main.swift" && swiftc -O "$D/main.swift" -o "$2"; R=$?; rm -rf "$D"; exit $R
