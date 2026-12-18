# Notices and credits

This repository is a Samsung CF39 / C27F390 adaptation of:

- **[mthole/studio-display-brightness](https://github.com/mthole/studio-display-brightness)** —
  MIT License, Copyright © 2026 Highstorm Labs LLC. The KMDF `SbppMonFilter` driver source and
  design, the `\\\\.\\SbppBridge` protocol, and the relay base (including tray UI, plan-watch,
  installer helpers and documentation ideas) come from that project. The driver source in
  `driver/SbppMonFilter` and the shared bridge header in `include/sbpp_bridge.h` are from that
  upstream project. The prebuilt unsigned `driver/package/SbppMonFilter.sys` is from its v0.4.0
  release package.
- **[LitteRabbit-37/Studio-Brightness-PlusPlus](https://github.com/LitteRabbit-37/Studio-Brightness-PlusPlus)** —
  the earlier project where the filter-driver concept and bridge began, as credited by the upstream
  author.

Changes made for this repository (2026, by [dyyys0ft](https://github.com/dyyys0ft)):

- `driver/SbppMonFilter/SbppMonFilter.inf` and `driver/package/SbppMonFilter.inf`: a custom
  extension INF targeting the Samsung C27F390 (`MONITOR\SAM0D32`, HDMI) with `BrightnessControl = 3`.
- `relay/relay.cpp`: replaced the Apple Studio Display HID panel class with a Samsung/RGB gamma
  implementation using GDI display gamma ramps, plus `get`/`set` diagnostics and startup sync.
  The tray/menu/plan-watch scaffolding remains based on the upstream MIT relay.
- `installer/install.ps1`, `finish-install.ps1`, `uninstall.ps1`: per-PC test-signing
  installation, automatic post-reboot finishing, verification and cleanup for this Samsung model.
- `attestation/` Microsoft submission helpers adapted to the rejected-self-signed-cert test case.
- `README.md`, `README.es.md`, `docs/COMPATIBILITY.md`, `docs/ATTESTATION.md`, `build-relay.ps1`.

Both the upstream and these modifications are released under the MIT License; see `LICENSE`.
No Microsoft signature is included or implied. The current installer uses a per-PC self-signed test
certificate and Windows Test Signing; Microsoft attestation/WHQL signing is a separate process that
must be completed by the driver's publisher with their own EV certificate and Partner Center
Hardware Developer Program account.
