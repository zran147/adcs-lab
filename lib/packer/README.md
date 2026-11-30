# Base box build

The labs use two pinned Windows Server 2022 boxes:

| Box | Patch level | Used by |
| --- | --- | --- |
| `adcs-lab/windows-2022-baseline` | Current patched baseline | All labs |
| `adcs-lab/windows-2022-esc15` | Pre-Nov-2024 (CVE-2024-49019 unpatched) | `esc15` |

This directory will hold the Packer HCL, autounattend files, and checksums.

Providers:

- `qemu` builder → libvirt boxes for Linux/WSL2.
- `virtualbox-iso` builder → VirtualBox boxes for a Windows host.
  Build the same ISO/patch level for both; the box name is the same but the
  provider artifact differs (ADR-0023).

Rules:

- Build from a checksummed evaluation ISO.
- Inject `virtio-win` for disk/network drivers.
- Disable Windows Update and Defender real-time scanning in the box.
- Install the pinned Wireshark 4.6.10 for the ETW capture mode.
- Do not commit ISOs, box files, or evaluation media.
- `vagrant box add adcs-lab/windows-2022-baseline out/windows-2022-baseline.box`

See `docs/host-setup.md` §9 for the host-side procedure.
