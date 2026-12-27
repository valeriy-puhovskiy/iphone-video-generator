# Engine decision: Mirage first, MobileDiffuser as reference/fallback

Date: 2026-12-27. Goal of v0.1: **one 3–5 second clip generated on Valeriy's
iPhone, playable in the app, shareable. Nothing else first.** No selling,
no paid Apple account, no extra features before that proof.

## Chosen path: Mirage + jc-builds Wan2.2 TI2V 5B Turbo GGUF bundle

- Engine: [haplollc/Mirage](https://github.com/haplollc/Mirage) — Swift API
  over stable-diffusion.cpp + ggml-metal. Runs on the iPhone **GPU (Metal)**.
  README badges it MIT; GitHub shows NOASSERTION (third-party notices file
  present), stable-diffusion.cpp itself is MIT. Verify `LICENSE` +
  `ThirdPartyNotices.txt` at the pinned revision before any commercial use.
- Model bundle: `jc-builds/Wan2.2-TI2V-5B-Turbo-iOS` on Hugging Face,
  **~6.0 GB total**, downloaded in-app on first run (Wi-Fi only):
  - `Wan2_2-TI2V-5B-Turbo-Q4_K_S.gguf` — 3.1 GB, 4-step Self-Forcing distill
  - `umt5-xxl-encoder-Q3_K_S.gguf` — 2.9 GB text encoder
  - `taew2_2.safetensors` — 23 MB tiny decoder (MIT, madebyollin/taehv)
- Supports **text-to-video and image-to-video** (`initImage`) from the same
  weights — matches the "add photos" requirement.
- Settings that are part of the model: `cfgScale = 1.0` (never raise),
  frames must be `4n+1`, native geometry 480×832 / 832×480, 8 steps
  recommended over 4 for recognizable output on iPhone.
- License: bundle + base model Apache-2.0, **but** the original Turbo
  distillation repo (quanhaol/Wan2.2-TI2V-5B-Turbo) does not assert an
  explicit license of its own. Fine for a private on-device test; before
  selling, switch to the explicitly Apache-2.0 FastWan2.2 distill
  (FastVideo) converted to GGUF, or get legal clarity.
- Performance reference (M2 Mac, 24 GB, via stable-diffusion.cpp):
  480×832, 13 frames, 4 steps ≈ 96 s end-to-end. iPhone numbers for this
  bundle are **not yet measured by us** — first device test will tell.
  UI estimate uses ~32 s generation per 1 s of video (from MobileDiffuser's
  iPhone measurement) + 35% pause factor; treat as a warning, not a promise.

### Why not MobileDiffuser first?

[MobileDiffuser](https://twwinde.github.io/mobilediffuser-project-page/)
(MIT iOS app, Core ML on the **Neural Engine**) is proven on iPhone 15 Pro:
Wan2.2 TI2V-5B FastWan 3-step, 81 frames 832×480 in ~110 s, ~410 MB app
memory. But for v0.1 it is the harder integration:

- Wan2.2 Core ML files are **10.9 GB, converted locally and copied to the
  phone — not an in-app download**.
- First run compiles 59 Core ML stages on-device: **~20 minutes**, app in
  foreground.
- **Text-to-video only** in the current video path (no photo input).
- Integration = fork/adapt a whole research app, not a Swift package.

It remains the fallback if Mirage fails on Valeriy's iPhone Air, and the
source of the generation-time estimate. Its app/conversion code is MIT;
Wan2.2/FastWan weights are Apache-2.0.

## Integration status (2026-12-27, done in code)

Pinned and verified by reading the actual sources (no rendering claim yet):

- **Mirage** `haplollc/Mirage` @ `f7cb1175929afce13bedd19e02a6660bc9d4535e`
  (2026-12-14). LICENSE file is MIT (Haplo LLC) with sd.cpp/ggml MIT
  notices. Native XCFramework release `sdcpp-0.4.3`, asset
  `sdcpp.xcframework.zip` 50,658,435 bytes,
  sha256 `086859b6203c46ed63cb43bdcb71d7772b214a6454557ebeab0d3a47964ad1b2`.
  `Scripts/fetch-mirage.sh` clones the pin + submodules and runs Mirage's
  digest-checking fetch script at build time (GitHub Actions / Mac).
  `project.yml` declares the local package + product dependency.
- **Swift API** read from `Sources/Mirage/Mirage.swift` at the pin:
  `Engine` actor, `Engine(models:decodeOnMetal:)`,
  `generateVideo(VideoGenerationRequest)` -> `GeneratedVideo.frames: [CGImage]`,
  `initImage: CGImage?`, `seed: Int64?`, `vaeTiling`, process-wide
  `Mirage.setProgressCallback`, Task cancellation signals the sampler.
  `Engine/MirageEngineAdapter.swift` implements it: one loaded engine
  reused across clips, progress forwarded, unload on memory warning.
- **Model bundle** pinned to HF revision
  `356b4e84976270f41796baa42326c968bdd4ceb7`; exact sizes + SHA-256
  (from HF API / X-Linked-ETag) in `Models/ModelManifest.swift`:
  DiT 3,121,191,648 B `fa881481...`, umT5 2,858,489,696 B `f64f8d6d...`,
  taew2_2 22,848,048 B `b84609b2...`. Total 6,002,529,392 B.
  Download is a background URLSession (Wi-Fi only, resume data,
  re-attach after relaunch) with SHA-256 verification before use.
- **Many-clip queue** (`Views/GeneratorViewModel.swift`): sequential
  clips, pause/resume, cancel stops sampling, thermal/battery/storage
  gate before each clip, project state persisted to disk after every
  change (restart resumes; finished clips kept), continuity via
  previous clip's last frame, per-clip retry, storage management UI.
- Wan native rate verified: bundle sample is 13 frames @ 16 fps, so a
  4 s clip = 65 frames at 480x832, 8 steps, cfg 1.0, flowShift 3.0.

## Remaining blockers before proof

1. Upload to GitHub (user account) and run the workflow — first real
   compile. Fix any Swift/XcodeGen errors from the log.
2. Free-sign + install on Valeriy's iPhone (Sideloadly/AltStore,
   Developer Mode). Entitlements for increased memory may be stripped
   or rejected under free Personal Team signing — if install fails,
   remove them and rebuild (documented in INSTALL_FREE_HE.md).
3. Download the 6 GB model on Wi-Fi, render ONE 4 s clip, measure
   time/heat/battery/memory. **Do not claim it renders until this
   passes on the physical phone.** Possible failure modes: jetsam OOM
   at 65 frames (fallback: 33-frame clips), slow text encode,
   thermal throttling on long queues.
4. Calibrate the generation-time estimate from the measured clip.
