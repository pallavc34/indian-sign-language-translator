# Procedural Animation & Performance Engine

File: [tool/saniya/engine.js](../tool/saniya/engine.js)
Verification: [tool/saniya/engine_test.mjs](../tool/saniya/engine_test.mjs)

Because `ISL_Avatar_Likeness.glb` contains **zero baked animation clips**, Saniya's entire motion—both fingerspelling transitions and lifelike idle presence—is computed procedurally in `createEngine()` inside `tool/saniya/engine.js`.

---

## 1. Rig Topology: 46 Controlled Bones

`viewer.js` merges two joint groups into a 46-bone array driven every animation frame:

- **36 Pose-Driven Arm & Hand Bones** (stored per pose in `tool/saniya/poses.json`):
  - Left & Right arms: `upperarm_l/r`, `lowerarm_l/r`, `hand_l/r` (6 bones)
  - Left & Right 5 fingers × 3 phalangeal segments (`_01_`, `_02_`, `_03_` for `thumb`, `index`, `middle`, `ring`, `pinky`) (30 bones)
- **10 Idle/Expression Body Bones** (initialized at GLB rest quaternions):
  - `pelvis`, `spine_01`, `spine_02`, `spine_03`, `neck_01`, `head`, `clavicle_l`, `clavicle_r`, `eye_l`, `eye_r`

---

## 2. Quaternion Spring Solver & Cascade Delays

Every joint is driven by a damped angular spring in the parent bone's local frame, creating natural follow-through, anticipation, and slight overshoot without precomputed keyframes.

### Bone Stiffness, Damping & Cascade Delay Table

Defined in `boneParams(name)` in `tool/saniya/engine.js`:

| Bone Group | Stiffness ($k$) | Damping Ratio ($\zeta$) | Base Delay (s) | Left-Side Offset |
| --- | --- | --- | --- | --- |
| `pelvis` | `45` | `0.95` | `0.00` | `+0.000` |
| `spine_*` (`spine_01`–`03`) | `60` | `0.92` | `0.00` | `+0.000` |
| `neck_01` | `85` | `0.86` | `0.05` | `+0.000` |
| `head` | `95` | `0.82` | `0.08` | `+0.000` |
| `clavicle_*` | `120` | `0.85` | `0.01` | `+0.012` |
| `upperarm_*` | `150` | `0.76` | `0.03` | `+0.012` |
| `lowerarm_*` | `175` | `0.74` | `0.06` | `+0.012` |
| `hand_*` | `205` | `0.72` | `0.09` | `+0.012` |
| Finger segment `01` (MCP/CMC) | `330` | `0.80` | `0.06` | `+0.012` |
| Finger segment `02` (PIP) | `330` | `0.80` | `0.08` | `+0.012` |
| Finger segment `03` (DIP) | `330` | `0.80` | `0.10` | `+0.012` |
| `eye_*` | `420` | `1.00` | `0.00` | `+0.012` |
| Fallback default | `120` | `0.90` | `0.02` | `+0.012` |

**Cascade Mechanics:** When `setTarget(poseName, amount)` runs, target quaternions are written to `pending[i]` and only copied into `base[i]` once `delayLeft[i]` counts down to zero. Consequently, the clavicle (`0.01 s`) and upper arm (`0.03 s`) initiate movement before the forearm (`0.06 s`), wrist (`0.09 s`), and distal fingertips (`0.10 s`), while the `_l` side trails `_r` by `12 ms` so two-handed signs do not move symmetrically like a robot.

### Spring Integration Math (`spring(i, dt)`)

1. **Shortest-Arc Error Quaternion:**
   $$q_{\text{err}} = q_{\text{target}} \cdot q_{\text{current}}^{-1}$$
   If $q_{\text{err}}.w < 0$, all components are negated to force the shortest rotation arc.
2. **Axis-Angle Extraction:**
   $$\theta = 2 \arccos(\operatorname{clamp}(q_{\text{err}}.w, -1, 1)), \quad \hat{u} = \frac{(q_{\text{err}}.x, q_{\text{err}}.y, q_{\text{err}}.z)}{\sqrt{\max(0, 1 - q_{\text{err}}.w^2)}}$$
3. **Spring-Damper Acceleration:**
   With damping coefficient $c = 2\sqrt{k}\,\zeta$:
   $$\vec{\omega} \leftarrow \vec{\omega} + (k\,\theta\,\hat{u} - c\,\vec{\omega})\,\Delta t$$
4. **Stability Clamps:**
   - Angular speed $\|\vec{\omega}\|$ is clamped to `16 rad/s`.
   - Frame delta `dt` in `update(dt)` is clamped to `0.25 s` and subdivided into sub-steps $\le \frac{1}{60}\text{ s}$ (`1/60`) so low-FPS devices (such as software-rendered emulators at 10–15 fps) maintain numerical spring stability and wall-clock signing speed without slowing down playback.
   - `current[i]` is updated via premultiplication: $q_{\text{step}}(\hat{\omega}, \|\vec{\omega}\|\Delta t) \cdot q_{\text{current}}$ and normalized.

---

## 3. Fingerspelling Scheduler (`buildSteps`)

Given `words: string[]` (each lowercase `a`–`z`), `buildSteps(words)` builds a timed sequence of target steps:

```mermaid
flowchart LR
    Start(["play(words, id)"]) --> WordGap{"wordIndex > 0?"}
    WordGap -->|Yes| PartialWelcome["pose: 'welcome', amount: 0.55, 0.22s"]
    WordGap -->|No| LetterLoop
    PartialWelcome --> LetterLoop["For each letter i in word"]
    LetterLoop --> Duplicate{"letter == prevLetter?"}
    Duplicate -->|Yes| ReleaseBeat["pose: 'release:' + letter (0.55 slerp to welcome), 0.18s"]
    Duplicate -->|No| LetterHold
    ReleaseBeat --> LetterHold["pose: letter, 0.46 + jitter * 0.12s (0.46–0.58s)"]
    LetterHold --> Next{"More letters/words?"}
    Next -->|Yes| LetterLoop
    Next -->|No| FinalSettle["pose: 'welcome', amount: 1.0, 0.60s"]
```

- **Precomputed Repeat Releases (`release:<letter>`):** At engine creation, every alphabet pose `library[name]` is spherical-linearly interpolated (`slerp`) 55% toward `library.welcome` (`q.clone().slerp(library.welcome[i], 0.55)`). When consecutive identical letters occur (e.g., **L–L** in `HELLO`), a `0.18 s` release beat ensures the fingers visibly uncurl and re-form rather than appearing frozen across two letter timings.
- **Word Boundaries:** Between words (`wordIndex > 0`), the hands relax `55%` toward `welcome` for `0.22 s`, visually demarcating word breaks.
- **Deterministic Per-Letter Timing Jitter:**
  $$\text{jitter} = \frac{(\text{charCode}(0) \cdot 53 + i \cdot 17) \bmod 100}{100}, \quad \text{duration} = 0.46 + 0.12 \cdot \text{jitter} \in [0.46\text{ s}, 0.58\text{ s})$$
- **Interruption (`play([], id)`):** Passing an empty word list immediately cancels `run`, targets `welcome`, and invokes `onDone(id)`.

---

## 4. Continuous Idle, Signing Accents & Facial Morphs

Every bone target combines the posed base quaternion with a live procedural Euler layer (`'YXZ'` order):

$$\text{targetQ}[i] = \text{base}[i] \cdot \text{idleQ}[i]$$

### Continuous Physiological Waves (`idleFor`)

| Bone | Frequencies & Motion |
| --- | --- |
| `pelvis` | Slow weight shift (`0.043 Hz` yaw, `0.061 Hz` roll) |
| `spine_01`, `spine_02`, `spine_03` | Coupled breathing (`0.23 Hz`) + pelvic counter-sway + `signingBlend` forward engagement + `accentLean` / `accentTorso` |
| `neck_01`, `head` | Multi-harmonic breathing (`0.23 Hz`), slow drift (`0.17 Hz`, `0.11 Hz`, `0.37 Hz`), micro-tremor (`0.53 Hz`), random target drift (`headYaw`, `headPitch` updated every `4–10 s`) suppressed while signing, and signing posture look-down (`+0.085` pitch, `-0.045` yaw) |
| `clavicle_*`, `upperarm_*`, `lowerarm_*`, `hand_*`, fingers | Subtle asynchronous breathing and micro-finger ripple (`0.4 Hz`) so fingers never lock completely rigid |
| `eye_l`, `eye_r` | Saccadic gaze (`gazeYaw`, `gazePitch`, smoothed at rate `15 s^-1`) with `+0.18 rad` yaw compensation so sculpted inward-set irises appear parallel |

### Saccades, Blinks & Signing Accents

- **Gaze Monitoring (`updateGaze`):** Retargets every `0.45–1.85 s`. While `run` is active, there is a **62% probability** per saccade that Saniya glances slightly down and toward her signing space (`gazeTargetPitch ∈ [-0.14, -0.11]`, `gazeTargetYaw ≈ 0.04 ± 0.025`), mimicking how real signers monitor their hands.
- **Asymmetric Blink Envelope (`updateBlink`):** Scheduled every `2.2–5.8 s` (initial blink at `1.4–3.6 s`), using cubic smoothstep close (`0.075 s`), hold (`0.040 s`, `0.075→0.115 s`), and slower smoothstep open (`0.145 s`, `0.115→0.260 s`), with a **16% chance** of an immediate `0.11 s` double-blink.
- **Per-Letter & Word-Start Accents (`beginStep`):** Each letter triggers small deterministic pulses in `accentHead`, `accentTorso`, `accentShoulder`, `accentLean`, and `accentBrow` (exponentially decaying at `exp(-dt * 5)`). Word starts (`step.index === 0`) add extra head nod, brow lift, `accentSmile += 0.1`, and a 50% chance of an immediate blink (`blinkNext = 0.02`).
- **Facial Morph Target Rigging:** Every frame updates 8 blendshape weights on the `Skin • face, hands & body` mesh:
  - `Blink` (`blinkValue`)
  - `Smile` (`0.1 + accentSmile + (run ? 0.06 : 0)`)
  - `JawOpen` (`0.012 + 0.008 * wave(time, 0.13, 0.2)`)
  - `BrowRaise` (`accentBrow`), `BrowInnerUp_L/R` (`0.04 + accentBrow * 0.3`)
  - `LipPress` (`0.04`), `LidNarrow_L/R` (`0.06`)

---

## 5. Headless Verification (`engine_test.mjs`)

Running `node tool/saniya/engine_test.mjs` simulates `createEngine` without a browser or DOM to assert:

1. **Frame-rate independence:** `"hello hello"` finishes in `~6.55 s` at 60 fps, `~6.93 s` at 15 fps, and `~7.20 s` at 10 fps (without stretching proportionally to frame delta).
2. **Repeated-letter distal articulation:** Tracks the minimum quaternion angular distance between `bones[index_03_r]` and the computed `release:l` quaternion during `"hello"`, passing only if `< 0.12 rad` (observed `0.000 rad`).
