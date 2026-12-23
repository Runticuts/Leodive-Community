#!/bin/bash
set -eu
cd "$(dirname "$0")"
if test -f ../Store/Logic/GuideRequest.swift; then
  mkdir -p Shared
  cp ../Store/Logic/{GuideRequest,Navigation,Plan}.swift ../Store/UI/{Voice.swift,PrivacyInfo.xcprivacy} ../Core/AgentLoop/Sources/AgentLoop/Calculation.swift ../LICENSE ../Store/Attribution.txt Shared/
fi
test -f Shared/Calculation.swift
xcrun swift CommunityIcon.swift
xcodegen generate
