# Chess Scan for iOS

The iPhone/iPad version of [Chess Scan](https://github.com/l3ok/chess-scan): photograph a chess board, read the position, and get
Stockfish's five best moves — plus learn openings, train tactics and endgames, and play other people online.
It is a port of the Android app and speaks the same online protocol, so iOS and Android players can play each other.

## What is in it

* **Scan photo** – camera or photo library, drag four corner handles onto the board, rotate so White is at the bottom, *Recognise*,
  then fix any square in the editor before analysing. (Same hand-written CNN and `piece_net.bin` as Android.)
* **Best moves** – Stockfish 19 (MultiPV 1/3/5) with numbered arrows, an evaluation bar and each line in SAN. Tap a suggestion to play it.
* **New game** – pick a side, one of 48 named openings and optionally play Stockfish at 1320–3190 Elo.
* **Edit board** – place pieces, side to move, castling, en passant.
* **Learn** – study / practise / test an opening; learned lines come back on a spaced-repetition schedule.
* **Train** – 540 tactics puzzles by theme, opening traps, endgame drills and sparring against Stockfish, find-the-best-move,
  game review, opening quizzes.
* **Online** – invite code, join by code, or quick match, via the same Cloudflare Worker server (`chess.annandale.me`).
  Invitation links of the form `chessscan://join/CODE` open the app.

Not ported: the in-app updater (an iOS app can only be updated through Xcode, TestFlight or the App Store).

## Layout

| Path | What |
| --- | --- |
| `Sources/ChessScanCore` | Everything that is not UI: rules (perft-verified), UCI client, recogniser, trainer, online protocol and the app controller. Plain Swift; builds and tests on macOS **and Linux**. |
| `Tests/ChessScanCoreTests` | 63 tests, including the same cross-checks as Android: network output equals PyTorch's, crops equal the Python training pipeline's. |
| `ChessScan/` | The SwiftUI app: views, camera/photo handling, the in-process Stockfish bridge. |
| `ChessScan/Engine/sf_bridge.cpp` | Runs Stockfish's UCI loop on a thread with `cin`/`cout` replaced by in-memory streams (iOS cannot spawn processes). |
| `ThirdParty/Stockfish` | Stockfish sources, tag `sf_19` (GPLv3), fetched by `scripts/fetch-stockfish.sh`. |
| `project.yml` | [XcodeGen](https://github.com/yonaskolb/XcodeGen) description; the `.xcodeproj` is generated, not committed. |

## Build (on a Mac)

Needs Xcode 15 or later (iOS 16+ deployment target) and XcodeGen:

    brew install xcodegen
    scripts/fetch-stockfish.sh        # downloads the 94 MB evaluation network into ChessScan/Resources (Stockfish sources are already here)
    xcodegen generate
    open ChessScan.xcodeproj

In Xcode select the *ChessScan* target → *Signing & Capabilities* → choose your Team (a free Apple ID works for installing on your own
phone), pick your device and Run. The scheme runs in Release because the engine and the recogniser are slow unoptimised.

Checks that need no Mac or phone:

    swift test                         # the core: rules, UCI, recogniser parity, trainer, online protocol parsing
    STOCKFISH_BIN=/path/to/stockfish swift test      # also runs the real-engine tests
    scripts/test-bridge.sh             # builds Stockfish + the bridge for this machine and runs a UCI session through it

## What has and has not been verified

GitHub Actions (`.github/workflows/ci.yml`) builds and tests every push on a Linux and a macOS runner:

* **Core on Linux and macOS** – 63 `swift test` tests: perft, SAN/FEN, UCI client, the trainer and controller, and the same cross-checks
  as Android (network scores equal PyTorch's, crops equal the Python training pipeline's). With a Stockfish binary, real-engine tests too.
* **The app on an iOS 18 simulator (Xcode 16)** – the SwiftUI app and the C++ Stockfish build for arm64 compile; in-app tests start the
  in-process Stockfish with its network from the app bundle and have it solve a mate in one; a UI test walks through every screen
  (main, Train menu, puzzle, drill, quiz, cards, Learn, Online, New game, Settings, Editor, Scan) and the run uploads the screenshots as an artifact.

**Not verified**: a real iPhone (camera, performance of the recogniser and engine, battery), photo recognition on a live camera image,
and the online WebSocket client against the real server (only the message parsing is tested). Signing and installing on your own device
is a manual step (see Build).

Licence: GPLv3 (`LICENSE`) because it contains Stockfish. Credits are in `NOTICE.md`.
