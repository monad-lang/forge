# Mo Venture: soundtrack and sound effects

This is the sound design proposal. The game already plays a **placeholder**
version of all of it, synthesized in the browser (`web/audio.js`, no asset
files). Recorded assets can replace any piece of it later without touching
the game: the game only names events (`jump`, `spark`, …) and the music for
the screen (`skyway`, `menu`, …).

## Direction

Mo Venture is two small animal heroes hopping across floating islands under
a starry sky. The music should be:

- **light, bright and bouncy**, never tense. Even the harder levels stay
  playful: the challenge is in the platforms, not in the score;
- **chiptune-adjacent but warm**: square and triangle leads with soft
  low-passed pads. Think Kirby or A Hat in Time, recorded on a small synth
  and a glockenspiel, rather than 8-bit purism;
- **made of short loops** (60–90 s) that loop without a seam. A level takes
  2–5 minutes, and long loops tire on repeat less than short ones;
- **spacious**: the sky behind the islands is space, so a touch of reverb
  and airy pads under the bright lead.

Mix target: music around −20 LUFS integrated, effects peaking about 6 dB
above the music bed. Music **ducks** (−10 dB, 1.5 s) under the goal fanfare.

## Music

| Track | Where | Tempo / key | Mood and instrumentation |
|---|---|---|---|
| `menu` | start screen | 84 BPM, A major | Calm, twinkly. Music box, sine pads, sparse glockenspiel. Sets the space mood. |
| `skyway` | Skyway | 112 BPM, C major | The theme. Bouncy square lead, plucked bass, light hats. I–V–vi–IV. |
| `clouds` | Cloud Steps | 100 BPM, F major | Floaty: triangle lead with long tails, airy pads, half-time feel. |
| `docks` | Drift Docks | 96 BPM, D dorian | A gentle sway, 6/8 or a swung 4/4. Marimba and soft accordion pad. |
| `spire` | Sun Spire | 124 BPM, A minor | Driving but sunny: arpeggiated lead, four-on-the-floor kick. The "final level" energy. |
| `vines` | Vine Wall | 104 BPM, E dorian | Jungle-lite: woodblocks, kalimba, a lead with a little vibrato. |
| `bricks` | Brick Yard | 116 BPM, G major | Clockwork and playful: pizzicato, a wobbly square lead, clicks on the off-beats. |
| *(stinger)* | goal reached | — | A 2 s fanfare in the level's key. The current placeholder is the `goal` effect. |

**Sourcing.**
- **Commission:** brief a composer with this table, asking for loopable stems (lead, bass, pad, drums) so the game can thin the mix when paused.
- **CC0 or royalty-free starting points:** OpenGameArt's "chiptune" and "platformer" tags (filter for CC0), Kenney's music jingles, and freesound.org loops (filter for CC0).
- Keep the per-level mood. A single track for every level would flatten the campaign.

## Sound effects

| Event | When the game sends it | Character | Placeholder (`web/audio.js`) | Source suggestion |
|---|---|---|---|---|
| `jump` | the player leaves the ground | short, springy "boing" | square sweep 280→560 Hz, 0.12 s | Kenney *Interface/Digital* or a jaw-harp pluck |
| `double_jump` | the air jump | higher boing plus a sparkle | square 420→840 Hz with a 1.7 kHz ping | same family as `jump`, pitched up |
| `land` | touching down | soft thud | low-passed noise plus 120→60 Hz sine | footstep on grass (freesound CC0), very short |
| `dash` | the air dash | whoosh | band-pass noise sweep 0.6→3.2 kHz | cloth/air whoosh |
| `spark` | a spark is collected | bright two-note chime | sine E6→A6 | glockenspiel or bell hit |
| `checkpoint` | a checkpoint lights up | rising four-note arpeggio | triangle C–E–G–C | toy xylophone |
| `goal` | the goal | fanfare (music ducks) | triangle arpeggio over a sine chord | brass or synth jingle, 2 s |
| `slam` | Xiaozhu's slam lands | heavy thump | sine 110→40 Hz plus noise | kick drum plus a dirt impact |
| `spin` | Xiaomao's spin | quick whirl | triangle 500↔1200 Hz | whoosh with a pitch wobble |
| `crate_break` | a crate breaks | wooden crunch | band-pass noise crackle | wood crate smash (CC0 packs) |
| `switch` | a switch is tripped | mechanical click-click | two square blips | lever click |
| `gate_open` | a gate sinks | rising grind | saw sweep 110→440 Hz | stone slide, short |
| `fall` | falling off the level | descending slide whistle | sine 700→120 Hz | slide whistle |
| `zap` | touching a hazard bar | electric buzz | saw 240→120 Hz plus high noise | electric spark |
| `crumble` | crumbling ground falls | sandy rumble | low-passed noise 0.45 s | gravel pour |
| `swap` | the hero swap | two cheerful blips | square 660→990 Hz | UI "pop" |

Later, worth adding: footsteps while running (grass, stone, wood by platform kind), the moving platforms' creak, a mover's arrival "clunk", the companion's little "hup" when it jumps, and UI clicks on the start screen.

## In the game

- **Settings.** Effects and music each have an on/off switch in the ☰ menu. They are remembered in the browser (`forge.sound`, `forge.music` in localStorage).
- **Autoplay.** Browsers start audio only after a tap or key press; the start screen's Play counts.
- **Pausing.** Music keeps playing on the start screen (`menu`) and pauses with the in-game menu.
- **The finish.** Reaching the goal plays the `goal` effect and ducks the music under it; the finish card then holds the level end (the music keeps playing behind it).
- **Mobile.** Everything is synthesized, so nothing is downloaded. When recorded assets replace it, prefer short OGG/MP3 loops (under 1 MB per track) and decode them on demand.
- **Swapping in assets.** In `web/audio.js`, replace an entry of `SFX` with a function that plays a decoded `AudioBuffer`, or replace `playMusic` with an `<audio loop>` per track. The game side does not change.
