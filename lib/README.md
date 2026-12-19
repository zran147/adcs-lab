# Shared Library

Everything reusable across labs lives here. Lab folders must not copy this
logic.

```
lib/
├── vagrant/common.rb          # provider-aware VM plumbing (libvirt/virtualbox)
├── ps/
│   ├── AdcsLab.Common.psm1    # health, users, registry, templates, seed marker
│   ├── AdcsLab.Pki.psm1       # two-tier CA install, AIA/CDP, root artifact copy
│   └── AdcsLab.Seeds.psm1     # Seed-Esc01 … Seed-Esc17
├── capture/keylog_client.py   # reconnecting TLS key stream client
├── windows/AttackerVm.ps1     # default Windows attacker VM selector
├── windows/InVmVerify.ps1     # run the verifier inside the selected VM
├── samba/smb.conf.example     # per-lab capture share
├── tools/requirements.txt     # host toolchain lockfile
└── packer/README.md           # base box build notes
```

Rules:

- PowerShell 5.1 compatible (no ternary, no `ConvertFrom-Yaml` dependency).
- Idempotent: check-then-set; re-running a seed must converge.
- A helper goes here only if at least two labs use it.
- The lab folder may call a helper, never reimplement it.

The first scaffold is `esc01`; it exercises
`AdcsLab.Common.psm1`, `AdcsLab.Pki.psm1`, and `Seed-Esc01`.

`ADCS_PROVIDER` selects `libvirt` (Linux/WSL2) or `virtualbox` (Windows). The
Windows host path is documented in `docs/windows-host.md`.
