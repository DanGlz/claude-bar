#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
swiftc -swift-version 5 Sources/Protocol.swift Sources/Session.swift Tests/main.swift -o .build/check
.build/check "$@"
