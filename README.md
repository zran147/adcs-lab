# ADCS Attack Lab

One folder per AD CS escalation technique, with a deliberately vulnerable
two-tier AD CS domain and a non-interactive verifier.

- Linux/WSL2 host: libvirt/KVM — [`docs/host-setup.md`](docs/host-setup.md)
- Windows host: VirtualBox — [`docs/windows-host.md`](docs/windows-host.md)
- Requirements: [`docs/application-development-requirements.md`](docs/application-development-requirements.md)
- Decisions: [`docs/architecture-decisions.md`](docs/architecture-decisions.md)

Only one lab runs at a time. The lab folders are at the repository root:
`esc01/` … `esc17/`.

## Labs

One folder per AD CS escalation technique.

| Folder | Technique | Status |
| --- | --- | --- |
| `esc01/` | Enrollee-supplied subject for client authentication | Reference implementation |
| `esc02/` | Any Purpose template | README |
| `esc03/` | Enrollment agent | README |
| `esc04/` | Template hijacking | README |
| `esc05/` | Weak PKI object ACL (`NTAuthCertificates` default) | README |
| `esc06/` | CA allows SAN via request attributes | README |
| `esc07/` | Dangerous CA permissions | README |
| `esc08/` | NTLM relay to Web Enrollment | README |
| `esc09/` | No security extension on the template | README |
| `esc10/` | Weak Schannel certificate mapping | README |
| `esc11/` | NTLM relay to the CA RPC interface | README |
| `esc12/` | YubiHSM2 (hardware-only; documentation) | README |
| `esc13/` | Issuance policy linked to a privileged group | README |
| `esc14/` | Weak explicit certificate mapping | README |
| `esc15/` | Application policy injection in V1 templates | README |
| `esc16/` | Security extension disabled on the CA | README |
| `esc17/` | Enrollee-supplied subject for server authentication | README |

Each README explains:

- how an administrator would create the vulnerable configuration;
- the Certipy wiki section for the technique;
- how to mitigate it on the running guest.

`docs/esc-lab-matrix.md` is the technical seed specification;
`docs/mitigations.md` is the manual mitigation runbook.

Only one lab runs at a time. See `docs/host-setup.md` for the host prerequisites
and `docs/application-development-requirements.md` for the folder contract.

## Run

Linux/WSL2:

```bash
cd esc01
./lab up
./lab verify
./lab reset
./lab destroy
```

Windows (VirtualBox):

```powershell
cd C:\adcs\esc01
.\lab.ps1 up
.\lab.ps1 verify
.\lab.ps1 reset
.\lab.ps1 destroy
```

Windows `up` prompts for an existing VirtualBox attacker VM by default; pass
`-AttackerOnHost` (or `--attacker-on-host`) to use the Windows host.
`.\lab.ps1 verify -InVm` runs the verifier inside the selected VM. The Windows
base box is built from [`lib/packer/`](lib/packer/README.md).

The lab folders currently contain READMEs; `esc01` is the first scaffold.
