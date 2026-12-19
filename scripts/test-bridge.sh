#!/bin/sh
# Builds Stockfish + the bridge for this machine and checks that UCI works through it (needs scripts/fetch-stockfish.sh first).
set -e
cd "$(dirname "$0")/.."
OUT=${TMPDIR:-/tmp}/sf-bridge-test
SRC=ThirdParty/Stockfish/src
FILES=$(find $SRC -name "*.cpp" ! -name main.cpp)
${CXX:-c++} -std=c++20 -O2 -DNDEBUG -DNNUE_EMBEDDING_OFF -DSF_NO_SHM -DUSE_POPCNT -I$SRC -IChessScan/Engine \
  $FILES ChessScan/Engine/sf_bridge.cpp -x c scripts/sf_bridge_test.c -x none -lpthread -o "$OUT"
"$OUT" "$PWD/$(ls ChessScan/Resources/*.nnue | head -1)"
