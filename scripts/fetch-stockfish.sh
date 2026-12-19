#!/bin/sh
# Fetches the Stockfish sources (GPLv3) and the evaluation network the app runs in-process.
# iOS cannot start child processes, so Stockfish is compiled into the app (see ChessScan/Engine/sf_bridge.cpp).
set -e
cd "$(dirname "$0")/.."
TAG=${1:-sf_19}
NET=nn-1a298aa575a0.nnue   # must match EvalFileDefaultName in src/evaluate.h of the tag above
TMP=$(mktemp -d)
git clone -q --depth 1 --branch "$TAG" https://github.com/official-stockfish/Stockfish.git "$TMP/sf"
rm -rf ThirdParty/Stockfish
mkdir -p ThirdParty/Stockfish
cp -R "$TMP/sf/src" ThirdParty/Stockfish/src
rm -rf ThirdParty/Stockfish/src/universal ThirdParty/Stockfish/src/main.cpp.orig
cp "$TMP/sf/Copying.txt" "$TMP/sf/AUTHORS" ThirdParty/Stockfish/
# iOS apps may not use POSIX shared memory; Stockfish then falls back to ordinary memory for the network.
sed -i.bak 's/|| defined(__APPLE__) || defined(__FreeBSD__)/|| (defined(__APPLE__) \&\& !defined(SF_NO_SHM)) || defined(__FreeBSD__)/' ThirdParty/Stockfish/src/shm.h && rm -f ThirdParty/Stockfish/src/shm.h.bak
grep -q SF_NO_SHM ThirdParty/Stockfish/src/shm.h || echo "warning: shm.h patch did not apply (harmless if the build works)" >&2
mkdir -p ChessScan/Resources
curl -fL -o "ChessScan/Resources/$NET" "https://data.stockfishchess.org/nn/$NET"
rm -rf "$TMP"
echo "Stockfish $TAG sources in ThirdParty/Stockfish, network ChessScan/Resources/$NET ($(du -h ChessScan/Resources/$NET | cut -f1))"
