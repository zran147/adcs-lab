# Base box build — VirtualBox baseline

This directory builds the pinned Windows Server 2022 box used by the labs:

| Box | Patch level | Used by |
| --- | --- | --- |
| `adcs-lab/windows-2022-baseline` | The ISO you supply | Every lab |
| `adcs-lab/windows-2022-esc15` | Pre-Nov-2024 (CVE-2024-49019 unpatched) | `esc15` only |

The same Packer source builds both; `build.ps1 -Esc15` only changes the box name
and output. The ESC15 box **requires** an older ISO; the baseline ISO will not
work for ESC15.

> **Linux/libvirt:** this directory currently contains the **VirtualBox** build
> only. The QEMU/libvirt source (with `virtio-win`) is a follow-up; see
> `docs/host-setup.md` §9. Do not run this VirtualBox HCL on a Linux host and
> expect a libvirt box.

## What the box contains

- Windows Server 2022 Standard Evaluation, Desktop Experience (image index 2).
- Local `Administrator` / `Passw0rd!`, WinRM over HTTP/Basic for Vagrant.
- Latest cumulative updates installed before Windows Update is disabled, when
  Windows Update is reachable.
- VirtualBox Guest Additions installed from the attached ISO.
- Windows Update disabled, Defender real-time scanning disabled, telemetry off.
- RDP enabled for interactive AD CS inspection.
- Wireshark 4.6.10 installed (optional; used by the v2 ETW capture path).
- Time zone UTC, hibernation off, Server Manager suppressed at logon.
- Sysprep `/generalize /oobe /shutdown` so each Vagrant VM gets a fresh identity.

## Prerequisites

- Windows 11 Pro/Enterprise host with VirtualBox 7.1+ and Packer 1.11+.
- A Windows Server 2022 Evaluation ISO, either already downloaded or fetched by
  `get-iso.ps1` into `isos/` (gitignored).
- ~20 GB free for the box, ~60 GB free during the build.
- Internet access for the Wireshark MSI (unless `-SkipWireshark`).
- PowerShell run as Administrator (VirtualBox installs drivers and host-only
  adapters).

## Quick start

The one-command path downloads the ISO to `isos/SERVER_EVAL_x64FRE_en-us.iso`,
verifies its size and SHA-256, builds the box, and registers it with Vagrant:

```powershell
cd C:\adcs\lib\packer
.\build-baseline.ps1
```

`isos/` is in `.gitignore`; the script records the actual hash in
`isos/checksums.txt`. To use an ISO you already have instead:

```powershell
.\build.ps1 -IsoPath C:\isos\SERVER_EVAL_x64FRE_en-us.iso
vagrant box add adcs-lab/windows-2022-baseline out\windows-2022-baseline.box
```

Download only, without building:

```powershell
.\get-iso.ps1
```

ESC15 box from an archived pre-November-2024 ISO:

```powershell
.\build.ps1 -IsoPath C:\isos\SERVER_EVAL_pre2024-11.iso -Esc15
vagrant box add adcs-lab/windows-2022-esc15 out\windows-2022-esc15.box
```

Build without Wireshark (smaller/faster; the v2 ETW path will be unavailable):

```powershell
.\build-baseline.ps1 -SkipWireshark
```

## Manual Packer commands

`build.ps1` is a thin wrapper. The equivalent is:

```powershell
packer init windows-2022-baseline.pkr.hcl
packer build `
  -var "iso_url=C:/isos/SERVER_EVAL_x64FRE_en-us.iso" `
  -var "iso_checksum=sha256:<hex>" `
  -var "box_output=out/windows-2022-baseline.box" `
  windows-2022-baseline.pkr.hcl
```

## Files

| Path | Purpose |
| --- | --- |
| `windows-2022-baseline.pkr.hcl` | VirtualBox builder, provisioners, vagrant post-processor |
| `answer_files/Autounattend.xml` | Initial install, Administrator password, first-logon WinRM |
| `answer_files/unattend-oobe.xml` | OOBE pass re-applied after sysprep `/generalize` |
| `scripts/enable-winrm.ps1` | WinRM HTTP/Basic, firewall, service |
| `scripts/install-guest-additions.ps1` | Installs the attached Guest Additions ISO |
| `scripts/update-windows.ps1` | Installs cumulative updates before hardening |
| `scripts/baseline.ps1` | Updates/Defender/telemetry/RDP/desktop settings |
| `scripts/install-wireshark.ps1` | Pinned Wireshark 4.6.10 (optional) |
| `scripts/cleanup.ps1` | Removes build artefacts before sysprep |
| `scripts/sysprep.bat` | Copies the OOBE answer file and generalizes |
| `vagrantfile.template` | WinRM defaults embedded in the box |
| `get-iso.ps1` | Download/resume/verify the ISO into `isos/` |
| `build-baseline.ps1` | Download, build, and `vagrant box add` in one command |
| `build.ps1` | Prerequisite checks, checksum, Packer init/validate/build |
| `checksums.txt.example` | Record of the media/checksums you used |

## Validation

After `vagrant box add`, check the box is visible:

```powershell
vagrant box list
```

Smoke-test it outside a lab:

```powershell
mkdir C:\tmp\box-smoke; cd C:\tmp\box-smoke
vagrant init adcs-lab/windows-2022-baseline
vagrant up --provider virtualbox
vagrant winrm -c "hostname; Get-HotFix | Select-Object -First 1"
vagrant destroy -f
```

The default WinRM credentials are `Administrator` / `Passw0rd!`. The lab
Vagrantfiles override memory/CPU/network, not the account.

## Troubleshooting

### `Script exited with non-zero exit status: 16001` at the WinRM step

`Autounattend.xml` already enables WinRM on first logon, and Packer connects
through it. Do **not** run `enable-winrm.ps1` again as a Packer provisioner; the
current build only clears the pending reboot and then installs Guest Additions.
If you add a WinRM provisioner back, end the script with `exit 0` and treat
"already configured" as success.

### `Windows Update service did not reach Running`

The update pass is now bounded: `update-windows.ps1` starts `wuauserv` with
`sc.exe` and polls for two minutes, then fails the build instead of waiting for
the provisioner's two-hour timeout. A fresh evaluation image can occasionally
leave the service in `StartPending`; retry the build, or build without patching:

```powershell
.\build.ps1 -IsoPath C:\isos\SERVER_EVAL_x64FRE_en-us.iso -SkipUpdates
```

`build.ps1` already sets `install_updates=false` for `-Esc15`.

### Guest Additions install fails

The script prefers `VBoxWindowsAdditions-amd64.exe` over the wrapper and writes
installer output to `C:\Windows\Temp\vbox-ga-install.out.log` and `.err.log`.
A `windows-restart` runs before the install to clear a pending reboot. If both
installers fail, rerun Packer with `-on-error=ask` so the VM is preserved for
inspection instead of being deleted:

```powershell
packer build -on-error=ask -var "iso_checksum=sha256:<hex>" windows-2022-baseline.pkr.hcl
```

### Build output

`build-baseline.ps1` does not write a log itself. From a shell:

```powershell
.\build-baseline.ps1 *> ..\..\isos\build.log
```

The ISO cache and Packer output are gitignored.

### Manual repackage after an interrupted post-processor

If the build finishes the OVF/VMDK export but the `vagrant` post-processor is
interrupted, the box directory contains the raw export. Vagrant's VirtualBox
provider looks for `box.ovf` (not the original export filename). Repackage with:

1. Rename the disk to `box-disk1.vmdk` and update the OVF's
   `<File ovf:href="...">` to `box-disk1.vmdk`.
2. Rename the OVF to `box.ovf`.
3. Put `metadata.json` (`{"provider":"virtualbox"}`) and `Vagrantfile` beside it.
4. `tar -czf out\windows-2022-baseline.box -C <export-dir> metadata.json Vagrantfile box.ovf box-disk1.vmdk`
5. `vagrant box add adcs-lab/windows-2022-baseline out\windows-2022-baseline.box --force`

## Caveats

- `Autounattend.xml` selects **image index 2**. If your ISO's index 2 is not
  Standard Desktop Experience, change `/IMAGE/INDEX` and rebuild. Do not pick a
  Core image; the labs rely on the GUI for AD CS inspection.
- The baseline box's patch level is whatever ISO you supply plus any cumulative
  updates Windows Update installs during the build. Record the ISO SHA-256 in
  `checksums.txt` (copy it from `checksums.txt.example`) and keep the media
  archived. The lab seed marker records the OS build. If the update pass fails,
  fix or skip it explicitly; do not assume the box is patched.
- ESC15 is the exception: it requires the pre-Nov-2024 ISO. Do not build the
  baseline from that ISO or the ESC15 box from the current ISO.
- Wireshark 4.6.10 is installed with `ADDLOCAL=All` so
  `extcap\etwdump.exe` is present. The build fails if neither
  `extcap\etwdump.exe` nor `etwdump.exe` exists; a box without it is incomplete
  for the v2 ETW capture path.
- Do not commit ISOs, `.box` files, or Microsoft evaluation media. Only this
  recipe and `checksums.txt` belong in the repository.
- A clean build takes roughly 30–60 minutes on the reference host; the first
  Packer run also downloads the VirtualBox plugin and the Wireshark MSI.
- The recipe is validated with `packer validate` under Packer 1.16.3 and
  VirtualBox 7.2.22. An end-to-end build is the real gate; use the
  troubleshooting steps above if a provisioner fails.
