# GamesLocal gameplay review — 2026-12-05

Starting point: `9354915` on `feature/world-class-ui-v2`.
The original Flutter suite passed 286 tests. These fixes add regression cases
which interact with game widgets and verify observable outcomes rather than
assuming that a route or source string makes gameplay work.

| Game | Reproduced issue and fix | Behavioral verification |
| --- | --- | --- |
| Penalty football | A cancelled aiming gesture could fire a shot. The final tracked pointer cancellation now clears intent, while cancelling a secondary pointer preserves a valid drag. | No flight/send on cancelled gestures; valid releases locally, on LAN and on Internet. |
| XO | An old bot reply could act in a new round; some score labels showed a literal placeholder. | Reset, mode switch and disposal during bot delay; actual score and compact portrait/landscape UI. |
| Checkers | A scheduled black move or chained capture could outlive reset or switching modes. | Reset during thinking and during chained captures; normal delay and rules tests. |
| Domino | Delayed bot and network callbacks outlived their round/screen; a blocked network round could end on only one device. | Bot opening/restart/pop, canonical opening sync, blocked play/draw/pass on both peers, duplicate seed, synced reset, client score perspective; four-player rules checked separately. |
| Chess | Robot mode did not allow safe undo, and its status overflowed on compact screens. | Pending bot undo restores the human turn; completed exchange undo restores both moves; normal local/network turn and reset checks. |
| Sarraqa | A bot reply from the previous deal could play in a new deal; peers could play before receiving the same deal. | Replaced-round bot test, matching seeded hands and table across linked peers, four actual touch targets at 320 points and enlarged text. |
| Hand 51 | Leaving the game with robot work pending left a live timer. | Pending-turn disposal; actual 20-card scrolling and endpoint selection, with original meld/scoring fixtures. |
| Air hockey | Resetting a score could appear as an opponent goal; an old timer could hide a newer banner. | Real score reset and overlapping goal banners; physics, controls and five-goal behavior covered by focused suites. |
| Fuel Plane | Backgrounding with a held drag could keep boost on; the lobby implied a same-device match. | Held boost clears after loss of focus; start/move/fuel/score, simulated co-op/versus and compact layout. |
| Retro Road | Solo simulation advanced in the background; the lobby implied a same-device match. | Clock/timer freeze and resume; six weather conditions, steering, collision and simulated host/guest checks. |
| Name Animal Object | An old grace timer could end the next round; the keyboard could hide submission. | Rapid next round, disposal, normal grace/scoring, scroll and submit real Arabic text. |
| Sheikh Beard | Cancelled touches could spend a turn; final screen still announced the next turn. | Cancelled/accepted touches, full-board win and tie, winner names in a mixed QR/native roster, existing scoring fixtures. |
| Dots Boxes | Same shared input and result issues as Sheikh Beard. | Cancelled/accepted touches, full-board win and tie, mixed QR/native winner names with original scoring. |

All 13 production lobbies have a widget check at 320 × 640 logical points, RTL,
and 1.3× text scale. A separate TCP loopback smoke test checked room creation,
Arabic roster, match start, state request and seed delivery. These are not
physical Android or two-device network sessions. Browser-driven LAN play and a four-player domino match were
not tested end-to-end on physical devices. Network schema and game scoring were
kept; synchronization fixes use existing message keys.

The seed-only Domino wire protocol does not restore an in-progress match after
a full reconnection. Chess reset and moves have no shared generation marker;
a simultaneous cross-device reset and move may still require restarting the match.

## Motion, rendering and feedback follow-up

- **Retro Road:** Cars are projected three-dimensional meshes with independent
  chassis, cabin, wheels and ground shadows. The contact plane and competitive
  network controls stay unchanged. Solo steering responds in elapsed seconds,
  with momentum, weather grip, body banking and continuous contact along the
  lane-change path. The final authoritative match state is sent even on an odd
  update. The engine playback rate follows race speed without restarting the
  loop; the finish cue is sent once from the local player's perspective.
  Actual raster captures were checked across three screen sizes and six weather
  conditions; the lane input, collision and final state have behavior tests.
- **Football:** A keeper dive requires a confirmed tap from the active input
  lifetime. The ball remains parked before launch, with a single kick cue at
  contact and a single goal/save/post/miss cue at arrival.
- **Hockey:** Separating wall correction no longer sounds like a bounce; a true
  two-axis corner impact dispatches one feedback event. Existing LAN message
  fields are unchanged and do not transport wall-impact audio to guests.
- **Fuel Plane:** Swept relative contact keeps a fast projectile from passing
  through a target on a long frame. It produces one hit and its effects. Boost
  and release update the running engine playback rate without restarting it.

Audio event ordering and playback-rate requests were verified through mocked
platform audio and haptic channels. Physical speaker latency and playback-rate
support on individual devices were not measured.

## Fuel warning and reserves

Fuel now has green (>50%), yellow (>25% through 50%) and red (25% or below)
states. At the red threshold, an audible two-note alarm repeats every three
seconds while the player is still flying and sound is enabled. Refilling
above the threshold, pausing, muting, ending the flight or leaving the screen
cancels it. A new low-fuel incident rearms the alarm. When the solo tank runs
empty, the plane explodes once, consumes one life and shows why it was lost.
Each stage cleared in solo play grants one life; versus/co-op rules and
network messages are unchanged. The behavioral test checks the actual gauge
colors, audio dispatch cadence, pause/mute/refill, explosion, and retry;
the campaign engine test verifies one life for a completed stage.
