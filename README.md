<p align="center">
  <img src="Knightline/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="100" alt="Knightline app icon">
</p>
<h1 align="center">Knightline</h1>
<p align="center"><strong>Play by ear.</strong> A voice-first chess practice app for iPhone and iPad.</p>
<p align="center">Swift 6 · SwiftUI · iOS 17+ · On-device analysis</p>

**Stealth Mode** follows a chess game in conversational English. Describe a reply like “You mirrored me” and hear a short suggestion through headphones. You can keep the board out of view while listening, enter moves by touch, or turn off spoken audio altogether. Use Knightline for study and games where assistance is agreed.

<img align="right" src="Docs/Stealth-Home.png" width="224" alt="Knightline home screen showing Stealth Mode, New board and Scan a board">

## What a turn sounds like

> **Knightline** · King pawn, two forward.<br>
> **You** · Oh, you copied my move.

Knightline previews your suggested move, then checks the opponent’s reply against that position. A clear, final description advances both moves together. You never have to recite square coordinates or say “yes.”

| If they… | Try saying… |
| --- | --- |
| Open with a central pawn | “You pushed your king’s pawn two.” |
| Develop a knight | “Your left knight went toward the middle.” |
| Advance the same piece | “You pushed that pawn again.” |
| Make a capture | “Your dark bishop took my knight.” |
| Recapture | “You took it back.” |
| Pin a knight | “Now your dark bishop is pinning my knight.” |
| Block a check | “You blocked that check with the knight on the left.” |
| Castle kingside | “You castled short.” |

If more than one legal move fits, add a detail or tap a choice. In the [Opera Game](Tests/GameTranscripts.swift), the same knight can block a check on two different squares. “Just one step forward” picks the right one. Turn off **Read short choices aloud** to keep follow-ups on screen. A tentative interpretation stays on screen until you select it or describe the move more clearly.

<br clear="right">

## Start a game

1. Choose **Set up Stealth Mode** and your color. White opens a new game. If you play Black, start with White’s move.
2. Choose your input and output. **Voice input** uses the microphone. Switch it off for tap and drag controls. **Headphone audio** reads recommendations. Switch it off for silent play.
3. Play the suggestion, then describe or enter their reply. **Undo** lets you re-enter the last reply. To correct a detail directly, try “I meant the queen pawn two” or “I meant only one.”

**Repeat**, **scratch that**, **take that back** and **stop listening** are optional voice controls. With voice and headphone audio active, the eye button hides the board and move text while keeping the microphone status, pause and stop controls visible.

If the suggested move ends the game, Knightline records it when the last cue finishes or appears in silent mode. Listening stops automatically. **Undo** returns you to the position before that move.

### Audio and privacy

- English recognition runs on device when supported. Apple’s speech assets may require an initial download. The app does not save audio or transcripts.
- Check the named Bluetooth output before selecting it. Bluetooth can also route to a shared speaker. Knightline checks the output before speaking and pauses when it changes. iOS controls the physical route and notification timing.
- Keep the app in the foreground. The screen stays awake during an active session. Pausing or stopping releases the microphone and restores the prior auto-lock setting.

### Analyze a position

**New board** opens the board editor, engine suggestions, outcome estimates and mate alerts. **Scan a board** accepts a photo or screenshot. Review the reconstructed position, correct any pieces and set the turn, then tap the headphones to start Stealth Mode.

## Build and run

Open the project in Xcode 27 or later. No third-party package manager or API key is required.

```sh
git clone https://github.com/watermelon-elite/Knightline-Stealth.git
cd Knightline-Stealth
open Knightline.xcodeproj
```

Select the **Knightline** scheme and an iOS 17+ device or simulator. For a physical device, select a team and a unique bundle identifier in **Signing & Capabilities**. The optional, untracked `Signing.local.xcconfig` can hold your `DEVELOPMENT_TEAM` setting. Try touch input and silent output on a simulator. Use an iPhone to check speech accuracy, interruptions and headset routing.

### Run the regression suite

```sh
./Tests/run.sh
```

The suite plays **12 games to checkmate**, six as White and six as Black. Four [recorded lines](Tests/GameTranscripts.swift) are replayed from both sides. In four [engine games](Tests/EngineGameTests.swift), Knightline chooses its own moves at a fixed search depth of one for reproducibility.

Across those fixtures, 112 of 118 replies resolve on the first remark. Six need one extra detail. The [test harness](Tests/FullGameTests.swift) checks each position, rejects requests for spoken approval and tests background speech while a choice is pending. These tests start with text at the speech recognizer’s output. Use a physical iPhone to check recognition, headset routing and interruptions.

### Scanner model

Scanning uses [ChessQ Lite V6 by Joël Seytre](https://huggingface.co/joelseytre/chessq-lite). The first scan offers a 63 MB download. Standard boards, voice sessions and chess analysis do not require the scanner. Photos are processed locally.

The weights are distributed separately under [PolyForm Noncommercial 1.0.0](https://huggingface.co/joelseytre/chessq-lite/blob/main/LICENSE). For an offline development build, verify the [pinned Core ML release](https://huggingface.co/joelseytre/chessq-lite/blob/c1282a7ccef046aa82b7d44a26cb8e29d991e4c1/cq-vit-s-644-v6-seed1-coreml-fp16-r1.json) and place the unpacked package at `Knightline/ChessQ-Lite-V6-e8ea35.mlpackage`.

## Design notes

[Voice interaction research](Stealth-Interaction-Research.md) · [Speech implementation and device test plan](Stealth-Mode-Research.md) · [Board recognition](Board-Recognition-Research.md)
