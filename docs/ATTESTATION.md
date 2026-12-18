# Running without Test Mode: Microsoft driver signing

## Why Test Mode is needed right now

Windows 11 x64 only loads new kernel-mode drivers that are signed by Microsoft (via the Windows
Hardware Developer Program: **attestation signing** or HLK/WHCP certification). A locally created
test certificate, even an EV one, does not replace Microsoft's kernel signature. With
`testsigning off` this custom filter will not load.

The repository's installer signs `SbppMonFilter.sys` and `SbppMonFilter.cat` with a per-PC test
certificate and enables `testsigning on`. That is fine for personal testing / development, but
it shows the **Test Mode** watermark and weakens kernel code-integrity enforcement.

Official references:

- [Driver signing policy](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/kernel-mode-code-signing-policy--windows-vista-and-later-)
- [Driver code signing requirements — EV certificate](https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/code-signing-reqs)
- [Register for the Windows Hardware Developer Program](https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/hardware-program-register)
- [Attestation-sign Windows drivers](https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/code-signing-attestation)
- [Driver signing options](https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/driver-signing-offerings)

**Attestation signing is intended for testing scenarios.** It is not a Windows certification and
attestation-signed drivers are not published to Windows Update for retail customers. For a
normal personal PC, it yields a driver trusted by Windows. For distribution to other people or
retail, use the Hardware Lab Kit (HLK/WHCP) certification path.

## What you need

1. An **Extended Validation (EV) code-signing certificate** from a recognized CA (DigiCert,
   GlobalSign, Sectigo, SSL.com, Certum, IdenTrust, etc.) and its private key/token.
2. A **Microsoft Partner Center Hardware Developer Program** account tied to that EV certificate.
   Registration needs a Microsoft Entra ID global administrator and a legal contact authorized to
   accept the agreements; organization/identity validation applies. This cannot be done on your
   behalf without your identity and account.
3. A **PDB** for the driver for the submission CAB. Microsoft documents a typical CAB as
   containing `.sys`, `.inf`, `.pdb` and `.cat` (it regenerates the `.cat`). The repo contains the
   prebuilt unsigned `.sys` and source; no PDB was included in the upstream release zip. Build the
   driver with the Visual Studio WDK/EWDK toolset to obtain `SbppMonFilter.pdb`.
4. The submission/install scripts in `attestation/`.

## 1. Prepare and sign the CAB with your EV certificate

Install your EV certificate into `CurrentUser\My` (or `LocalMachine\My` if running elevated) so
its private key is available. From the repository root:

```powershell
Get-ChildItem Cert:\CurrentUser\My |
  Format-Table Subject, Thumbprint, NotAfter, HasPrivateKey

powershell -ExecutionPolicy Bypass -File .\attestation\prepare-submission.ps1 `
  -CertThumbprint <YOUR_EV_THUMBPRINT> -PdbPath C:\path\to\SbppMonFilter.pdb
```

The script rejects the local self-signed test certificate, checks the code-signing EKU, signs
the `.sys` and catalog with your certificate using SHA-256 timestamps, builds
`attestation\out\SamsungCF39Brightness.cab` with `MakeCab`, and signs the CAB. If you do not have
the PDB yet it warns and omits it; include it before submitting.

## 2. Submit to Microsoft

1. Sign in to [Partner Center](https://partner.microsoft.com/dashboard) with the Hardware
   Developer Program account.
2. Create a new **driver** submission and choose **Attestation signing**.
3. Give the product a name, target Windows 10/11 Desktop x64, upload
   `attestation\out\SamsungCF39Brightness.cab`, and complete the submission.
4. Wait for Microsoft's result and download the signed package. It is signed by
   **Microsoft Windows Hardware Compatibility Publisher**.

## 3. Install the Microsoft-signed package and leave Test Mode

Extract the signed package returned by Microsoft so it contains the `.sys`, `.inf` and `.cat` in
one folder, then run an elevated PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File .\attestation\install-microsoft-signed.ps1 `
  -PackageDir C:\path\to\microsoft-signed-package
```

The script refuses to continue unless both the `.sys` and `.cat` have valid Microsoft signatures.
It then:

- restores 100 % gamma, stops the relay and removes the old `sbppmonfilter.inf` packages (including
  the test-signed one);
- installs the Microsoft-signed package on `DISPLAY\SAM0D32\*` and checks that `SbppMonFilter` is
  in the monitor stack;
- restarts Display Enhancement Service and checks that `WmiMonitorBrightness` is published;
- restarts the relay task;
- removes the local test certificate from the trusted stores and `CurrentUser\My`;
- runs `bcdedit /set testsigning off`.

Restart Windows. The "Test Mode" watermark should be gone and the Settings brightness slider
should still work. `GdiIcmGammaRange = 256` and the `SamsungBrightnessRelay` task remain because
the gamma relay needs them.

## If you do not have an EV certificate/account yet

The current test-signed build stays installed and working while you decide. Realistic options:

- Obtain the EV certificate and complete the Microsoft attestation path above to keep the native
  Settings slider with no Test Mode.
- Use a user-mode alternative without a kernel driver (for example a tray/utility gamma dimmer),
  which does not require Test Signing but is not the native Windows Settings slider and is not
  this kernel filter.
