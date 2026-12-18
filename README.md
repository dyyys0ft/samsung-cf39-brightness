# Samsung CF39 / C27F390 brightness slider for Windows 11

Adds a working **Brightness** control for the Samsung CF39 / C27F390 monitor to
**Settings → System → Display** and Quick Settings. Windows normally shows no brightness
slider for an external desktop monitor. This project pairs a small custom KMDF brightness
filter with a user-mode gamma relay so the built-in Windows slider drives the Samsung panel.

> **Status:** working, tested on one Samsung C27F390 under Windows 11 26H2 (build 26300).
> The driver is **test-signed**, so installing it today requires **Test Signing** in Windows
> (a "Test Mode" watermark appears and some anti-cheat software may refuse to run). A normal
> Microsoft-signed build for Test Mode off requires Microsoft attestation signing; see
> [docs/ATTESTATION.md](docs/ATTESTATION.md).

## Which screens are compatible?

### Supported out of the box (tested)

| Monitor | Notes |
|---|---|
| **Samsung CF39 27-inch curved — model C27F390 / C27F39xF, HDMI** | The Windows INF calls it `CF39_C27F39xF (HDMI)`. EDID manufacturer `SAM`, product `0D32`; PnP hardware ID **`MONITOR\SAM0D32`**. This is the only display this installer accepts. Tested at 1920×1080 on Windows 11 Pro 26H2 x64 with AMD Radeon integrated graphics. |

The installer refuses to continue if no present monitor has hardware ID `DISPLAY\SAM0D32\*`.
To check your monitor's hardware ID:

```powershell
Get-PnpDevice -Class Monitor -PresentOnly |
  Select-Object FriendlyName, InstanceId
```

### Not supported out of the box

- **D-Sub/VGA variants** (for example `SAM0D33`): not included in this package's INF. Add the
  hardware ID to the INF and regenerate/sign the catalog only if you can test it.
- **Other Samsung monitors or other brands:** the driver source and relay may be adaptable,
  but this repository is tested only against the C27F390 (`SAM0D32`). Renaming the INF alone
  is not a supported configuration.
- **Laptops or PCs with a built-in panel:** `BrightnessControl = 3` makes the Samsung the
  system brightness target; on a laptop it competes with the internal display and is not
  recommended.
- **Windows 10, ARM64, multiple panels, HDR/advanced color, Intel/NVIDIA:** not tested here.
  The relay applies a gamma-ramp transform and only looks for the active adapter whose
  monitor ID contains `SAM0D32`.

For a more detailed compatibility matrix and how to adapt another ID, see
[docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).

## How it works

```
Settings / Quick Settings / WinRT brightness APIs / keyboard brightness tools
                                    |
                          Windows Display Enhancement Service
                                    |
                              root\wmi WmiMonitorBrightness
                                    |
                               monitor.sys (Windows)
                                    |
                         driver\SbppMonFilter.sys  <-- custom KMDF lower filter
                                    |  answers ACPI _BCL / _BQC / _BCM
                                    |
                           \\.\SbppBridge IOCTL bridge
                                    |
                         samsung-relay.exe (this repo)
                                    |  applies an RGB gamma ramp to \\.\DISPLAY1
                              Samsung C27F390 LCD
```

- **Custom driver (`SbppMonFilter.sys`)**: a lower filter on `DISPLAY\SAM0D32`. The INF sets
  the documented Microsoft `BrightnessControl = 3` value, which tells `monitor.sys` that this
  external-connector display is the system brightness target controlled through ACPI. The
  filter answers the ACPI brightness methods `_BCL`, `_BQC`, `_BCM` and exposes the expected
  `ACPI_INTERFACE_STANDARD2`, so Windows publishes `WmiMonitorBrightness` and displays the
  Settings/Quick Settings slider.
- **Relay (`samsung-relay.exe`)**: a tray app that receives requested percentages from the
  filter, applies them to the Samsung display's gamma ramp and reports the actual level back.
  It also applies a few dropped Display Enhancement Service requests and starts with Windows.
- **Why gamma?** The tested C27F390 did not answer DDC/CI on this PC (`GetMonitorBrightness`
  and VCP queries returned `ERROR_GRAPHICS_DDCCI_INVALID_MESSAGE_COMMAND` /
  `INVALID_MESSAGE_CHECKSUM`). Because DDC/CI was not usable, the relay changes the display's
  RGB gamma through GDI instead. This **visibly changes brightness but does not dim the LCD
  backlight lamp** or reduce its power consumption. At 0 % the relay keeps a 3 % luminance
  floor so the screen never becomes completely black.

## Requirements

- Windows 11 x64 desktop (tested on build 26300 / 26H2; Windows 10 is untested).
- One supported monitor: Samsung C27F390 with hardware ID `DISPLAY\SAM0D32\*`.
- Administrator rights for installation.
- **Secure Boot off** in firmware for the test-signed build. If BitLocker is enabled, suspend
  it or have the recovery key available before restarting.
- PowerShell 5.1. A prebuilt relay and an unsigned driver/catalog are included, so no compiler
  or WDK is needed for a normal test-signed install. (Windows SDK/WDK is needed only if you
  rebuild the relay or regenerate the driver catalog; see **Building from source** below.)

## Install (test-signed build)

> This enables Windows **Test Signing**, shows a "Test Mode" watermark and lowers kernel
> integrity enforcement. Remove it with the uninstall script when you are done, or obtain a
> Microsoft-signed package for normal use (see [docs/ATTESTATION.md](docs/ATTESTATION.md)).

1. Clone or download this repository on the PC with the Samsung monitor.
2. Open **PowerShell as Administrator** in the repository folder.
3. Run:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\installer\install.ps1
   ```

   The script finds the Samsung display, creates a per-PC non-exportable test certificate,
   signs the driver and catalog locally, trusts that certificate for this PC, enables Test
   Signing for the next boot, and registers a one-shot logon task that will finish the setup.
4. **Restart Windows** and sign in with the same account. A hidden PowerShell task runs once
   (roughly 30 seconds after logon), installs the driver, restarts the Display Enhancement
   Service, installs/starts the relay and runs an end-to-end brightness test.
5. Open **Settings → System → Display**. Under **Brightness & color** you should now see
   **Brightness**. Move the slider and the Samsung panel should dim/brighten.

Logs from the automatic finishing step:

- `C:\ProgramData\SamsungBrightnessControl\logs\finish-install.log`
- `C:\ProgramData\SamsungBrightnessControl\logs\finish-install.result.txt`
- `%LOCALAPPDATA%\SamsungBrightnessControl\relay.log`

A successful run ends with `RESULT=SUCCESS` and four `PASS` lines for the 80 %, 30 %, 0 % and
100 % round trips.

If the finish task fails, keep Test Signing on and inspect those logs. Typical causes are a
different monitor hardware ID, Secure Boot preventing `testsigning`, or a policy blocking
scheduled tasks.

## Use

### Normal use (Windows UI)

- **Settings → System → Display → Brightness & color → Brightness**: drag the slider.
- **Quick Settings (Win + A)** should show the brightness control because Windows now publishes
  `WmiMonitorBrightness` for the Samsung.
- A **sun tray icon** (samsung-relay) shows that the relay is running. Left-click it for a small
  brightness popup; right-click for status, log/restart options. New tray icons may be hidden
  under the taskbar **^** arrow.
- Anything that uses Windows brightness — `WmiSetBrightness`, legacy brightness APIs, keyboard
  tools mapped to them — now changes the Samsung too.

The slider spans 0–100. `100 %` is the display's native output; `0 %` leaves a 3 % luminance
floor to avoid a black screen. Normal adjustment should be done from the Windows slider, not
with the diagnostic `set` command below.

### Command-line diagnostics

```powershell
$relay = "$env:LOCALAPPDATA\Programs\SamsungBrightnessControl\samsung-relay.exe"
& $relay status
& $relay get              # read current display gamma percentage
& $relay set 70           # direct diagnostic write; Windows is not notified
& $relay set 100          # restore native full output
& $relay stop --wait 10   # stop tray relay (restores 100% gamma)
& $relay version
```

`set` is for diagnostics only; it bypasses the Windows brightness state. Use Settings or WMI
for normal operation.

## Uninstall

Run as Administrator and restart:

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\SamsungBrightnessControl\uninstall.ps1
```

It restores full output gamma, stops and removes the relay task, removes the driver package and
its `BrightnessControl` value, removes the local test certificate from the machine stores,
removes the extended gamma setting and sets `testsigning off`. The "Test Mode" watermark
disappears after the restart.

## Building from source

- `build-relay.ps1` builds `bin\samsung-relay.exe` from `relay\relay.cpp` using the Visual Studio
  2022 C++ tools. The prebuilt `bin\samsung-relay.exe` included in this repo is the tested build.
- The driver source is under `driver\`. It is a KMDF driver; building it needs Visual Studio
  2022 with the Windows Driver Kit (`WindowsKernelModeDriver10.0` toolset) or the Enterprise
  WDK. The prebuilt unsigned kernel binary in `driver\package\SbppMonFilter.sys` is the exact
  binary whose functionality was tested on the C27F390; the repo installation signs that binary
  with a per-PC test certificate.
- The catalog in `driver\package\SbppMonFilter.cat` is generated over the INF and unsigned SYS.
  If you edit the INF or replace the SYS, regenerate and sign the catalog (for example with
  `Inf2Cat` from the WDK), or use `attestation\prepare-submission.ps1` for a Microsoft submission.

## Troubleshooting

- **No Brightness slider:** the automatic finish step may still be running or failed. Check
  `finish-install.result.txt`. Confirm the test-signing boot option is active (`bcdedit /enum {current}`
  should show `testsigning Yes`), the monitor stack includes `\Driver\SbppMonFilter`, and the
  WMI instance exists:

  ```powershell
  Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightness |
    Where-Object InstanceName -like 'DISPLAY\SAM0D32*'
  ```

- **Slider moves, panel doesn't:** check the scheduled task `SamsungBrightnessRelay` is running
  and `%LOCALAPPDATA%\SamsungBrightnessControl\relay.log`. The driver's status key
  `HKLM\SYSTEM\CurrentControlSet\Services\SbppMonFilter\Parameters` should show
  `ClientConnected = 1`. If needed, restart the relay task.
- **Screen too dark to use:** run `samsung-relay.exe set 100`; at 0 % the floor is 3 % luminance.
- **Screen looks dim after uninstall/reboot:** `install.ps1` enables an extended GDI gamma range
  and the relay restores 100 % on a clean stop. Rebooting, or running
  `samsung-relay.exe set 100` before removing the relay, restores native output.
- **HDR / advanced color:** under HDR, gamma LUT brightness may not behave the same. HDR was not
  part of the tested configuration; turn HDR off if brightness changes do not appear.

## No Test Mode?

The local test certificate is only accepted while Windows is in Test Signing. A normal Windows
11 configuration requires a driver signed by Microsoft. See [docs/ATTESTATION.md](docs/ATTESTATION.md)
for the EV-certificate + Partner Center attestation process and the included submission/install
scripts. That path requires a certificate and account owned by you; the driver in this repository
has **not** been signed by Microsoft.

## Repository layout

```
driver/                Custom INF, unsigned tested driver binary/catalog, driver source
relay/                 samsung-relay.exe source (gamma bridge)
include/               Shared kernel/user-mode bridge protocol header
bin/                   Prebuilt samsung-relay.exe
installer/             install.ps1, finish-install.ps1, uninstall.ps1
attestation/           Microsoft submission signing helpers
docs/                  Compatibility and attestation documentation
build-relay.ps1        Build the relay with Visual Studio C++ tools
```

Spanish documentation: [README.es.md](README.es.md). Compatibility details: [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).
Attestation / no Test Mode: [docs/ATTESTATION.md](docs/ATTESTATION.md).

## Credits and license

This is an adaptation for the Samsung CF39/C27F390 of
[mthole/studio-display-brightness](https://github.com/mthole/studio-display-brightness) (MIT,
Copyright © 2026 Highstorm Labs LLC), which was itself informed by
[Studio Brightness++](https://github.com/LitteRabbit-37/Studio-Brightness-PlusPlus).
The INF, gamma relay, installer/uninstaller and compatibility documentation in this repository
were adapted by [dyyys0ft](https://github.com/dyyys0ft). See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md).

The driver is provided as-is, without warranty; kernel drivers and Test Signing carry security
risk. Only install it on a PC you control and understand how to recover (Safe Mode / Secure Boot
/ roll back the boot configuration).
