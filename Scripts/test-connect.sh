#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat RoleAi/AudioReadPlan.swift RoleAi/ConnectWire.swift Tests/ConnectPCMTests.swift > "$tmp/ConnectPCMTests.swift"
swift -swift-version 6 -strict-concurrency=complete -warnings-as-errors "$tmp/ConnectPCMTests.swift"
cat RoleAi/AudioReadPlan.swift RoleAi/ConnectWire.swift RoleAi/ConnectCrypto.swift Tests/ConnectCryptoTests.swift > "$tmp/ConnectCryptoTests.swift"
swift -swift-version 6 -strict-concurrency=complete -warnings-as-errors "$tmp/ConnectCryptoTests.swift"
cat RoleAi/AudioReadPlan.swift RoleAi/ConnectWire.swift RoleAi/ConnectCrypto.swift RoleAi/ConnectSender.swift Tests/ConnectLoopbackTests.swift > "$tmp/ConnectLoopbackTests.swift"
python3 - "$tmp/ConnectLoopbackTests.swift" <<'PY'
import subprocess,sys
subprocess.run(["swift","-swift-version","6","-strict-concurrency=complete","-warnings-as-errors",sys.argv[1]],check=True,timeout=75)
PY
