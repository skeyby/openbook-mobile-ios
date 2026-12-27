#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=.build/appstore
mkdir -p "$work"
xcrun swiftc AppStore/Scripts/Render.swift -o "$work/render"
"$work/render" "${1:-AppStore/1.0.0/Captures}" "${2:-$work/Screenshots}"
