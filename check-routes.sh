#!/bin/bash
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -f "$work/checks"; rmdir "$work"' EXIT
swiftc -O Shared/{Calculation,GuideRequest,Navigation,Plan}.swift Sources/VoiceRoute.swift Tests/Routes.swift -o "$work/checks"
"$work/checks"
