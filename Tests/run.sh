#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/knightline-tests.XXXXXXXX")
trap 'rm -f "$work/tests"; rmdir "$work"' EXIT

xcrun swiftc -swift-version 6 -O -whole-module-optimization \
    Knightline/Position.swift Knightline/ChessEngine.swift Knightline/Study.swift \
    Knightline/VoiceMove.swift Knightline/VoiceChoices.swift Knightline/StealthTurn.swift \
    Tests/*.swift -o "$work/tests"
"$work/tests"
