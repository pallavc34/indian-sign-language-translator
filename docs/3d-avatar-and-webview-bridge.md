# 3D Avatar & Flutter–WebView Bridge

Files:
- [lib/widgets/SaniyaStage.dart](../lib/widgets/SaniyaStage.dart)
- [tool/saniya/viewer.js](../tool/saniya/viewer.js)
- [tool/saniya/skin.js](../tool/saniya/skin.js)
- `assets/saniya/viewer.js` (minified `esbuild` bundle of `viewer.js`, `engine.js`, `skin.js`, `poses.json`, and `three@0.180.0`)
- `avatar/likeness/ISL_Avatar_Likeness.glb`

---

## 1. GLB Avatar Anatomy

Inspecting the glTF 2.0 binary header of `avatar/likeness/ISL_Avatar_Likeness.glb` (`Khronos glTF Blender I/O v5.3.43`, **18,929,632 bytes** / ~18.05 MiB) yields:

| Component | Count / Details |
| --- | --- |
| **Scene Nodes** | 74 hierarchical nodes |
| **Skins / Skeletons** | 1 unified skeletal rig |
| **Embedded Animations** | 0 baked clips (all animation is generated procedurally at runtime) |
| **Meshes (17)** | Dress seams, matte jersey, stitched center placket; Ear studs (`L`/`R`); Eyes (`L`/`R`); 5 hair meshes (`gathered bun fibers`, `photo-fitted swept crown`, `soft edge and baby hairs`, `swept individual strands`, `swept-back crown bun`); `Hands • fitted nail plates`; `Lower teeth`, `Upper teeth`, `Tongue`; `Skin • face, hands & body` |
| **Materials (13)** | Dress sewn seams & matte woven wool; Pearl enamel ear studs; Radial iris/sclera & wet lid margin; 3 hair materials; Translucent keratin nails; `Avatar \| 2K PBR Atlas`; `Skin \| reference-toned dermal PBR`; Brows; Lashes |
| **Embedded Textures (3)** | `ISL_Atlas_BaseColor`, `ISL_Atlas_Normal`, `ISL_Atlas_ORM` (2K PNG texture atlases) |
| **Facial Morph Targets** | 35 named blendshapes (140 primitive target entries on `Skin • face, hands & body`): `Blink`, `Blink_L/R`, `LidWide_L/R`, `LidNarrow_L/R`, `BrowRaise`, `BrowUp_L/R`, `BrowDown_L/R`, `BrowInnerUp_L/R`, `BrowOuterUp_L/R`, `BrowFurrow`, `BrowFurrow_L/R`, `CheekPuff_L/R`, `CheeksPuffed`, `CheekRaise_L/R`, `JawOpen`, `LipPress`, `LipPucker`, `LipsForward`, `Smile`, `Frown`, `Mouth_A/E/O/M/FV` |

---

## 2. Flutter–WebView Transport & Lifecycle (`SaniyaStage`)

Mobile WebViews (`WKWebView` on iOS and `Android WebView`) enforce distinct `file://` origin restrictions and per-call IPC message size ceilings. To operate identically across both platforms without local HTTP servers or file-URL CORS failures, `SaniyaStage` streams the entire viewer and 3D model over the in-memory JS bridge.

```mermaid
sequenceDiagram
    participant F as SaniyaStage (Flutter)
    participant W as WebView (viewer.js)
    F->>W: loadHtmlString(inline shell + assets/saniya/viewer.js)
    W-->>F: SaniyaBridge: {type: "boot"}
    loop 512 KiB chunks over ~18.93 MB GLB
        F->>W: runJavaScript('Saniya.chunk("<base64>")')
    end
    F->>W: runJavaScript('void Saniya.load()')
    W->>W: Blob -> arrayBuffer -> GLTFLoader.parseAsync()
    W->>W: fairSkin() + bone lookup + createEngine() + rAF start
    W-->>F: SaniyaBridge: {type: "ready"}
    F->>F: Crossfade out welcome.webp placeholder
    F->>W: runJavaScript('Saniya.play(["hello"], id)')
    loop Per letter step
        W-->>F: SaniyaBridge: {type: "letter", id, word, index}
    end
    W-->>F: SaniyaBridge: {type: "done", id}
```

### Bridge Robustness Mechanisms

1. **Generation Guard (`_generation`):** Every `_open()` and `_failure()` increments `_generation`. Any queued async `rootBundle.load`, `runJavaScript`, or `SaniyaBridge` message checks `_current(generation)` (`mounted && generation == _generation`) before mutating state, eliminating race conditions on reload or unmount.
2. **Inline Script Escaping:** `assets/saniya/viewer.js` is injected into `<script>` inside `loadHtmlString()` with `</script` escaped as `<\/script` and wrapped in `try/catch` + `window.onerror` forwarding to `SaniyaBridge`.
3. **Android Hybrid Composition:** On Android (`defaultTargetPlatform == TargetPlatform.android`), `SaniyaStage` constructs `WebViewWidget.fromPlatformCreationParams` with `AndroidWebViewWidgetCreationParams(displayWithHybridComposition: true)`. This renders the WebView into a Flutter texture layer so Flutter widgets layered above it (e.g., the top `ModeSwitch`, info button, and Stop button) receive touch events properly.
4. **Pointer Isolation & Accessibility:** The `WebViewWidget` is wrapped in `IgnorePointer` (preventing accidental WebView scroll/pinch capture) and `Semantics(label: 'Saniya, your signing avatar', image: true)`.
5. **Graceful Placeholder & Recovery:** Until `'ready'` fires, `SaniyaStage` displays `assets/saniya/welcome.webp` (`BoxFit.cover`, `Alignment.topCenter`) with a `22×22` `CircularProgressIndicator`. If loading or WebGL initialization fails (or `webglcontextlost` fires), a `'Reload Saniya'` tonal button appears and re-invokes `_open()`.

---

## 3. WebGL 2 Scene, Camera & Lighting (`viewer.js`)

| Renderer / Scene Property | Configuration |
| --- | --- |
| **WebGL Context** | `THREE.WebGLRenderer({ antialias: true, alpha: true, powerPreference: 'high-performance' })` |
| **Pixel Ratio** | `Math.min(window.devicePixelRatio \|\| 1, 3)` (crisp Retina/3x sharpness without unbounded GPU fillrate) |
| **Tone Mapping** | `THREE.ACESFilmicToneMapping`, `toneMappingExposure = 1.05` |
| **Clear Color** | Transparent (`setClearColor(0, 0)`) compositing over CSS radial gradient `#f3f4ee` → `#d4dfdc` |
| **Camera Type** | `THREE.OrthographicCamera` (`near = 0.05`, `far = 10`) eliminating perspective distortion of hand proportions |
| **Dynamic Framing** | `span = max(0.86 - 0.18 * framing, (0.72 - 0.14 * framing) / aspect) * drift.zoom`<br>`camera.position.y = 1.27 + 0.08 * framing + drift.y` |
| **Hemisphere Light** | `HemisphereLight(0xfff9ef, 0xc1c7d4, 1.65)` (warm overhead sky, cool slate bounce) |
| **3-Point Directional Rig** | Key `(-2, 3, 4)` intensity `1.75`; Fill `(2, 1.5, 2)` intensity `0.65`; Rim `(1, 3, -2)` intensity `1.15` (color `0xfff5ea`) |

**Dynamic Camera Framing:** When idle (`framing = 0`), the orthographic frustum frames the upper torso down to the relaxed welcome hands (`y = 1.27`, base vertical span `0.86` or `0.72 / aspect` on narrow portrait screens). When signing (`framing -> 1`), the camera smoothly zooms in (`span` shrinks by `0.18` / `0.14`) and shifts up by `+0.08 m` (`y -> 1.35`) to foreground the chest-level signing space and facial expressions.

### Runtime Mesh Adjustments

During `Saniya.load()`:
- **Skinned mesh culling disabled:** `mesh.frustumCulled = false` prevents deformed/posed limbs from flickering out near orthographic bounds.
- **Forehead hair card suppression:** Any mesh matching `/baby[ _]hairs/i` has `mesh.visible = false`, eliminating alpha-card artifacts that read as forehead scratches at mobile viewing distances.
- **Maximum texture anisotropy:** Every `map`, `normalMap`, `roughnessMap`, and `metalnessMap` across all mesh materials receives `renderer.capabilities.getMaxAnisotropy()`.

---

## 4. Fragment-Shader Skin Re-Toning & Unsharp Mask (`skin.js`)

Rather than decoding the 2K `ISL_Atlas_BaseColor` PNG into a CPU 2D `<canvas>` at boot (which adds startup latency and memory pressure on mobile devices), `fairSkin()` injects custom GLSL directly into Three.js's PBR shader via `material.onBeforeCompile` for every material matching `/Skin/i`:

```glsl
#include <map_fragment>
diffuseColor.rgb = pow(diffuseColor.rgb, vec3(0.560));
float _fairLuma = dot(diffuseColor.rgb, vec3(0.2126, 0.7152, 0.0722));
diffuseColor.rgb = mix(vec3(_fairLuma), diffuseColor.rgb, 0.880);
diffuseColor.rgb *= vec3(1.030, 1.0, 0.970);

// 4-tap unsharp mask over 2048x2048 atlas
vec2 _texel = vec2(1.0 / 2048.0);
vec3 _blur = (
  texture2D(map, vMapUv + vec2(_texel.x, 0.0)).rgb +
  texture2D(map, vMapUv - vec2(_texel.x, 0.0)).rgb +
  texture2D(map, vMapUv + vec2(0.0, _texel.y)).rgb +
  texture2D(map, vMapUv - vec2(0.0, _texel.y)).rgb
) * 0.25;
diffuseColor.rgb = clamp(diffuseColor.rgb + (diffuseColor.rgb - _blur) * 0.35, 0.0, 1.0);
```

1. **Gamma lift (`gamma = 0.56`):** Brightens midtones cleanly in shader space at zero load-time cost.
2. **Luminance-preserving desaturation (`desat = 0.12`):** Uses BT.709 luminance weights `(0.2126, 0.7152, 0.0722)` to pull back oversaturated warmth.
3. **Warm balancing (`warm = 0.03`):** Scales red `+3%` and blue `-3%`.
4. **2K Atlas Unsharp Mask (`gain = 0.35`):** Samples 4 cardinal neighbors at `1/2048` UV offset to sharpen pores, knuckles, and lip contours at high-DPI phone scales.
