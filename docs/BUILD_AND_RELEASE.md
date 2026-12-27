# Build & release notes

## Free first test (current priority)

- GitHub Actions macOS runner builds an **unsigned IPA**
  (`.github/workflows/build-unsigned-ipa.yml`): XcodeGen → simulator
  compile-check → Release device build with signing disabled → zip
  `Payload/*.app` into `.ipa` artifact.
- Install from Windows with Sideloadly / AltStore Classic + free Apple ID
  (Personal Team: 7-day signing, 3 apps/device, Developer Mode required).
  Full Hebrew steps: `INSTALL_FREE_HE.md`.
- No Apple Developer Program membership needed for this path.

## Cloud Mac alternatives

- **Codemagic**: macOS builders can run the same XcodeGen + xcodebuild
  steps; free tier minutes are limited and change often — check current
  pricing before relying on it. Useful later for signed TestFlight builds
  (Codemagic can manage certificates/profiles via App Store Connect API
  key). Not needed for the unsigned-IPA proof.
- **GitHub Actions** is enough for compile-checks and unsigned IPAs.
  macOS runner minutes cost more than Linux on private repos; keep the
  workflow manual (`workflow_dispatch`) if minutes become an issue.

## Paid path — only if Valeriy decides to sell

1. Apple Developer Program: **$99/year**. Unlocks TestFlight (builds last
   90 days, up to 10,000 external testers) and App Store distribution.
2. Create the app in App Store Connect, upload via Xcode/Codemagic with an
   App Store Connect API key; enable automatic signing with a distribution
   certificate + provisioning profile.
3. App Review for an AI video app will expect: content filtering/reporting,
   privacy policy (on-device processing is a plus — say so), clear
   subscription terms if paid, age rating, and model-license compliance.
4. **License check before selling**: the Turbo distillation in the current
   bundle lacks an explicit upstream license. Switch to the Apache-2.0
   FastWan2.2 distill (converted to GGUF) or obtain clarity first.
   Mirage/stable-diffusion.cpp notices must ship in the app.
5. Small Business Program: 15% commission under $1M proceeds (vs 30%).

None of the paid path blocks the first on-device proof.
