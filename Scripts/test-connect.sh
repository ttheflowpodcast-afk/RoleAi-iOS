#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat RoleAi/AudioReadPlan.swift RoleAi/ConnectWire.swift Tests/ConnectPCMTests.swift > "$tmp/ConnectPCMTests.swift"
swift -swift-version 6 -strict-concurrency=complete -warnings-as-errors "$tmp/ConnectPCMTests.swift"
cat RoleAi/AudioReadPlan.swift RoleAi/ConnectWire.swift RoleAi/ConnectCrypto.swift Tests/ConnectCryptoTests.swift > "$tmp/ConnectCryptoTests.swift"
swift -swift-version 6 -strict-concurrency=complete -warnings-as-errors "$tmp/ConnectCryptoTests.swift"
