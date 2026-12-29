# Stealth Mode interaction research

The goal is to follow a practice game in ordinary English. A player should be able to describe a move without naming a square, answering a yes/no question, or touching the board on every turn. Use engine assistance in settings that allow it. [FIDE’s rules for players](https://fpl.fide.com/for-players/) prohibit outside advice during competitive play.

## Evidence and design choices

These are design recommendations for Knightline. The cited studies tested other dialogue tasks. They do not establish how accurately an iPhone can follow a chess game.

| Evidence | Recommendation for Knightline |
| --- | --- |
| [Google’s conversation design guidance](https://developers.google.com/assistant/conversation-design/confirmations) describes how the next response can acknowledge an interpretation and how a person can correct a detail in one turn. | When a final description clearly identifies one legal move, show the move and continue. Keep Undo available. Accept a correction such as “Actually, the other knight” against the relevant position. |
| [Testoni and Fernández](https://aclanthology.org/2024.eacl-long.16/) found that model uncertainty differed from human uncertainty. [Mazuecos et al.](https://aclanthology.org/2020.alvr-1.4/) evaluated individual questions by whether they eliminated alternatives. | Keep the legal moves that fit. Prefer short, observable distinctions that split this set. If a detail is true of every candidate, leave it out. A follow-up should narrow the set or replace a mistaken description. |
| [Apple’s SpeechAnalyzer session](https://developer.apple.com/videos/play/wwdc2025/277/) explains how later results can replace volatile text. [Ganesan et al.](https://aclanthology.org/2021.acl-short.14/) studied how several possible transcripts can inform interpretation. | Compare the moves implied by the transcripts. Preserve uncertainty when alternatives disagree. A pause in speech, an isolated “yes,” and a model’s legal guess are each insufficient evidence to advance the board. |
| [Apple’s feedback guidelines](https://developer.apple.com/design/human-interface-guidelines/feedback) favor inline status for routine updates. [App Review Guideline 2.5.14](https://developer.apple.com/app-store/review/guidelines/#software-requirements) requires consent and clear indication of microphone use. | Make Stealth Mode easy to find and start deliberately. Keep a readable listening state, a stop control, and a silent way to resolve ambiguity alongside the board. |

## A coordinate-free test case

From the starting position, “You brought your knight out” leaves four legal moves. “Toward the middle” leaves two. “The king’s knight” singles out the move from g1 to f3. Try those details in either order, as one sentence, and as separate turns. Repeat with the board flipped. Left and right should follow the view, while king’s side and queen’s side should keep their chess meanings. [FIDE describes starting positions and knight movement in Articles 2 and 3](https://handbook.fide.com/chapter/e012023).

If both candidate knights can capture the same piece, naming that victim again provides no new information. Offer the origins as a visual choice or use an attribute that actually distinguishes them. If the player says nothing, keep the position unchanged.

## Audio boundaries

Apple’s [speech transcriber works locally after model installation](https://developer.apple.com/videos/play/wwdc2025/277/). The legacy [on-device request flag](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition) only works when the recognizer supports it. Check that capability before capture and surface an unavailable state if necessary.

Apple recommends [pausing playback when headphones disconnect](https://developer.apple.com/documentation/avfaudio/responding-to-audio-route-changes). Check all active outputs at startup, before synthesis, after interruptions, and on route changes. [Apple’s port types](https://developer.apple.com/documentation/avfaudio/avaudiosession/port) distinguish wired headphones from AirPlay, HDMI, car audio, and Bluetooth profiles. A Bluetooth profile alone cannot establish who can hear the sound. Show the active output and provide a silent option.

## Repeatable evaluation

1. Replay a fixed line from both colors. Compare the position after each exchange with the intended line. Track wrong moves, unresolved turns, extra utterances, and requests for coordinates or spoken approval separately.
2. Re-run with a partial transcript that changes, conflicting alternatives, unrelated conversation, an edit during clarification, and undo followed by a different move. Save each failure as a text regression case and replay the whole set after each change.
3. On a physical phone, compare wired and Bluetooth headsets, the built-in speaker, and silent operation. Disconnect during a cue, return from a call, and test offline after setup. Record any unintended playback, false advances, and time to the next correct cue. Text tests alone cannot establish these results.
