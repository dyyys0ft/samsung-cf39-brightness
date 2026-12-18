# Compatibility — Samsung CF39 / C27F390 brightness driver

## Tested and supported

| Item | Value |
|---|---|
| Monitor | **Samsung CF39 27-inch curved, model C27F390** (Windows INF label `CF39_C27F39xF (HDMI)`) |
| EDID | Manufacturer ID `SAM`, product ID `0x0D32`, product name string `C27F390`, 1920×1080 |
| PnP hardware ID matched by the INF | `MONITOR\SAM0D32` |
| Connection | HDMI, directly to the PC in the tested setup |
| Operating system | **Windows 11 Pro 26H2, build 26300.10251, x64** |
| GPU in tested setup | AMD Radeon integrated graphics (AMD display driver) |
| Displays | One monitor present; desktop PC without an internal panel |
| Brightness path | Windows Settings slider / `WmiSetBrightness` → `SbppMonFilter.sys` → `samsung-relay.exe` → RGB gamma ramp of `\\.\DISPLAY1` |
| Test result | 80 %, 30 %, 0 %, 100 % round trips passed; live Settings slider matched WMI and gamma readback |

Check your own display's PnP hardware ID with:

```powershell
Get-PnpDevice -Class Monitor -PresentOnly |
  Select-Object FriendlyName, InstanceId
```

The compatible monitor should show an instance ID beginning with `DISPLAY\SAM0D32\`.

## Not covered by this package

- **Other hardware IDs.** The included INF contains a single model line:
  `%DeviceDesc% = SbppMonInstall, MONITOR\SAM0D32`. In particular the D-Sub/VGA variant
  `MONITOR\SAM0D33` is not included. `installer\install.ps1` stops with an error if no present
  monitor has `DISPLAY\SAM0D32\*`.
- **Other Samsung monitors, other brands, TVs, capture devices.** The Windows brightness
  bridge can be adapted to other displays in principle, but this repository's INF, hardware
  matching, gamma-target selection and testing are specific to the C27F390. Adding a different
  hardware ID requires editing the INF, regenerating the catalog, signing it (test or Microsoft
  attestation) and re-testing the gamma relay on that panel.
- **Laptops / internal panels.** `BrightnessControl = 3` designates exactly one external
  display as the system's brightness target. On a laptop with an internal panel this would
  compete with the built-in display.
- **Multiple monitors and display topologies not tested.** The relay selects the active adapter
  whose monitor's PnP ID contains `SAM0D32`; Windows is told this is the single system brightness
  target. Only the single-display topology was verified. Multi-monitor, mirrored, docked or
  adapter-based setups are untested.
- **Windows 10, Windows Server, ARM64.** Not tested. The design follows Windows 10 1607+
  brightness driver interfaces, but only Windows 11 26H2 x64 was validated.
- **Other GPUs (Intel/NVIDIA).** The tested computer used AMD Radeon integrated graphics. The
  filter sits on the monitor devnode; the gamma relay uses GDI `SetDeviceGammaRamp`. Both are
  expected to be vendor-neutral but only AMD was tested.
- **HDR / advanced color / wide-color workflows.** The gamma ramp approach was tested in SDR.
  HDR brightness behavior is not verified; turn HDR off if the change does not show.
- **Hardware backlight control.** The tested C27F390 did not answer DDC/CI
  (`GetMonitorCapabilities`/`GetMonitorBrightness`/VCP replies returned
  `ERROR_GRAPHICS_DDCCI_INVALID_MESSAGE_COMMAND` or `INVALID_MESSAGE_CHECKSUM`). The relay
  therefore dims the RGB signal with a gamma ramp. It does **not** dim the monitor's physical
  backlight and does not reduce the monitor's power draw. A DDC/CI hardware-backlight path is
  not implemented in this relay.

## Adding another hardware ID (advanced, untested)

1. Find the monitor's PnP ID: it is the `InstanceId` prefix before the last two segments, for
   example `DISPLAY\SAM0D32\5&...` → hardware ID `MONITOR\SAM0D32`.
2. Copy `driver\SbppMonFilter\SbppMonFilter.inf` and add `%DeviceDesc% = ...,MONITOR\<ID>` under
   the manufacturer model section for `NTamd64.10.0...18362`. Keep a separate package/inf per
   model to avoid trusting an unverified binary on multiple displays.
3. If the relay should target a different panel, adjust `kMonitorIdFragment` and
   `kDisplayName` near the top of `relay\relay.cpp` and rebuild with `build-relay.ps1`.
4. Regenerate `SbppMonFilter.cat` with `Inf2Cat /driver:driver\package /os:10_X64 /uselocaltime`,
   then test with Test Signing first. Only after it is verified consider Microsoft attestation.
5. Watch for panels that require DDC/CI or firmware brightness: gamma dimming works at the
   signal level, not at the backlight level. Some panels' color profiles or HDR may interact
   differently.

## Known technical limits of the tested release

- Gamma changes are a signal transform, not hardware brightness; black remains black and peak
  white dims.
- At 0 % the relay enforces a 3 % luminance floor; `100 %` restores the linear native ramp.
- Display Enhancement Service may apply its own dim-after-idle behavior; the relay has a
  plan-watch path that applies brightness levels the service skips. Normal Windows API changes
  and the Settings slider were verified.
- The test-signed build requires Windows Test Signing and Secure Boot off; see
  `docs/ATTESTATION.md`.
