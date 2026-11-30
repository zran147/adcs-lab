# Adding a New ESC Lab

| Field | Value |
| --- | --- |
| Scope | Add a new technique without touching the other labs |
| Related | ADR-0001, `esc-lab-matrix.md`, `application-development-requirements.md` |

The goal is a thin folder, one seed function, one verifier, and a documentation
row. If you are copying domain promotion, CA install, or capture code into a lab
folder, stop: that belongs in `lib/`.

---

## 1. Decide the contract first

Answer these before writing code:

| Question | Example |
| --- | --- |
| What exactly is misconfigured? | "Template allows enrollee-supplied subject with client-auth EKU." |
| Where does it live? | Template object, CA registry, AD ACL, OID object, forest object. |
| Which topology? | `two-tier` or `two-tier-forest`. |
| What is the exploit primitive? | Request cert with target UPN/SID, relay NTLM, UPN swap. |
| What proves success? | TGT for `adcsadmin`, LDAP bind as `DC01$`, DCSync, code execution. |
| Which patch level? | Baseline, or the dedicated ESC15 legacy box. |
| What is the manual mitigation? | Template flag, CA registry, ACL, patch. |

If the answer is "it depends on a physical device" (ESC12), the lab may be
documentation-only; say so explicitly.

---

## 2. Create the folder

```
esc18/
├── Vagrantfile
├── lab.yaml
├── provision/
│   └── 20-vuln.ps1
├── attack/
│   ├── exploit.sh
│   └── verify.sh
└── README.md
```

`Vagrantfile` composes the shared VM definitions. `provision/20-vuln.ps1` is a
thin call:

```powershell
Import-Module "$PSScriptRoot\..\..\..\lib\ps\AdcsLab.Seeds.psm1"
$config = Get-LabConfig -Path "$PSScriptRoot\..\lab.yaml"
Seed-Esc18 -Config $config
```

`Get-LabConfig` is a shared helper that parses `lab.yaml`; do not depend on a
third-party YAML cmdlet being installed on every guest. The numeric prefix
matters: `00-domain`, `10-pki`, `20-vuln`, `90-verify`. Reboots are handled by
`vagrant-reload`, not by sleeping.

---

## 3. `lab.yaml`

Start from the contract in the requirements:

```yaml
esc: 18
profile: two-tier
variant: vulnerable
domain:
  fqdn: corp.test
  netbios: CORP
network:
  subnet: 10.213.18.0/24
  hosts: { host: 1, relay: 2, dc: 10, ca: 11, root: 12, ws: 20 }
resources:
  dc:   { memory: 3072, cpus: 2 }
  ca:   { memory: 2048, cpus: 2 }
  root: { memory: 2048, cpus: 2, halted_after_setup: true }
  ws:   { memory: 2048, cpus: 2 }
seed:
  function: Seed-Esc18
  lockdown_administrator: true
  principals:
    admin:    { user: adcsadmin, password: 'Passw0rd!' }
    attacker: { user: attacker,  password: 'Passw0rd!' }
    victim:   { user: victim,    password: 'Passw0rd!' }
  target:
    user: adcsadmin
    sid: from-seed-marker
assert:
  principal: CORP\adcsadmin
  mechanism: dcsync
capture:
  enabled: false
tls:
  modes: [credentials]
```

Only add keys the seed needs. Do not duplicate shared values (domain, subnet,
resource shapes) in PowerShell.

---

## 4. Write `Seed-Esc18`

Put the function in `lib/ps/AdcsLab.Seeds.psm1`; do not create a lab-local module.

Rules:

- **Idempotent:** check-then-set; re-running must converge, not duplicate.
- **Explicit:** set every flag, registry value, and ACE the exploit depends on;
  never inherit a Windows default.
- **Ordered:** wait for AD health (`Wait-LabHealthy`) before touching templates.
- **Recorded:** write the seed marker with the ESC, variant, box build, CA flags,
  DC registry, account SIDs, and the exact template/ACL changes.
- **Reversible:** the `-Mitigated` switch applies the documented fix (template
  flag, ACL removal, registry value, patch) for the automated twin.
- **No secrets:** use the lab accounts, not generated passwords.

Skeleton:

```powershell
function Seed-Esc18 {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Config,
        [switch] $Mitigated
    )

    Wait-LabHealthy -Domain $Config.domain.fqdn -DcIp $Config.network.hosts.dc

    $template = if ($Mitigated) {
        Repair-LabTemplate -Name 'ESC18-Vuln'
    } else {
        New-LabTemplate -Clone 'User' -Name 'ESC18-Vuln' -Properties @{
            'msPKI-Certificate-Name-Flag' = 0x1
            'pKIExtendedKeyUsage'         = @('1.3.6.1.5.5.7.3.2')
        }
    }

    Publish-LabTemplate -Ca 'CORP-CA' -Name 'ESC18-Vuln'
    Grant-LabAce -Target $template.DistinguishedName -Principal 'CORP\attacker' -Rights 'WriteDacl'

    $variant = if ($Mitigated) { 'mitigated' } else { 'vulnerable' }
    Write-LabSeedMarker -Esc 18 -Variant $variant `
        -Config $Config -Details @{ template = $template.Name }
}
```

Use the shared helpers from `esc-lab-matrix.md`; add a new helper only if at
least two labs would use it.

---

## 5. Write the exploit and verifier

`attack/exploit.sh` is the human-readable path; `attack/verify.sh` is the
machine-checkable path.

`verify.sh` contract:

| Exit | Meaning |
| --- | --- |
| `0` | Exploit succeeded: the escalated consequence was proven |
| `1` | Exploit failed (expected in the mitigated variant) |
| `2` | Lab unhealthy: DC/CA/seed marker missing, capture mode broken |

Rules:

- Start as `CORP\attacker`; assert you are not an administrator.
- Use a fresh `KRB5CCNAME` per run; do not reuse a stale ticket.
- Prove a consequence: TGT + DCSync, LDAP session as `DC01$`, or code execution.
  Do not grep for `Got TGT`.
- Address guests by IP. If a step needs a hostname, add a per-lab hosts entry and
  remove it on teardown.
- Capture evidence under `logs/esc18/<timestamp>/` (JSON + raw output).
- Never use `adcsadmin` to perform the exploit.

Skeleton:

```bash
#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../../lib/attack/common.sh"

require_attacker
export KRB5CCNAME="$(mktemp)"
trap 'rm -f "$KRB5CCNAME"' EXIT

certipy req ... -template ESC18-Vuln -upn adcsadmin@corp.test -sid "$ADCSADMIN_SID"
certipy auth -pfx adcsadmin.pfx -dc-ip "$DC_IP"

assert_tgt adcsadmin
assert_dcsync adcsadmin
```

The helper's `assert_dcsync` should use NTLM with the recovered hash against the
DC IP, avoiding a hostname/SPN lookup.

---

## 6. Golden output

Add `golden/certipy-find.json` for the vulnerable seed:

```bash
certipy find -u adcsadmin@corp.test -p 'Passw0rd!' -dc-ip 10.213.18.10 -json -output golden/certipy-find
```

The CI check compares against this file, ignoring timestamps, SIDs, serials, and
other volatile fields. If the seed changes, update the golden output in the same
commit and explain why.

---

## 7. Documentation

Add:

1. A summary row in `esc-lab-matrix.md` (seed, profile, primitive, pass
   assertion, risk).
2. A full section with seed, exploit, pass, and gotchas.
3. A manual mitigation section in `mitigations.md`.
4. The lab `README.md` with:
   - what is intentionally broken;
   - the Certipy wiki link;
   - credentials and target account;
   - `./lab up`, `./lab verify`, `./lab reset`;
   - expected output and the exit-code contract.
5. A note in `application-development-requirements.md` if the lab needs a new
   topology, mode, or resource.

If the lab needs a new capture mode or a new host service, update ADR-0020/0021
or add an ADR; do not smuggle it into a seed.

---

## 8. Test matrix

Before opening a PR:

```bash
./lab up
./lab verify                 # 0
./lab verify --variant mitigated  # 1
./lab reset && ./lab verify  # 0
./lab destroy -f && ./lab up && ./lab verify
./lab capture start && ./lab verify && ./lab capture stop
```

Plus:

- `certipy find` diff only in volatile fields.
- Re-run the seed twice; no duplicate templates, ACEs, or OIDs.
- Boot with the host offline except the lab network; provisioning must succeed.
- Check the seed marker has the effective patch/registry/ACL state.
- Confirm the mitigation makes `verify` fail, then reset.

---

## 9. Review checklist

- [ ] Folder is thin; no copied domain/PKI/capture logic.
- [ ] `lab.yaml` has no hard-coded IPs outside the contract.
- [ ] Seed is idempotent and records its mutations.
- [ ] Exploit starts as `CORP\attacker`, not `adcsadmin`.
- [ ] Verify proves a consequence, with exit codes 0/1/2.
- [ ] Golden `certipy find` is committed.
- [ ] Matrix row, full section, and mitigation section are updated.
- [ ] README states the technique, credentials, and reset path.
- [ ] Works from a clean `destroy` and from a reset snapshot.
- [ ] No key material, captures, ISOs, or box files are committed.

---

## 10. When not to add a lab

Some techniques are not faithfully reproducible in VMs:

- hardware-bound (ESC12/YubiHSM2),
- dependent on a live production service outside the lab,
- dependent on a patch level you cannot pin.

In those cases, add a documentation-only folder with a clearly labelled
non-equivalent simulation, exclude it from the automated matrix, and say so in
the matrix. Do not fake a pass.
