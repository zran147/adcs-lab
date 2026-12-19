# Application Development Requirements — ADCS Attack Lab Suite

| Field | Value |
| --- | --- |
| Project | ADCS Attack Lab Suite (`adcs`) |
| Document | Application Development Requirements |
| Status | Draft v0.1 |
| Last updated | 2026-11-29 |
| Related | [`esc-lab-matrix.md`](./esc-lab-matrix.md), [`tls-decrypt-deep-dive.md`](./tls-decrypt-deep-dive.md), [`architecture-decisions.md`](./architecture-decisions.md), [`windows-host.md`](./windows-host.md) |

---

## 1. Problem statement

Practitioners learning AD CS abuse currently rebuild an Active Directory
environment by hand for every technique: install Windows Server, promote a DC,
install AD CS, edit certificate templates in `certtmpl.msc`, fiddle with CA
registry flags, then hope the result matches the write-up. The setup is slow,
easy to get subtly wrong, and hard to reproduce six months later because
Microsoft patch levels change the exploitability of several ESCs.

Consequences today:

- A learner cannot tell the difference between "my exploit is wrong" and "my
  lab is wrong".
- ESC6, ESC9, ESC10, ESC15 and ESC16 silently stop being exploitable after
  patching, with no signal that the lab drifted.
- Defenders cannot cheaply check whether a proposed mitigation actually works.
- Every new technique requires repeating the same 60–90 minutes of Windows
  setup.

## 2. Goals

| ID | Goal |
| --- | --- |
| G1 | One folder per ESC, each bootable with a single `vagrant up`. |
| G2 | Every lab is **self-verifying**: a script proves the technique works, without a human reading output. |
| G3 | Labs are **reproducible over time**: pinned OS media, pinned tooling, updates disabled, patch level recorded in the repo. |
| G4 | Labs are **thin**: shared provisioning library, per-ESC folder contains only the delta. |
| G5 | Labs are **resettable**: exploitation mutates the domain, so a clean snapshot/rebuild path is mandatory. |
| G6 | Every vulnerable lab has a **mitigated twin** for blue-team validation. |
| G7 | The suite is **safe by construction**: isolated host-only networks, no bridged adapters, no production trust. |

## 3. Non-goals

- Not a general-purpose AD range (no Exchange, no SCCM, no user simulation).
- Not an enterprise PKI reference design; the PKI is deliberately broken.
- Not an exploit framework; Certipy and standard tooling are used as-is.
- Not an internet-facing service.
- Not a substitute for the technique documentation. Each lab README links to the
  relevant Certipy wiki section and states what was intentionally broken.

## 4. Users and stories

### 4.1 Red teamer / student

> As a learner, I clone the repo, `cd esc01`, `vagrant up`, and run
> `attack/verify.sh`. It prints the exploit steps and exits 0 when I hold a TGT
> for `CORP\adcsadmin`.

- Needs: fast boot, obvious credentials, exploit commands that match the wiki,
  clear failure messages.
- Does not need: a realistic corporate network.

### 4.2 Trainer

> As an instructor, I run one lab at a time, reset it between cohorts, and never
> have to reason about two labs sharing a host.

- Needs: per-lab subnets (no address collisions), snapshot/revert, bounded RAM
  and disk per lab.
- Does not need: persistence of student changes.

### 4.3 Blue teamer

> As a defender, I boot the mitigated variant and confirm that the same exploit
> fails, then compare the telemetry between the two runs.

- Needs: a `mitigated` variant that applies the documented fix, and the same
  verification script returning non-zero.
- Does not need: a second repo or a second topology.

### 4.4 Lab maintainer

> As a maintainer, I add ESC18 in an afternoon by writing one seed function and
> one folder.

- Needs: extension points, shared helpers, CI that boots a lab and asserts it.
- Does not need: to touch the other 17 labs.

## 5. Scope of techniques

Seventeen ESCs are catalogued. They are not equally lab-able. The suite
classifies them into four tiers (details in [`esc-lab-matrix.md`](./esc-lab-matrix.md)):

| Tier | Meaning | ESCs |
| --- | --- | --- |
| A — config-only | Seeded purely by template/CA/registry/ACL changes on the two-tier topology | 1, 2, 3, 4, 6, 7, 9, 13, 14, 15, 16 |
| B — relay | Needs a coercion/authentication source and an NTLM relay listener | 8, 11 |
| C — mapping abuse | Needs a victim account, an ACL grant, and a DC registry change | 10 |
| D — special | Needs a non-default topology or hardware | 5 (forest/trust objects, optional), 12 (physical HSM), 17 (WSUS client, no extra VM) |

ESC12 is **excluded from the automated matrix**: it requires a physical
YubiHSM2 and low-privileged local shell on the CA host, neither of which can be
faithfully virtualised. The folder will contain documentation and an explicitly
labelled non-equivalent simulation.

## 6. Functional requirements

Priority: **M** = must have for v1.0, **S** = should have, **C** = could have.

### 6.1 Lab lifecycle

| ID | Pri | Requirement |
| --- | --- | --- |
| FR-01 | M | Each lab shall be a self-contained directory under `escNN/` with its own `Vagrantfile`. |
| FR-02 | M | `vagrant up` from a lab directory shall produce a fully provisioned, exploitable domain with no manual steps and no interactive prompts. |
| FR-03 | M | `vagrant destroy -f && vagrant up` shall return to the same known-good state. Provisioning must be idempotent. |
| FR-04 | M | Each lab shall expose `up`, `capture`, `verify`, `snapshot`, `reset`, and `destroy` through a single wrapper (`./lab` on Linux/WSL2, `.\lab.ps1` on Windows). The wrapper shall also accept `--variant`, `--with-root`, `--no-lockdown`, `--disable-lsass-weakening`, `--yes`, and `--keep-captures` where relevant. |
| FR-05 | M | `./lab reset` shall revert to a post-provision snapshot without re-running Windows installation. |
| FR-06 | S | `./lab up --variant mitigated` shall boot the fixed twin of the same topology. |
| FR-07 | S | `./lab status` shall report per-VM power state, IP, domain health, and whether the seed marker is present. |
| FR-08 | M | Exactly one lab may run at a time. `./lab up` shall acquire an exclusive host lock and refuse to start if another lab's domains or networks are active (ADR-0017). |
| FR-09 | M | On Windows, `up` shall prompt for an existing VirtualBox attacker VM by default. `-AttackerOnHost` (alias `--attacker-on-host`) shall select the Windows host instead. There shall be no silent host fallback. |

### 6.2 Seeding

| ID | Pri | Requirement |
| --- | --- | --- |
| FR-10 | M | Seeding shall be declarative: a `lab.yaml` names the ESC, topology profile, subnet, target accounts, and seed function; the provisioning code reads it rather than hard-coding values. |
| FR-11 | M | Each seed shall be applied only after AD DS is healthy (DC reachable, DNS resolving, time within 5 minutes of host). |
| FR-12 | M | Each seed shall write a marker (e.g. `C:\ProgramData\adcs-lab\seed.json`) recording ESC id, variant, timestamp, and the exact settings applied. |
| FR-13 | M | Seeds shall be idempotent and re-runnable; re-provisioning a booted lab shall converge rather than duplicate objects. |
| FR-14 | M | Seed code shall not rely on Windows defaults for security-relevant settings. Every registry value, template flag, and ACL that determines exploitability shall be set explicitly. |
| FR-15 | M | The lab shall record the effective patch level (box variant, OS build, installed hotfixes, CA `DisableExtensionList`, DC `StrongCertificateBindingEnforcement`) in the seed marker. |
| FR-16 | S | Seeds shall be implemented as one PowerShell function per ESC in a shared module (`Seed-Esc01`, `Seed-Esc02`, …), so a lab folder is a thin call site. |
| FR-17 | C | A `--dry-run` mode shall print the mutations a seed would apply without applying them. |
| FR-18 | M | Provisioning shall bring up `ROOT01`, issue `CA01`'s subordinate CA certificate, publish the root certificate and CRL via `CA01`, and then halt `ROOT01`. `./lab up --with-root` shall boot it again for inspection. |

### 6.3 Exploitation and verification

| ID | Pri | Requirement |
| --- | --- | --- |
| FR-20 | M | Every lab shall ship `attack/exploit.sh` (and `attack/exploit.ps1` on Windows) containing the human-readable exploit steps, parameterised from `lab.yaml`. |
| FR-21 | M | Every lab shall ship `attack/verify.sh` (and `attack/verify.ps1` on Windows) that runs the exploit non-interactively and returns 0 only on success. |
| FR-22 | M | Success shall be defined as a *consequence*, not a log string: a TGT for the target principal, an authenticated LDAP session, or equivalent proof of the escalated right. Where practical the assertion shall complete a privileged action (e.g. DCSync) rather than only checking output text. |
| FR-23 | M | `verify.sh` shall fail loudly with a diagnostic (exit 2) when the lab itself is unhealthy (DC unreachable, CA service stopped, seed marker missing), distinct from exit 1 (exploit failed as expected in the mitigated variant). |
| FR-24 | M | Verification output shall be captured to `logs/<esc>/<timestamp>/` as JSON plus raw stdout for later comparison. |
| FR-25 | S | Each lab shall include a golden `certipy find -json` output so drift in the seeded configuration is detectable without running the exploit. |
| FR-26 | S | `./lab verify --variant mitigated` shall assert that the exploit *fails* (exit 1), proving the mitigation. |
| FR-27 | C | A CI job shall boot each Tier-A lab, run verify, and report pass/fail and wall-clock time. |
| FR-28 | M | On Windows, `verify -InVm` shall run the verifier inside the selected attacker VM via Guest Additions and remove every temporary artefact it creates (host and guest, including the copied verifier, PFX, and ccache) before returning. |

### 6.4 Shared library and tooling

| ID | Pri | Requirement |
| --- | --- | --- |
| FR-30 | M | All reusable logic shall live in `lib/` (Vagrant helpers, PowerShell modules, Packer templates, vendored tools). Lab folders shall contain no copy-pasted provisioning logic. |
| FR-31 | M | PowerShell modules shall be importable and unit-testable outside Vagrant, with Pester tests for seed helpers. |
| FR-32 | M | The host toolchain (Certipy, Impacket, NetExec, a coercion tool) shall be installed at pinned versions by `make bootstrap`, recorded in a lockfile. No attacker VM is provisioned. |
| FR-33 | M | Third-party PowerShell modules (e.g. PSPKI for template manipulation) shall be vendored at a pinned version so provisioning works offline. |
| FR-34 | S | A single `make bootstrap` shall install host prerequisites (Vagrant, the `vagrant-libvirt` provider, `vagrant-reload`). Host DNS integration is explicitly not required. |
| FR-35 | S | Base boxes shall be built by Packer from a checksummed ISO and published to a local box registry; the build recipe shall live in `lib/packer/`. |
| FR-36 | M | Each lab network shall expose the host at `10.213.NN.1` (and the relay listener at `.2`), and the host shall reach every guest by IP without DNS integration, so a stale lab cannot collide with the next. |
| FR-37 | M | Exploit and verification scripts shall run on the host and address guests by IP. Any hostname-dependent step shall either use a per-lab DNS record or an NTLM/hash path that works over IP. |

### 6.5 Safety and hygiene

| ID | Pri | Requirement |
| --- | --- | --- |
| FR-40 | M | Every VM shall use a host-only/private network only. No bridged adapter, no NAT port-forward to a domain service except an explicitly documented opt-in. |
| FR-41 | M | Post-provision, VMs shall not require internet access. Provisioning sources shall be cached or vendored. |
| FR-42 | M | Windows Update, Defender real-time scanning, and telemetry shall be disabled by the base box, with the reasons documented. |
| FR-43 | M | Credentials shall be lab-only, documented, and identical across labs. No secret ever needs to be guessed. |
| FR-44 | M | The repo shall carry a clear authorised-use notice; labs must not be run on a network the operator does not own. |
| FR-45 | S | Each lab shall print a banner on boot with its name, subnet, and a reminder that it is intentionally vulnerable. |
| FR-46 | M | Each lab shall provide a Domain Admin account (`CORP\adcsadmin`) so the operator can log in and inspect AD CS, certificate templates, and CA configuration interactively. |
| FR-47 | M | Each lab shall provide a separate ordinary user (`CORP\attacker`) from which all exploitation begins. No exploit shall require the Domain Admin account. |
| FR-48 | S | The seed marker shall record the account inventory (DN, SID, group membership) so the verifier can assert privilege changes without guessing. |
| FR-49 | M | The built-in `CORP\Administrator` account shall be rotated to a random password and disabled at the end of provisioning. The random value may be kept only in a `0600` wrapper state file; it shall never be documented. `--no-lockdown` shall preserve it for development. |

## 7. Non-functional requirements

| ID | Pri | Requirement |
| --- | --- | --- |
| NFR-01 | M | The default two-tier lab (4 VMs) shall fit in **9 GB RAM** at provision time (3 GB DC, 2 GB enterprise CA, 2 GB root CA, 2 GB WS) and return to ~7 GB in steady state once the root is halted. Disk: ~35 GB thin-provisioned. |
| NFR-02 | M | Cold `vagrant up` for a two-tier lab shall complete in **≤ 15 minutes** on an 8-core/16 GB host, excluding first-time box download. |
| NFR-03 | M | Re-provision of a running lab shall be **≤ 3 minutes**. |
| NFR-04 | M | Wall-clock determinism: two runs from a clean snapshot shall produce the same seed marker (modulo timestamps) and the same verification result. Target flake rate < 5%. |
| NFR-05 | M | Time synchronisation: all Windows guests shall track host time within 5 minutes; provisioning shall verify this before seeding (Kerberos tolerates 5 minutes of skew, and drift is the most common cause of "the exploit doesn't work"). |
| NFR-06 | M | Exactly **one lab at a time**. `./lab up` shall fail fast if another lab is running; there is no concurrency mode (ADR-0017). |
| NFR-07 | M | Licensing: only evaluation media; ISOs and built boxes shall not be redistributed. Box build instructions, not box binaries, are committed. |
| NFR-08 | M | OS patch level shall be pinned and recorded. A lab whose exploitability depends on a patch level (ESC15) shall refuse to verify if the required level is not met, rather than reporting a false negative. |
| NFR-09 | S | PowerShell shall pass PSScriptAnalyzer; shell scripts shall pass ShellCheck. |
| NFR-10 | M | libvirt/KVM shall be the primary provider on Linux/WSL2; VirtualBox shall be the primary provider on Windows (ADR-0023). VMware and Hyper-V are best-effort. |
| NFR-11 | S | All logs shall be plain text or JSON on the host filesystem; no external service dependency. |

## 8. Acceptance tests

A lab is "done" when all of the following pass.

| ID | Test | Expected |
| --- | --- | --- |
| AT-01 | Fresh clone → `cd escNN && ./lab up` | Exit 0, all VMs up, seed marker present |
| AT-02 | `./lab verify` | Exit 0, TGT/privileged action for the target principal obtained |
| AT-03 | `./lab up --variant mitigated && ./lab verify` | Exit 1 (exploit blocked), with a human-readable reason |
| AT-04 | `./lab reset && ./lab verify` | Exit 0 again, no re-provisioning of Windows |
| AT-05 | `./lab destroy -f && ./lab up && ./lab verify` | Exit 0, twice in a row |
| AT-06 | `certipy find -json` diff against golden | Only volatile fields differ (timestamps, SIDs, serials) |
| AT-07 | Host network audit | No VM attached to a bridged interface; no host service reachable outside the lab bridge (the only SMB endpoints are `.1:445` capture and `.2:445` relay) |
| AT-08 | Offline test: disable host internet, `./lab up` | Provisioning succeeds from cache |
| AT-09 | Single-lab lock: run `./lab up` in a second folder while the first is up | Second run fails fast with a clear message and changes nothing |
| AT-10 | Clock test: suspend/resume a lab | Verification still succeeds after time resync |
| AT-20 | Windows: `up` with an existing non-lab VM and no `-AttackerOnHost` | Prompts; selected VM is recorded; `verify -InVm` works |
| AT-21 | Windows: `up -AttackerOnHost` | No prompt; any stale `.lab/attacker-vm.json` is removed |
| AT-22 | Windows: `up` with no non-lab VM and no `-AttackerOnHost` | Fails with a message naming `-AttackerOnHost` |

## 9. Proposed repository layout

```
adcs/
├── README.md
├── docs/
│   ├── README.md
│   ├── application-development-requirements.md
│   ├── host-setup.md
│   ├── windows-host.md
│   ├── pki-provisioning.md
│   ├── esc-lab-matrix.md
│   ├── capture-runbook.md
│   ├── troubleshooting.md
│   ├── mitigations.md
│   ├── tls-decrypt-deep-dive.md
│   ├── glossary.md
│   ├── adding-an-esc.md
│   └── architecture-decisions.md
├── lib/
│   ├── vagrant/common.rb          # provider-agnostic VM helper
│   ├── ps/
│   │   ├── AdcsLab.Common.psm1    # Wait-ForAD, New-LabUser, Grant-LabAce, Set-LabRegistry
│   │   ├── AdcsLab.Pki.psm1       # Install-EnterpriseCA, New-LabTemplate, Publish-LabTemplate
│   │   └── AdcsLab.Seeds.psm1     # Seed-Esc01 … Seed-Esc17
│   ├── capture/
│   │   ├── keylog_client.py       # reconnect/append + terminal notices
│   │   ├── reconcile_keys.py      # stream + share deduplication
│   │   └── wireshark/             # profile and tshark queries
│   ├── samba/                     # per-lab capture share config
│   ├── windows/
│   │   ├── AttackerVm.ps1         # default Windows attacker VM selector
│   │   └── InVmVerify.ps1         # run the verifier inside the selected VM
│   ├── vendor/PSPKI/              # pinned, offline
│   ├── tools/                     # host toolchain: Certipy/Impacket/NetExec + lockfile
│   └── packer/                    # base box build + ISO cache helper
├── esc01/
│   ├── Vagrantfile
│   ├── lab.yaml
│   ├── lab                        # Linux/WSL wrapper
│   ├── lab.ps1                    # Windows wrapper
│   ├── provision/20-vuln.ps1
│   ├── attack/{exploit.sh,verify.sh,exploit.ps1,verify.ps1}
│   └── README.md
├── esc02/ … esc17/                # READMEs; code lands lab by lab
├── isos/                          # local ISO cache; gitignored
└── logs/                          # gitignored
```

### 9.1 `lab.yaml` contract

```yaml
esc: 1
profile: two-tier            # two-tier | two-tier-forest
variant: vulnerable          # vulnerable | mitigated
domain:
  fqdn: corp.test
  netbios: CORP
network:
  subnet: 10.213.1.0/24
  hosts: { host: 1, relay: 2, dc: 10, ca: 11, root: 12, ws: 20 }
resources:
  dc:   { memory: 3072, cpus: 2 }
  ca:   { memory: 2048, cpus: 2 }
  root: { memory: 2048, cpus: 2, halted_after_setup: true }
  ws:   { memory: 2048, cpus: 2 }
seed:
  function: Seed-Esc01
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
  enabled: false             # ./lab capture start turns this on
tls:
  modes: [credentials]       # credentials | etw | lsass-keylog | proxy | rsa-kx
```

## 10. Out of scope (v1)

- ESC12 hardware reproduction (documentation only).
- Multi-forest trusts beyond a parent/child forest used for ESC5.
- Azure/Entra hybrid identity, ADFS, or cloud PKI.
- Automated grading of student attempts.
- Windows 11 clients; Server SKUs are sufficient and smaller.

## 11. Resolved decisions (2026-11-29)

| Question | Decision |
| --- | --- |
| Provider | libvirt/KVM on the WSL2 host, validated (Appendix A, ADR-0016). VirtualBox is a fallback only. |
| Patch baseline | Two boxes: a patched baseline for every lab, and the pinned pre-November-2024 box used **only** for ESC15 (ADR-0005). |
| PKI topology | Two-tier only: `ROOT01` (offline standalone root) issues `CA01` (enterprise subordinate). No single-tier profile (ADR-0018). |
| Concurrency | One lab at a time, enforced by a host lock (ADR-0017). |
| Attacker VM | Windows `up` prompts for an existing VirtualBox VM by default; `-AttackerOnHost` (alias `--attacker-on-host`) uses the Windows host. There is no silent host fallback (ADR-0026). |
| ESC17 depth | Default: TLS impersonation + machine-account relay. Opt-in `--update-exec` for malicious-update code execution (ADR-0015). |
| ESC5 default | Rogue CA written into `NTAuthCertificates` in a single domain. Other PKI-object variants are selectable (ADR-0014). |
| Accounts | `CORP\adcsadmin` is the loginable DA for inspection; built-in `CORP\Administrator` is disabled. `CORP\attacker` performs all exploitation (ADR-0013, ADR-0019). |
| ESC5 scope | `ntauth` ships in v1; `aia-cdp`, `ca-acl`, and `forest-da-to-ea` in v1.1 (ADR-0014). |
| v2 capture | Only while `./lab capture start` is active; no always-on capture (ADR-0020). |
| v2 TLS default | `credentials`. `etw`, `lsass-keylog`, `proxy`, and `rsa-kx` are opt-in (ADR-0021). |
| LSASS weakening | `lsass-keylog` sets `RunAsPPL=0` by default; `--disable-lsass-weakening` opts out. If LSASS is already unprotected, the mode proceeds automatically; if protected, the wrapper confirms before continuing without `lsass-keylog`. |
| ETW timing | ETW is enabled only between `capture start` and `capture stop`; the operator places that window around the exploitation steps. No continuous tracing. |
| ETW transport | Each lab exposes a per-lab share, `\\10.213.NN.1\capture`; guests write `etw-<vm>.pcapng` there and the host reads it directly. |
| Key-stream reconnect | The Python client reconnects and appends. It prints a timestamped terminal notice on disconnect, reconnect, and any suspected gap. |
| ETW scope | `etwdump` runs on all three Windows guests: `DC01`, `CA01`, `WS01`. |
| Key streaming | A small Python TCP client on the Ubuntu host writes `capture/keys/<vm>.keys`; the stream uses fixed port `1337` on the lab bridge. |
| `lsass-keylog` start | Starts automatically with `./lab capture start` when `lsass-keylog` is in `tls.modes`; no separate key flag. |
| Wireshark pin | Wireshark **4.6.10**, which provides `etwdump`. Verify the four ETW scenarios at base-box build time. |
| Session hash | Keep the `SslHashHandshake` workaround; do not patch Wireshark for session-hash correlation. |
| Root CRL | Hosted by `CA01` IIS. |

## 12. Implementation details settled

1. **ETW file transport** — per-lab share at `\\10.213.NN.1\capture`. Guests
   write their pcapng there; the host reads the same directory from the lab.
2. **Key-stream reconnect** — the Python client reconnects and appends, and
   prints a timestamped notice on disconnect/reconnect. Because the reference
   server streams only new lines, a reconnect can miss lines written during the
   gap; the client warns about this, and `capture stop` reconciles the complete
   per-VM keylog from the share (FR-85).

## 13. v2 — traffic capture and decryption

These requirements are out of scope for v1 but shape the architecture now (see
ADR-0020 and ADR-0021). The supporting research, including why TLS 1.3 cannot be
decrypted from a server key and which Windows hooks work, is in
[`tls-decrypt-deep-dive.md`](./tls-decrypt-deep-dive.md).

### 13.1 Capture

| ID | Pri | Requirement |
| --- | --- | --- |
| FR-60 | M | `./lab capture start|stop|status` shall record every Windows VM's traffic to pcapng for the capture window. |
| FR-61 | M | Capture shall be taken on each VM's tap device (`vnetN`), not only on the bridge, so guest-to-guest traffic is included. |
| FR-62 | M | `--capture-from-boot` shall include provisioning traffic; the default starts capture before the first seeded authentication. |
| FR-63 | M | Each capture set shall include a `manifest.json` (VM, interface, MAC, IP, capture mode, providers, PID scope, share path, start/stop, tool versions, seed hash) and sha256 sums. |
| FR-64 | M | Captures shall be ring-buffered and capped per lab (default 5 GB, configurable); `./lab destroy` removes them unless `--keep-captures`. |
| FR-65 | S | The repo shall ship a Wireshark profile and a `tshark` query pack for Kerberos, NTLMSSP, LDAP, certsrv, and WSUS. |
| FR-66 | M | ETW providers shall be enabled only between `capture start` and `capture stop`; the operator places that window around the exploitation steps. No continuous ETW tracing. |

### 13.2 Endpoint capture and decryption

| ID | Pri | Requirement |
| --- | --- | --- |
| FR-70 | M | The lab shall export a Kerberos keytab containing every lab principal, plus NT hashes, to `capture/keys/` with `0600`. |
| FR-71 | M | The lab shall export the private keys of every service certificate it issues (LDAPS, HTTPS enrollment, WSUS, RDP, WinRM) to `capture/keys/`. |
| FR-72 | M | Mode `credentials` shall decrypt Kerberos, NTLMSSP, LDAP, and SMB2/3 without changing any protocol. |
| FR-73 | S | Mode `proxy` shall terminate TLS for HTTPS enrollment, WSUS, and LDAPS using the exported service certificate and key, and log plaintext. |
| FR-74 | S | Mode `rsa-kx` shall force TLS 1.2 RSA key exchange for a TLS 1.2-only service that cannot be hooked or proxied, and document that TLS 1.3 is disabled. |
| FR-75 | M | Each lab README shall state which modes it uses and which protocols remain opaque. |
| FR-76 | M | Key material shall never be committed, shall be regenerated per lab, and shall be deleted by `./lab destroy`. |
| FR-77 | M | Mode `etw`: the lab shall install Wireshark 4.6.10 (`etwdump`) in `DC01`, `CA01`, and `WS01`, capture the WinInet, WebIO, LDAP-Client, and SMB providers to a local pcapng, and copy it to `\\10.213.NN.1\capture\etw-<vm>.pcapng` at capture stop. |
| FR-78 | M | The `etw` mode shall register each LDAP client executable under `HKLM\System\CurrentControlSet\Services\ldap\Tracing\<ProcessName>` and remove the registration on teardown. |
| FR-79 | M | When `lsass-keylog` is in `tls.modes`, the lab shall start the LSASS key-log hook automatically with `./lab capture start` on each TLS server VM (`CA01` for certsrv, `DC01` for LDAPS/RDP/WinRM, `WS01` when it terminates TLS), stream SSLKEYLOGFILE lines to the host on fixed port `1337`, where a small Python TCP client writes `capture/keys/<vm>.keys`. |
| FR-80 | M | By default, `lsass-keylog` shall set `RunAsPPL=0` at provisioning time and record it in the seed marker. With `--disable-lsass-weakening`, LSA protection shall remain untouched: if LSASS is already unprotected the mode proceeds automatically; if it is protected the wrapper shall prompt to continue without `lsass-keylog`. Non-interactive runs require `--yes` to confirm skipping. |
| FR-81 | M | `etw` captures shall remain per-VM pcapng and shall not be merged into the host wire pcap. `lsass-keylog` keys shall be merged into `capture/keys/tls.keys` and applied to the wire pcap with `editcap --inject-secrets`. |
| FR-82 | S | `tls.modes` in `lab.yaml` shall accept `credentials`, `etw`, `lsass-keylog`, `proxy`, and `rsa-kx`; `credentials` is always enabled; `etw` and `lsass-keylog` may run together. |
| FR-83 | S | The lab shall document per-flow coverage and shall not claim IIS/LDAPS server, RDP, WinRM, QUIC, or ECH coverage where the selected mode does not provide it. |
| FR-84 | M | The Python key-stream client shall reconnect automatically on disconnect, append rather than truncate, and print timestamped terminal notices on disconnect, reconnect, and any suspected gap. |
| FR-85 | M | At `capture stop`, each guest shall copy its complete local keylog to `\\10.213.NN.1\capture\tls-<vm>.keys`; the host shall reconcile that file with the streamed file, deduplicating entries, before building `capture/keys/tls.keys`. |
| FR-86 | M | The per-lab capture share shall be bound only to the lab bridge, writable only by an authenticated lab SMB account (guest access disabled), and removed with the lab. |

> On Windows/VirtualBox, the capture share is replaced by a VirtualBox shared
> folder or a WinRM pull, and the relay listener requires stopping Windows
> `LanmanServer` or using a small Linux relay VM (ADR-0023, `windows-host.md`).
> The artifact contract (`capture/etw-<vm>.pcapng`, `capture/keys/...`) is
> unchanged.

### 13.3 v2 acceptance tests

| ID | Test | Expected |
| --- | --- | --- |
| AT-11 | Run a Kerberos logon, open the capture with the lab keytab | AS-REQ/AS-REP and TGS exchanges decrypt |
| AT-12 | Authenticate over LDAPS in `proxy` mode | Cleartext LDAP bind visible in the capture |
| AT-13 | Trigger a DC↔CA exchange and inspect per-VM captures | Guest-to-guest frames present |
| AT-14 | `./lab destroy --keep-captures` then `./lab destroy` | First keeps the set; second removes it |
| AT-15 | Capture a `--update-exec` ESC17 run | Payload download and execution visible |
| AT-16 | `lsass-keylog` on `CA01`; make an authenticated Web Enrollment request over HTTPS from the host | Decrypted HTTP visible in the wire pcap |
| AT-17 | `lsass-keylog` on `DC01`; bind over LDAPS from the host | Decrypted LDAP bind visible |
| AT-18 | `etw` on `WS01`; trigger a WSUS request | Plaintext HTTP visible in the ETW pcapng |
| AT-19 | Run `etw` together with the wire capture | ETW stays per-VM; manifest lists provider, PID, and window |
| AT-20 | `--disable-lsass-weakening` with LSA protection enabled, answer the prompt with `y` | Continues without `lsass-keylog`; `RunAsPPL` is unchanged |
| AT-21 | Apply the collected key log with `editcap --inject-secrets` | The resulting pcapng decrypts on a clean machine |
| AT-22 | `--disable-lsass-weakening` with LSA protection already off | `lsass-keylog` proceeds automatically; seed marker records the pre-existing state |
| AT-23 | `--disable-lsass-weakening --yes` with LSA protected | Skips `lsass-keylog` without prompting; the other modes continue |
| AT-24 | Kill and restart the Python key-stream client mid-capture | Client reconnects, appends, and prints disconnect/reconnect/gap notices |
| AT-25 | Run `etw` on all three guests | Each guest writes a pcapng to the capture share; the host sees all three |
| AT-26 | Stop the capture | Keylog is reconciled from the share, deduplicated, and used for `tls.keys` |

---

## Appendix A — Host platform validation

Reference host (checked 2026-11-29):

| Item | Result |
| --- | --- |
| OS | Ubuntu 26.04.1 LTS on WSL2, kernel `6.18.58.1-microsoft-standard-WSL2` |
| Nested virtualisation | Enabled — `vmx` exposed, `kvm_intel` loaded, `/dev/kvm` present and accessible |
| `virt-host-validate qemu` | PASS for hardware virtualisation, `/dev/kvm`, vhost-net, cgroups |
| libvirt / QEMU | libvirtd active, libvirt 12.0.0, QEMU 10.2.1 |
| Permissions | User is in `libvirt` and `kvm`; `qemu:///system` reachable without sudo |
| CPU / RAM | 8 vCPU (i5-10310U), 15 GiB visible to WSL2 |
| Disk | ~850 GB free |
| Missing | Vagrant is not installed; not available from the configured apt sources, so Vagrant must come from the HashiCorp repository, plus `vagrant-libvirt` with `libvirt-dev` and build tooling |

Consequences for the design:

- A two-tier lab peaks at four VMs (3 + 2 + 2 + 2 GB ≈ 9 GB) during
  provisioning and settles to three VMs (~7 GB) once the root is halted. One lab
  at a time fits comfortably; there is no concurrency requirement.
- `vagrant-libvirt` will create one isolated network per lab
  (`adcs-escNN`, `10.213.NN.0/24`); the host gets `.1` on that bridge, which is
  exactly the attacker position the labs need.
- Windows guests must use a libvirt-capable box with virtio drivers; the
  Packer build must include `virtio-win`.
- WSL2 suspends with the Windows host, so lab clocks drift across sleep. The
  `./lab up` path must resync time before seeding (NFR-05).
