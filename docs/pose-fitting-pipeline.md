# Offline Pose Fitting & Inverse Kinematics Pipeline

Files:
- [tool/saniya/detect_hands.py](../tool/saniya/detect_hands.py)
- [tool/saniya/build_poses.py](../tool/saniya/build_poses.py)
- [tool/saniya/preview.js](../tool/saniya/preview.js)
- [tool/saniya/blender.py](../tool/saniya/blender.py)
- [tool/saniya/package.json](../tool/saniya/package.json)
- `tool/saniya/hand_landmarks.json`, `tool/saniya/hand_landmarks_mp.json`, `tool/saniya/hand_landmarks_mix.json`, `tool/saniya/poses.json`

Rather than hand-authoring 26×36 bone keyframes inside Blender, Saniya's sign pose library (`poses.json`) is synthesized offline from the 26 Indian Sign Language reference photographs (`images/a.png`–`images/z.png`) using computer vision, constrained least-squares optimization, and analytical two-bone arm inverse kinematics.

---

## 1. Pipeline Overview

```mermaid
flowchart LR
    RefImgs["images/a.png – z.png (26 ISL Photos)"] --> MP["detect_hands.py (MediaPipe HandLandmarker)"]
    Manual["hand_landmarks.json (Manual Fallbacks)"] --> MP
    MP --> MPJson["hand_landmarks_mp.json"]
    MPJson --> Mix["hand_landmarks_mix.json (+ _sources map)"]
    Manual --> Mix
    GLB["avatar/likeness/ISL_Avatar_Likeness.glb (Rest Skeleton)"] --> Builder["build_poses.py (Scale + Palm + Fingers + Arm IK)"]
    Mix --> Builder
    Builder --> Poses["tool/saniya/poses.json (welcome + a–z, 36 bones)"]
    Poses --> Bundle["npm run build (esbuild)"]
    ViewerSrc["viewer.js + engine.js + skin.js"] --> Bundle
    Bundle --> AssetBundle["assets/saniya/viewer.js"]
```

---

## 2. Landmark Detection & Hybrid Source Mixing (`detect_hands.py`)

`detect_hands.py` extracts 21 3D hand landmarks per hand from each reference image using MediaPipe Tasks (`HandLandmarker` in `RunningMode.IMAGE`, expecting the model at `/tmp/hand_landmarker.task`):

1. **Dual-orientation detection:** Runs detection on both the original RGB image and a horizontally flipped copy (`image[:, ::-1]`), mirroring `x -> 1 - x` back on flipped detections to boost recall on ambiguous/handedness-confused ISL poses.
2. **Low-threshold recall:** Uses `min_hand_detection_confidence = 0.15`, `min_hand_presence_confidence = 0.15`, `min_tracking_confidence = 0.15`, `num_hands = 2`.
3. **Wrist-proximity side matching:** Matches each candidate detection's wrist (`landmark[0]`) against the manual reference wrist in `hand_landmarks.json`. If the Euclidean 2D distance is `< 0.18` (normalized image units), it adopts the MediaPipe 3D landmark coordinates (scaled ×1000); otherwise it falls back to `hand_landmarks.json`.

### Hybrid Coordinate Sources (`hand_landmarks_mix.json`)

MediaPipe struggles when fingers are heavily self-occluded behind the other hand or palm. Therefore `hand_landmarks_mix.json` blends MediaPipe (`"mp"`) and manually annotated (`"manual"`) landmarks per letter and records the provenance in `_sources`:

- **MediaPipe (`"mp"` — 17 letters):** `a`, `b`, `c`, `d`, `e`, `f`, `h`, `i`, `j`, `l`, `n`, `o`, `s`, `u`, `v`, `w`, `y` (note: single-handed letters `c`, `i`, `l`, `o`, `u`, `v` encode only `"r"`). Depth `z` is in image-width fractions (×1000).
- **Manual fallback (`"manual"` — 9 letters):** `g`, `k`, `m`, `p`, `q`, `r`, `t`, `x`, `z`. Depth `z` is in millimetres (divided by 1000 to yield metres directly).

---

## 3. Pose Optimization & Arm IK (`build_poses.py`)

`build_poses.py` parses the binary glTF header of `avatar/likeness/ISL_Avatar_Likeness.glb` directly via Python `struct` + `json` to recover every bone's exact rest world position and orientation.

### Step A: Scale Recovery (`measure`)

Because landmark $(x, y)$ coordinates are dimensionless fractions of image width while the GLB rig is in metres, `measure()` solves a single scalar `scale` shared across both hands for each letter using `scipy.optimize.least_squares` (`bounds=(0.12, 0.58)`, `loss="soft_l1"`, `f_scale=0.008`), minimizing the segment-length residuals between the observed 21-landmark phalanges/metacarpals and Saniya's actual `finger_rest()` bone lengths.

### Step B: Palm Orientation Alignment (`fit_hand`)

For edge-on hand orientations, fitting metacarpal ray vectors alone leaves roll around the hand axis underconstrained. `build_poses.py` resolves this via weighted `scipy.spatial.transform.Rotation.align_vectors`:

- **7 direction pairs:** The 5 wrist-to-MCP rays (`landmarks [1, 5, 9, 13, 17]`), the across-palm vector (`index_mcp - pinky_mcp`), and the palm normal (`cross(index_mcp, pinky_mcp)`).
- **Weights:** `[0.25, 1, 1, 0.65, 1, 1.5, 2.2]`, heavily weighting the across-palm axis (`1.5`) and palm normal (`2.2`) so palm facing reads unambiguously.

### Step C: Phalanx Fitting & Anatomical Constraints

For each finger (`thumb`, `index`, `middle`, `ring`, `pinky`), `fit_hand` supports two modes:
- **Direct segment swing (active default, `constrained=False` at line 306):** Computes incremental `swing(previous.apply(segment), target_direction)` quaternions down the 3-bone chain (`_01`, `_02`, `_03`).
- **Constrained hinge/saddle solver (`fit_digit`, implemented at line 95):** Optimizes `[mcp_flex, spread, pip_flex, dip_flex, roll]` inside anatomical joint bounds (with wider saddle opposition bounds for the thumb) using `least_squares`.

### Step D: Signing-Space Placement & Crossed-Hand Handling

1. **Aspect correction:** Normalized `y` is scaled by `height / width` of the reference PNG.
2. **Crossed-hand swap (`crossed = letter in {"n", "r"}`):** In photographs of `N` and `R`, the horizontal hand enters across the midline from the opposite side; `build_poses.py` swaps `"l"` and `"r"` landmark entries before fitting Saniya's anatomical arms.
3. **Sternum centering & depth layering:** Hands are median-centered horizontally on `0` and vertically at `y = 1.27 m` (sternum height) at base depth `z = 0.265 m`, modulated by per-letter `depth_offset` (`f`, `h`, `m`, `n`, `p`, `r`, `w`, `x`, `z`) so overlapping hands separate cleanly without mesh interpenetration.
4. **Optional contact refinement (`SANITY_HACKS=1`):** Disabled by default (`"0"`) for exact reproducible default output; when enabled, adjusts wrist proximity for touching landmarks in `contacts` (`a, b, d, e, k, r, p, q, s, t, z`) and `y`, preserving a `7 mm` fingertip pad clearance.

### Step E: Analytical 2-Bone Arm IK & Pronation Sharing (`arm_ik`)

Given the target world wrist position and solved palm rotation:

1. **Law of Cosines elbow placement:** With upper arm length $a$ and forearm length $b$ (clamped to $a + b - 0.0001\text{ m}$), places the elbow along the outward-down-back pole vector `outward = [±0.65, -1.0, -0.35]`.
2. **Cuff-twist mitigation:** Computes the axial twist between the forearm's neutral hand orientation and the solved palm orientation around the forearm axis (`wrist - elbow`), and transfers **65%** of that pronation/supination twist onto `lowerarm_*` (`Rotation.from_rotvec(axis * angle * 0.65)`), preventing unnatural candy-wrapper wrist twisting at the dress cuff.

### Step F: Welcome Pose & Serialization

`welcome(side)` poses both hands relaxed in front of the waist (`[±0.105, 1.015, 0.17 / 0.188]`), angled inward (`[∓0.76, -0.57, 0.22]`), and solves both arms via `arm_ik`. All 27 poses (36 bones each) are converted to parent-relative local `xyzw` quaternions (rounded to 6 decimal places) and written compactly to `tool/saniya/poses.json`.

---

## 4. Rebuilding & Deterministic Preview Tools

### Rebuilding Poses and Viewer Bundle

```sh
# 1. (Optional) Re-detect MediaPipe landmarks from images/*.png
python tool/saniya/detect_hands.py

# 2. Regenerate tool/saniya/poses.json (requires NumPy + SciPy)
python tool/saniya/build_poses.py

# 3. Bundle viewer.js + engine.js + skin.js + poses.json + Three.js -> assets/saniya/viewer.js
cd tool/saniya
npm ci
npm run build
```

`npm run build` executes:
```
esbuild viewer.js --bundle --minify --legal-comments=eof --outfile=../../assets/saniya/viewer.js
```

### Deterministic Tuning Renderer (`preview.js` & `preview.html`)

`tool/saniya/preview.js` (bundled to `preview.bundle.js`) provides a seeded-RNG WebGL preview harness controllable via URL query parameters:

| Query Parameter | Purpose |
| --- | --- |
| `?pose=h` | Settle into a single letter pose (180 steps @ 60 Hz) |
| `?word=hello&t=1.4` | Advance signing playback to exact timestamp `t` seconds |
| `?sheet=alphabet&compare=1` | Render the 26-letter reference-vs-runtime comparison contact sheet |
| `?sheet=hello&n=12&dt=.25` | Render a `cols × rows` timeline contact sheet |
| `?record=hello&fps=30&seconds=8` | Stream JPEG frames to local `127.0.0.1:8766` frame collector |
| `?face=1` / `?hands=1` | Switch to tightly cropped face (`y=1.56, span=0.3`) or hands (`y=1.3`) orthographic framing |
| `?tone=aces`, `?skin=0`, `?hide=...`, `?raw=1` | Toggle ACES tone mapping, bypass `fairSkin`, hide meshes by substring, or inspect raw rest pose |

### Blender MCP Bridge (`blender.py`)

`tool/saniya/blender.py` is a lightweight TCP client (`127.0.0.1:9876`, null-byte-delimited JSON `{"type": "execute", "code": ..., "strict_json": true}`) used to run automated Blender inspection/export scripts during avatar refinement (`avatar/*.blend` -> `ISL_Avatar_Likeness.glb`).
