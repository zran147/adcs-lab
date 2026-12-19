# Architecture Decision Record

Decisions are immutable once accepted. To change one, add a new ADR that
supersedes it.

| ADR | Title | Status |
| --- | --- | --- |
| [0001](#adr-0001) | Thin lab folders over a shared library | Accepted |
| [0002](#adr-0002) | Default topology: enterprise issuing CA, not offline root | Accepted, amended by 0012 |
| [0003](#adr-0003) | libvirt primary, VirtualBox fallback | Accepted, validated by 0016 |
| [0004](#adr-0004) | Plain PowerShell provisioning over DSC/Ansible | Accepted |
| [0005](#adr-0005) | Build and pin our own base box; disable updates | Accepted, pre-Nov box is ESC15-only |
| [0006](#adr-0006) | Per-ESC `/24` subnets | Accepted, amended by 0017 |
| [0007](#adr-0007) | Deterministic authentication harness for relay labs | Accepted, amended by 0012 |
| [0008](#adr-0008) | Verification asserts a consequence, not a log line | Accepted |
| [0009](#adr-0009) | ESC12 is documentation-only | Accepted |
| [0010](#adr-0010) | Every lab ships a mitigated twin | Proposed |
| [0011](#adr-0011) | Safety posture: host-only, offline, lab credentials | Accepted |
| [0012](#adr-0012) | Host is the attacker; no dedicated attacker VM | Accepted, amended by 0017/0018 |
| [0013](#adr-0013) | Account model: `adcsadmin` for inspection, user for exploitation | Accepted, amended by 0019 |
| [0014](#adr-0014) | ESC5 defaults to `NTAuthCertificates`, other modes selectable | Accepted |
| [0015](#adr-0015) | ESC17 defaults to TLS impersonation + machine relay | Accepted |
| [0016](#adr-0016) | libvirt/KVM validated on the WSL2 reference host | Accepted, amended by 0017/0018 |
| [0017](#adr-0017) | One lab at a time | Accepted |
| [0018](#adr-0018) | Two-tier PKI is the only supported topology | Accepted |
| [0019](#adr-0019) | `adcsadmin` is the loginable DA; built-in `Administrator` is locked | Accepted |
| [0020](#adr-0020) | v2: capture every Windows VM's traffic | Accepted (v2) |
| [0021](#adr-0021) | v2: decryption and endpoint key capture | Accepted (v2), amended 2026-11-29 |
| [0022](#adr-0022) | Separate host IPs for capture share and relay listener | Accepted |
| [0023](#adr-0023) | Windows host uses VirtualBox, not Hyper-V | Accepted |
| [0024](#adr-0024) | Optional Windows attacker VM selection | Accepted, amended by 0025/0026 |
| [0025](#adr-0025) | Verify inside the selected attacker VM | Accepted |
| [0026](#adr-0026) | Attacker VM selection is the Windows default | Accepted |

---

## ADR-0001

### Thin lab folders over a shared library

**Status:** Accepted · 2026-11-29

**Context.** The brief asks for one folder per ESC, each with the Vagrant
scripts to boot its domain. Taken literally, that means 17 copies of domain
promotion, CA installation, template creation, and reboot handling. Any fix to
that shared logic (a new Windows quirk, a changed cmdlet) then has to be applied
17 times, and the copies will drift.

**Decision.** `escNN/` contains only what is unique to the technique:

- `lab.yaml` — declarative parameters;
- `Vagrantfile` — composes the shared VM definitions;
- `provision/20-vuln.ps1` — a thin call to `Seed-EscNN`;
- `attack/` and `README.md`.

Everything reusable lives in `lib/`. Labs are versioned together with `lib/` in
one repository and referenced by tag.

**Consequences.**

- A single change to domain bootstrap or CA install propagates to all labs.
- The folder is still self-contained from the operator's point of view:
  `cd esc01 && ./lab up` works.
- Labs are coupled to the library version. Mitigation: tag releases
  (`v1.0`), and have `lab.yaml` record the library version it was tested with.

---

## ADR-0002

### Default topology: enterprise issuing CA, not offline root

**Status:** Accepted · 2026-11-29 · **Amended by ADR-0012** (attacker VM removed; standard profile is three VMs) · **superseded by ADR-0018** for the single-tier profile (two-tier is now the only PKI topology)

> **Historical note.** The table below is the original single-tier decision and
> is retained for history. ADR-0018 supersedes it: current labs are two-tier,
> with `ROOT01` plus the enterprise subordinate `CA01`. The `standard` row is
> not used.

**Context.** The original sketch was "1 DC, 1 root CA host, 1 normal computer".
That conflates two different PKI roles. A standalone root CA is normally
offline and not domain-joined; it does not read AD certificate templates and
therefore does not exhibit ESC1–ESC11 or ESC13–ESC17. The component that holds
the vulnerable templates, CA flags, and ACLs is the **Enterprise (issuing) CA**
joined to the domain.

**Decision.** Three profiles:

| Profile | VMs | Use |
| --- | --- | --- |
| `standard` (superseded) | `DC01`, `CA01` (Enterprise Root CA, domain-joined), `WS01` | Historical only; not used (ADR-0018) |
| `two-tier` | adds `ROOT01` (standalone offline root); `CA01` becomes Enterprise Subordinate | Realism, chain/trust labs, ESC5 variants |
| `forest` | adds a child domain (`DC02`) | ESC5 `forest-da-to-ea` only |

> **Amendment (ADR-0012).** The original table included a `KALI01` attacker VM
> in `standard`. It has been removed: the host joins each lab network at
> `10.213.NN.1` and runs Certipy directly. The `full`/WSUS profile was also
> dropped; ESC17 impersonates WSUS from the host.

**Consequences.**

- The default lab is **three Windows VMs** in the original single-tier draft;
  the current two-tier default is four, with the root halted after setup
  (ADR-0018).
- The "root CA" still exists in `two-tier`, so the original intent is preserved
  where it is meaningful.
- `CA01` being a root CA in the default profile is *not* realistic, but it is
  the smallest topology that reproduces the techniques. Each lab README states
  this explicitly so learners do not take it as a design recommendation.

---

## ADR-0003

### libvirt primary, VirtualBox fallback

**Status:** Accepted · 2026-11-29 · validated by ADR-0016 (WSL2 host check) · **amended by ADR-0023:** VirtualBox is the Windows provider

**Context.** The host is Linux. Windows guests need virtio drivers, snapshots,
and host-only networking. Public Windows boxes vary in provider support:
`gusztavvargadr/windows-server-2022-standard` publishes libvirt, VirtualBox,
Hyper-V, and VMware images; `StefanScherer/windows_2022` publishes only
VirtualBox and VMware and was last updated in 2021.

**Decision.** Target `vagrant-libvirt` as the primary provider. Keep the
`Vagrantfile` provider-agnostic through `lib/vagrant/common.rb`, and test
VirtualBox as the fallback. VMware and Hyper-V are best-effort.

**Consequences.**

- Fast boot and cheap snapshots on Linux; no VirtualBox kernel-module churn.
- Base boxes must exist for each supported provider, which increases the Packer
  build matrix.
- Do not depend on a public box for the pinned patch level; see ADR-0005.

---

## ADR-0004

### Plain PowerShell provisioning over DSC/Ansible

**Status:** Accepted · 2026-11-29

**Context.** Every configuration step is Windows-specific: AD DS promotion,
`Install-AdcsCertificationAuthority`, ADSI on PKI objects, `certutil -setreg`,
`msPKI-*` attributes, service restarts. DSC would add a second configuration
language and versioning surface. Ansible-over-WinRM adds a Python dependency on
the control node for no gain.

**Decision.** Idempotent PowerShell 5.1 modules, invoked by the Vagrant shell
provisioner, ordered by numeric filename prefix. Reboots handled by
`vagrant-reload`. `PSScriptAnalyzer` and Pester run in CI.

**Consequences.**

- Provisioning is readable by anyone who knows AD; easy to debug over WinRM.
- Idempotency is now a discipline, not a framework guarantee. Every seed helper
  must check-then-set.
- No declarative drift detection; the seed marker plus `certipy find` golden
  output covers that need.

---

## ADR-0005

### Build and pin our own base box; disable updates

**Status:** Accepted · 2026-11-29 · **amended 2026-11-29:** the pre-Nov-2024 box is used **only** for ESC15; every other lab runs the patched baseline

**Context.** Exploitability is patch-dependent. ESC15 requires a CA built before
the November 2024 CVE-2024-49019 fix. `StrongCertificateBindingEnforcement`
defaults changed for new domains around February 2025 and enforcement was
planned for existing domains later that year, so ESC9/10/16 behaviour depends on
the DC build. Public boxes track the latest cumulative updates, and evaluation
ISOs are periodically superseded.

**Decision.** Build two boxes with Packer from checksummed ISOs in
`lib/packer/`, and pin each version and checksum in `lab.yaml`:

| Box | Patch level | Used by |
| --- | --- | --- |
| `adcs-lab/windows-2022-baseline` | Current patched baseline | All labs, including mitigated twins |
| `adcs-lab/windows-2022-esc15` | Pre-Nov-2024 (before CVE-2024-49019) | `esc15/` only |

Disable Windows Update and Defender real-time scanning in both boxes. Record the
OS build in the seed marker and make ESC15 refuse to verify if it is running on
the baseline box rather than the pinned legacy box.

**Consequences.**

- Reproducible for years, at the cost of ISO custody and two ~1 hour box builds.
- The pre-Nov-2024 box is a single-purpose artefact; it is never the baseline,
  so a stale CA does not silently weaken every other lab.
- Patch-sensitive behaviour outside ESC15 (strong binding, ESC16 defaults) is
  seeded explicitly rather than inherited from an old build.
- Box binaries are never committed or redistributed; only the build recipe.

---

## ADR-0006

### Per-ESC `/24` subnets

**Status:** Accepted · 2026-11-29 · **amended by ADR-0017:** one lab at a time · **amended by ADR-0022:** adds `.2` for the relay listener · **amended 2026-11-29:** range moved to `10.213.NN.0/24` because the reference host has Docker bridges on `172.20.0.0/16`

**Context.** Only one lab runs at a time, but each lab still needs a stable,
collision-free address plan: a stale libvirt network, a saved snapshot, or a
cached tool config must never overlap with the current lab. The reference host
also runs Docker, whose bridge pools occupy `172.17.0.0/16` through
`172.23.0.0/16`, including `172.20.0.0/16`.

**Decision.** Lab `NN` uses `10.213.NN.0/24`. Fixed host offsets: `.1` host
(attacker, capture share, WSUS listener), `.2` host relay listener
(`impacket-smbserver`), `.10` DC, `.11` enterprise CA, `.12` offline root CA,
`.20` workstation. Host-only network, no gateway. Subnet is overridable in
`lab.yaml` for operators whose VPN already owns `10.213.0.0/16`.

**Consequences.**

- Address space for 17 labs without collisions, even though they never run
  concurrently.
- Static addressing removes DHCP as a failure mode, at the cost of one more
  thing to keep in sync with `lab.yaml`.
- The root CA at `.12` is only reachable while it is powered on for setup;
  afterwards the address is unused.
- `.2` exists because the capture share (`Samba`) and the relay listener
  (`impacket-smbserver`) both need port 445 and cannot share one address
  (ADR-0022).

---

## ADR-0007

### Deterministic authentication harness for relay labs

**Status:** Accepted · 2026-11-29 · **amended by ADR-0012:** the harness target is the host, not a dedicated attacker VM · **amended by ADR-0022:** the target is `.2` and the share is `relay`

**Context.** ESC8 and ESC11 require a privileged account to send NTLM to the
attacker. The classic approach is coercion (PetitPotam, PrinterBug), but those
vectors are patched on modern builds and depend on service state (spooler, EFSRPC).
That makes the labs flaky and couples them to a CVE rather than to the AD CS
misconfiguration under test.

**Decision.** Default harness: a scheduled task on `DC01` running as `SYSTEM`
authenticates to `\\10.213.NN.2\relay` every 60 seconds. Because the task runs
in the DC's machine context, the relayed principal is `DC01$`, which is exactly
what the `DomainController` template needs. The host runs `impacket-smbserver`
bound to `10.213.NN.2`. Real coercion is an opt-in variant
(`--coercion petitpotam`) documented as patch-dependent.

**Consequences.**

- ESC8/11 become deterministic and teach the relay path, which is the point.
- The lab no longer demonstrates coercion. README must say so; coercion gets its
  own short exercise rather than being smuggled into the AD CS lab.
- The harness must run in the DC's machine context. A user-level scheduled task
  yields a user principal and cannot enroll in the `DomainController` template,
  so `DC01$` is not interchangeable.

---

## ADR-0008

### Verification asserts a consequence, not a log line

**Status:** Accepted · 2026-11-29

**Context.** Grepping for `Got TGT` is brittle: Certipy output changes between
versions, and a partial success (certificate issued but unusable) would pass.

**Decision.** `verify.sh` must prove the escalated right:

- user-target labs: TGT for the target principal, then one privileged action
  (DCSync of a single account, or an LDAP write);
- machine-target labs: authenticated session as `DC01$` over LDAP, then DCSync;
- ESC13: DCSync using the PAC group;
- ESC10: LDAP bind identity, not a TGT.

Exit codes: `0` success, `1` exploit failed (expected in the mitigated
variant), `2` lab unhealthy.

**Consequences.**

- Verification is slower (a few extra seconds) and needs Impacket.
- False positives from stale tickets are eliminated by using a fresh
  `KRB5CCNAME` per run.
- Each lab needs a small amount of bespoke assertion logic; the shared helper
  covers the common TGT + DCSync case.

---

## ADR-0009

### ESC12 is documentation-only

**Status:** Accepted · 2026-11-29

**Context.** ESC12 depends on a physical YubiHSM2 attached to the CA and on
low-privileged local shell access to that host. Virtual USB passthrough of an
HSM is unreliable and the flaw is in the HSM software stack, not in AD CS
configuration. A "simulated" version that just makes the CA key readable
demonstrates key theft, a different technique.

**Decision.** `esc12/` ships a README, the research link, and an explicitly
labelled non-equivalent simulation. It is excluded from CI and from the
"all 17 labs verify" acceptance criterion.

**Consequences.**

- The suite honestly covers 16 of 17 techniques automatically.
- The project does not overclaim; the README states the limitation up front.

---

## ADR-0010

### Every lab ships a mitigated twin

**Status:** Proposed · 2026-11-29

**Context.** The same misconfiguration is useful to both sides: red teams need
it to be exploitable, blue teams need to confirm the fix. Maintaining a second
lab definition would double the surface.

**Decision.** One `lab.yaml` with `variants: [vulnerable, mitigated]`. The
mitigated variant runs the same topology and the same seed function with
`-Mitigated`, which applies the documented remediation (remove the flag, restore
the ACL, re-enable the extension, set enforcement to `2`, and so on).

**Consequences.**

- `./lab up --variant mitigated && ./lab verify` must exit `1`.
- Doubles the CI matrix; run mitigated variants nightly rather than on every
  commit.
- Forces every seed function to be written as a reversible transformation,
  which is good hygiene.

---

## ADR-0011

### Safety posture: host-only, offline, lab credentials

**Status:** Accepted · 2026-11-29

**Context.** These labs contain deliberately vulnerable domain controllers and
a CA that will issue a certificate for any name. Accidentally bridging one to a
real network is a genuine incident.

**Decision.**

- Host-only network only; no bridged adapter in any `Vagrantfile`.
- No NAT port-forward to LDAP, SMB, RPC, or HTTP enrollment.
- Host services the lab needs — capture share on `.1:445`, relay listener on
  `.2:445`, WSUS TLS on `.1:443` — are bound only to the lab bridge, are never
  forwarded, and are removed with the lab.
- Internet is not required after provisioning; third-party modules and tools are
  vendored.
- Fixed, documented lab credentials; no attempt at secrecy.
- A boot banner identifies the lab as intentionally vulnerable.
- `./lab destroy` is the documented default teardown.

**Consequences.**

- Some convenience features (guest package installs at boot) are unavailable;
  everything must be baked into the box or vendored.
- The operator must not expect to reach a lab from another machine without an
  explicit, documented override.

---

## ADR-0012

### Host is the attacker; no dedicated attacker VM

**Status:** Accepted · 2026-11-29 · **amended by ADR-0017** (one lab at a time) and **ADR-0018** (two-tier adds `ROOT01`) · **amended by ADR-0024:** optional attacker VM on Windows

**Context.** The first draft put a `KALI01` VM in every lab so that Certipy,
Impacket, and relay listeners had a known home. The operator runs this project on
a WSL2 host that already has the toolchain, the disk, and the CPU, and the host
sits directly on every libvirt network. A dedicated attacker VM costs ~2 GB of
the 15 GiB budget and adds a fourth Windows/Linux boot to every lab, for no
capability the host does not already have.

**Decision.**

- The two-tier profile is `DC01`, `ROOT01`, `CA01`, `WS01`. No attacker VM is
  built. The root is powered off after it issues the subordinate CA certificate.
- Each lab gets an isolated libvirt network `adcs-escNN` on `10.213.NN.0/24`,
  defined with `management_network_mode = "veryisolated"` (no forward, no
  gateway). The host owns `10.213.NN.1` on the bridge and can reach every guest;
  guests cannot reach the internet.
- Certipy, Impacket, NetExec, and coercion tooling run on the host, installed at
  pinned versions by `make bootstrap`.
- Scripts address guests by IP. The host does **not** get `corp.test` entries in
  `/etc/hosts`: stale entries would collide with the next lab, and Kerberos/DC
  operations work over IP.
- The final verification step (DCSync) uses NTLM with the recovered hash against
  the DC IP, avoiding an SPN/hostname lookup on the host.
- Relay labs target the host: the harness authenticates to
  `\\10.213.NN.2\relay`, and ESC17 points `wsus.corp.test` at
  `10.213.NN.1` inside the lab's DNS.

**Consequences.**

- ~2 GB RAM and one boot saved per lab; with one lab at a time there is ample
  headroom on the reference host.
- Host tooling becomes part of the supply chain: pin it in a lockfile and test
  it in CI, because a broken Certipy install now looks like a broken lab.
- The host must bind the capture share on `.1:445`, the relay listener on
  `.2:445`, and the WSUS TLS listener on `.1:443`. Do not put both SMB services
  on one address; they collide (ADR-0022).
- All lab traffic stays inside WSL2's network namespace, so the Windows host
  firewall does not see it.
- There is no "attacker" box to snapshot; only the Windows guests are reset.

---

## ADR-0013

### Account model: `adcsadmin` for inspection, user for exploitation

**Status:** Accepted · 2026-11-29 · **amended by ADR-0019** (loginable DA is `adcsadmin`; built-in `Administrator` is locked)

**Context.** A learner needs two different experiences: seeing how AD CS is
administered (Certificate Authority console, Certificate Templates console,
`certutil`, published templates) and exploiting a misconfiguration from a
low-privileged position. Using one account for both hides the privilege boundary
and makes a lab that "works" meaningless, because a Domain Admin can do
everything anyway. The built-in `Administrator` is also a well-known shortcut
that every learner and every exploit defaults to; leaving it usable muddies the
lesson.

**Decision.**

- `CORP\adcsadmin` — Domain Admin (and Enterprise Admin for the two-tier PKI).
  Documented and usable for interactive login to inspect AD CS.
- `CORP\Administrator` — built-in domain admin, **locked**: password rotated to a
  long random value at the end of provisioning and the account disabled. The
  wrapper keeps the random value in a private state file (`0600`) only so that
  maintainer re-provisioning works; it is never documented.
- `CORP\attacker` — ordinary `Domain Users` member. Every exploit starts here.
- `CORP\victim` — ordinary user, used only as the UPN-manipulation target in
  ESC9/ESC10.
- `adcsadmin`, `attacker`, and `victim` use `Passw0rd!`.

**Consequences.**

- Exploit scripts assert that the account they run as is `CORP\attacker` and
  abort if it is an administrator. This prevents the classic "it worked because
  I was DA" false positive.
- Seeding must assert `attacker` is not a member of any privileged group, and
  the seed marker records group membership (FR-48).
- Provisioning switches the Vagrant/WinRM communicator to `adcsadmin` before the
  built-in account is locked. `./lab up --no-lockdown` keeps `Administrator`
  usable for lab development.
- Each README states explicitly which account to use for inspection and which
  for exploitation.
- The `adcsadmin` credential is deliberately public; this is a disposable lab,
  and the verification result is what proves the technique.

---

## ADR-0014

### ESC5 defaults to `NTAuthCertificates`, other modes selectable

**Status:** Accepted · 2026-11-29

**Context.** ESC5 is not a single bug; it is "a PKI object in AD has an ACL that
lets a low-privileged principal write to it". Which object you pick changes what
the attacker can do, so the lab needs a default plus a few explicitly different
configurations.

**Decision.** `esc05/lab.yaml` gains `esc5.mode`:

| Mode | Object written | What the attacker gains | Profile |
| --- | --- | --- | --- |
| `ntauth` (default) | `CN=NTAuthCertificates` | Adds a rogue CA to the DC's trusted-for-logon list, then forges a certificate for any user. Direct domain authentication. | `two-tier` |
| `aia-cdp` | `CN=AIA` / `CN=CDP` | Redirects where clients fetch CA certificates and CRLs. Chain substitution, revocation bypass, or denial of service; not a direct logon. | `two-tier` |
| `ca-acl` | CA object / `CN=Certification Authorities` | Changes CA registration or security. Adjacent to ESC7; included to show where the boundary is. | `two-tier` |
| `forest-da-to-ea` | Forest-wide PKI trust objects | A child-domain Domain Admin becomes Enterprise Admin in the parent (the SpecterOps "DA to EA" path). | `two-tier-forest` |

**Why options exist.** The four rows are four different AD objects with four
different consequences. `ntauth` is the only one that is both self-contained and
directly yields domain logon, so it is the default and the only mode required for
v1. `aia-cdp` is for studying chain/CRL behaviour; `ca-acl` exists to make the
ESC5/ESC7 distinction concrete; `forest-da-to-ea` is the original research path
and needs a child domain.

**Consequences.**

- The default lab is a single-domain, two-tier PKI exercise (four VMs, root
  powered off after setup).
- The verifier branches on mode; only `ntauth` gates v1.
- `ca-acl` overlaps ESC7 conceptually; the README must draw the line (ESC5 is
  about PKI trust objects, ESC7 about CA operational rights).
- The forest mode is a separate topology and may lag the default in maturity.

---

## ADR-0015

### ESC17 defaults to TLS impersonation + machine relay

**Status:** Accepted · 2026-11-29

**Context.** ESC17 can be demonstrated at two depths: impersonate the WSUS
server and relay the client's machine authentication, or go further and deliver
a malicious update that executes code on the client. The first is deterministic
and reuses the relay infrastructure already needed for ESC8/ESC11. The second
requires a WSUS-compatible payload, a client that will apply it, and a longer,
more fragile verification.

**Decision.**

- Default: request a certificate for `wsus.corp.test`, bind TLS on the host,
  capture `WS01$` authentication, relay it to LDAP, and assert an authenticated
  machine-account session.
- `--update-exec` is an opt-in phase that serves a malicious update and asserts
  code execution on `WS01`.
- No WSUS VM. The host is the impersonated server; `wsus.corp.test` resolves to
  `10.213.NN.1` in the lab DNS.

**Consequences.**

- The default lab stays on the same two-tier topology (three running VMs once
  the root is halted) and is as deterministic as ESC8/ESC11.
- The update-exec path needs its own payload maintenance and is allowed to be
  slower and flakier; it does not gate v1.
- The lab no longer includes a legitimate WSUS baseline, which is acceptable
  because the attack only needs the client to trust the URL.

---

## ADR-0016

### libvirt/KVM validated on the WSL2 reference host

**Status:** Accepted · 2026-11-29 · **amended by ADR-0017** (one lab at a time) and **ADR-0018** (two-tier sizing)

**Context.** The project assumes libvirt/KVM on a WSL2 host. Nested
virtualisation is not guaranteed, and a failure here invalidates the provider
choice.

**Evidence (2026-11-29).**

| Check | Result |
| --- | --- |
| OS | Ubuntu 26.04.1 LTS, kernel `6.18.58.1-microsoft-standard-WSL2` |
| `/dev/kvm` | Present, accessible to the user |
| CPU flags / module | `vmx` exposed, `kvm_intel` loaded |
| `virt-host-validate qemu` | PASS (hardware virt, `/dev/kvm`, vhost-net, cgroups) |
| libvirtd | Active; libvirt 12.0.0; QEMU 10.2.1 |
| Groups | User in `libvirt` and `kvm`; `qemu:///system` usable without sudo |
| Resources | 8 vCPU, 15 GiB RAM, ~850 GB free |
| Gap | Vagrant not installed and not available from the configured apt sources |

**Decision.** Proceed with libvirt/KVM as the only required provider. Install
Vagrant from the HashiCorp repository and `vagrant-libvirt` with `libvirt-dev`
and build tooling. Create one isolated network per lab. Target four VMs per lab:
DC 3 GB, enterprise CA 2 GB, root CA 2 GB (halted after setup), workstation
2 GB.

**Consequences.**

- One lab at a time (ADR-0017); the four-VM peak fits in ~9 GB and leaves
  headroom on the 15 GiB host.
- Windows guests need virtio drivers, so the Packer build must inject
  `virtio-win`; public libvirt-capable boxes already include them.
- WSL2 suspends with Windows, so clocks drift across sleep; `./lab up` must
  resync time before seeding (NFR-05).
- Nested virtualisation is slower than bare metal; budget 3–6 minutes for a
  Windows boot and keep the 15-minute `vagrant up` target.
- Host networking stays inside WSL2's namespace; the Windows firewall does not
  interfere with lab traffic.

---

## ADR-0017

### One lab at a time

**Status:** Accepted · 2026-11-29

**Context.** The project is a learning and analysis tool, not a multi-tenant
range. Parallel labs multiply failure modes (port collisions on the host's relay
listeners, overlapping libvirt networks after a crash, interleaved captures,
memory pressure) without adding a capability the project needs. On the reference
host, four VMs at 3 + 2 + 2 + 2 GB already leave little room.

**Decision.**

- Exactly one lab may be up at a time. `./lab up` takes an exclusive lock
  (`~/.cache/adcs-lab/lock` via `flock`) and refuses to start if another lab's
  domains or networks are active.
- The lock is released by `./lab down` / `./lab destroy`, and is considered
  stale only if the owning domains no longer exist.
- `lab.yaml` keeps unique per-ESC subnets (ADR-0006) so a stale network or
  snapshot from a crashed run cannot overlap the next lab.
- CI runs one lab at a time; there is no parallel matrix.

**Consequences.**

- No concurrency requirement, no trainer-parallelism feature, and no need to
  reason about cross-lab interference.
- A second lab must wait, or run on a second host. This is intentional.
- Memory sizing becomes simple: peak is one two-tier lab, ~9 GB.
- Capture files and relay listeners are unambiguous because only one lab is
  generating traffic.

---

## ADR-0018

### Two-tier PKI is the only supported topology

**Status:** Accepted · 2026-11-29

**Context.** The earlier draft made a single domain-joined Enterprise Root CA the
default and treated a two-tier PKI as an optional realism profile. A single-tier
CA conflates the offline trust anchor with the online issuing CA, hides the
subordinate-CA enrollment step, and makes several PKI-object exercises
unrealistic. The project is specifically about AD CS, so the PKI topology should
be the realistic one everywhere, not only in a special profile.

**Decision.**

- Every lab uses two tiers:
  - `ROOT01` — standalone root CA. It installs while workgroup; the lab then
    joins it to the domain so `DC01`/`CA01` can manage it over WinRM. It
    remains a standalone CA and is offline after setup.
  - `CA01` — Enterprise Subordinate CA, domain-joined, issues all templates.
- The root issues `CA01`'s subordinate CA certificate and publishes its own
  certificate and CRL to a URL served by `CA01`; `CA01` publishes AIA/CDP
  accordingly so chain building works while the root is off.
- `ROOT01` is powered off at the end of provisioning. `./lab up --with-root`
  boots it for inspection; it is otherwise absent from the running lab.
- The `standard` single-tier profile is removed. Profiles are `two-tier`
  (default) and `two-tier-forest` (ESC5 `forest-da-to-ea` only).

**Consequences.**

- Four VMs at provision time (DC, root, enterprise CA, workstation); three run
  in steady state.
- Provisioning gains a root→subordinate certificate exchange step
  (`New-LabTwoTierPki`), which must be idempotent and must publish the root
  cert/CRL before the enterprise CA is used.
- AIA/CDP URLs and the root CRL become part of the lab's health check: an
  expired or unreachable root CRL breaks every certificate validation in the
  lab, including the exploit. The root CRL validity must comfortably exceed the
  lab lifetime (target: 10 years) or the root must be booted to republish.
- ESC12 still requires physical hardware; two-tier does not change that.

---

## ADR-0019

### `adcsadmin` is the loginable DA; built-in `Administrator` is locked

**Status:** Accepted · 2026-11-29

**Context.** Learners need a Domain Admin to open `certsrv.msc`, `certtmpl.msc`,
and `ADSIEdit` and see how AD CS is administered. That account must not also be
the shortcut every exploit reaches for. The built-in `Administrator` is the
default target in countless write-ups, which makes it hard to tell whether a lab
worked because of the seeded flaw or because the operator logged in as the
built-in admin.

**Decision.**

- `CORP\adcsadmin` is the documented Domain Admin (and Enterprise Admin) for
  interactive inspection.
- `CORP\Administrator` is rotated to a 64-character random password at the end
  of provisioning and then disabled. The wrapper stores the password in a
  `0600` state file solely so maintainer re-provisioning can use it; it is not
  documented or printed.
- The Vagrant/WinRM communicator switches to `adcsadmin` before the lockout
  step. `./lab up --no-lockdown` keeps `Administrator` enabled for development.
- All exploit targets and verification assertions use `adcsadmin`, not
  `Administrator`.

**Consequences.**

- The only usable DA is the one the README documents, and it is visibly separate
  from the exploitation account.
- Lab docs and scripts must use the `adcsadmin` SID, which is generated at
  provisioning time and recorded in the seed marker (it is not RID 500).
- A reset snapshot taken after lockdown cannot be re-provisioned without the
  state file; losing it means rebuilding the lab. Acceptable for disposable
  labs, and the reason `--no-lockdown` exists.
- Learners cannot "accidentally" pass a lab by logging in as the built-in
  Administrator.

---

## ADR-0020

### v2: capture every Windows VM's traffic

**Status:** Accepted · 2026-11-29 (v2 scope)

**Context.** For analysis and training, the operator wants a complete packet
record of every lab, openable in Wireshark. Capturing only on the Linux bridge
is insufficient: a bridge forwards known unicast between guest ports without
copying it to the host port, so guest-to-guest traffic (DC↔CA, WS↔CA) would be
missing.

**Decision.**

- Capture on each VM's tap device (`vnetN`, resolved with `virsh domiflist`) for
  the lifetime of the lab. Every frame a guest sends or receives crosses its tap,
  so the union of per-VM captures is complete, including guest-to-guest.
- `./lab capture start|stop|status` controls capture; `--capture-from-boot`
  includes provisioning traffic.
- Output: one pcapng per VM plus an optional merged view, a `manifest.json`
  (VM name, MAC, IP, interface, start/stop, tool versions, seed hash), and
  sha256 sums.
- Ship a Wireshark profile (columns, filters, color rules) and a small `tshark`
  query pack for Kerberos, NTLMSSP, LDAP binds, certsrv, and WSUS.
- Ring-buffer and cap total capture size per lab (default 5 GB, configurable);
  `./lab destroy` removes captures unless `--keep-captures`.

**Consequences.**

- Capture is complete without bridge mirroring or privileged `tc` rules.
- Start order matters: capture must be running before the relay harness or the
  first authentication, or the interesting exchange is lost.
- Disk usage is the main operational risk; the cap and rotation are mandatory.
- Capture alone does not decrypt anything; see ADR-0021.

---

## ADR-0021

### v2: decrypt captured traffic and capture endpoint keys

**Status:** Accepted · 2026-11-29 (v2 scope) · **amended 2026-11-29:** `etw` and `lsass-keylog` adopted; `lsass-keylog` auto-starts with capture; Wireshark pinned to 4.6.10; LSASS weakening is opt-out

**Context.** "Record everything" is only useful if the encrypted protocols can
be read. Two constraints shape the design:

- Kerberos, NTLM, LDAP, and SMB keys are derivable because the lab owns every
  account and password.
- TLS is the hard case. Modern Schannel negotiates ECDHE, so a pcap plus the
  server's private key is **not** enough for TLS 1.2/1.3. Windows Schannel also
  has no native `SSLKEYLOGFILE`. Endpoint key logging is possible by hooking
  Schannel's CNG functions inside `lsass.exe`, and ETW can capture
  pre-encryption plaintext for some components; both are lab-safe opt-ins.

**Decision.** Five modes, selected per lab in `lab.yaml` with `tls.modes`.
`credentials` is always enabled; the rest are opt-in:

| Mode | Mechanism | Covers | Limits |
| --- | --- | --- | --- |
| `credentials` (default) | Kerberos keytab for all lab accounts; NT hashes; SMB2/3 session keys derived from Kerberos | Kerberos AS/TGS, NTLMSSP, LDAP (signing/sealing), SMB2/3 | No TLS payload |
| `etw` | `etwdump` in **every** Windows guest (`DC01`, `CA01`, `WS01`); WinInet, WebIO, LDAP-Client, and SMB providers | Client-side HTTP(S), LDAP/LDAPS, SMB plaintext on each guest; works with TLS 1.3 | Component-specific; no IIS/LDAPS server, RDP, or WinRM; Wireshark 4.6.10 |
| `lsass-keylog` | Hook `ncrypt.dll` in `lsass.exe` (`SslGenerateSessionKeys`, `SslExpandTrafficKeys`, `SslHashHandshake`, `SslExpandExporterMasterKey`); emit SSLKEYLOGFILE and stream it to the host | All Schannel TLS: IIS/certsrv, LDAPS, RDP, WinRM; TLS 1.2 and 1.3 | Admin + `RunAsPPL=0` by default (opt out with `--disable-lsass-weakening`), x64; LSASS crash risk; offsets are build-specific |
| `proxy` | TLS-terminating proxy on the host using each service's exported certificate and key; lab DNS points the service name at the proxy | HTTPS certsrv (ESC8), WSUS (ESC17), LDAPS (ESC13) | Requires channel binding/EPA off on the backend; not transparent to every service |
| `rsa-kx` | Force TLS 1.2 with RSA key exchange (disable ECDHE and TLS 1.3 via Schannel policy) and export server keys | Last resort for a TLS 1.2-only service that cannot be hooked or proxied | Lab-only, weakens realism, TLS 1.3 unsupported |

- Export a keytab containing every lab principal and the TLS private keys into
  `capture/keys/` with `0600`; regenerate per lab and delete with the lab.
- For `lsass-keylog`, run the hook on each TLS **server** VM (`CA01` for
  certsrv, `DC01` for LDAPS/RDP/WinRM, `WS01` when it terminates TLS), stream
  keys to the host on fixed port `1337`, where a small Python TCP client writes
  `capture/keys/<vm>.keys`; merge them into `capture/keys/tls.keys`. The mode
  starts automatically with `./lab capture start`; there is no separate key
  flag. At `capture stop`, the guest copies its complete local keylog to the
  capture share so the host can reconcile any stream gap.
- For `etw`, install `etwdump` in all three Windows guests, write each capture
  locally, and copy it to the per-lab share
  (`\\10.213.NN.1\capture\etw-<vm>.pcapng`) at capture stop. Keep one pcapng per
  VM. ETW frames are synthetic `DLT_ETW` events, not wire packets; do not merge
  them into the host tap pcap.
- The Python key-stream client reconnects and appends on disconnect, and prints
  a timestamped terminal notice on disconnect, reconnect, and any suspected gap.
  At `capture stop`, reconcile the complete per-VM keylog from the capture share
  with the streamed file, deduplicate, and then build `capture/keys/tls.keys`.
- Ship a Wireshark configuration that loads the keytab, the NTLM hashes, and the
  TLS key log, plus documented per-protocol steps.
- By default, provisioning sets `RunAsPPL=0` when `lsass-keylog` is active.
  `--disable-lsass-weakening` leaves LSA protection untouched: if LSASS is
  already unprotected, the mode proceeds automatically; if it is protected, the
  wrapper prompts to continue without `lsass-keylog` (non-interactive runs need
  `--yes`). Snapshot the VM before enabling the mode. Each lab README states
  which modes it uses and what remains opaque.

**Consequences.**

- The default mode decrypts all authentication and directory traffic with no
  protocol changes, which covers most ESC evidence.
- TLS payload visibility requires opting into `etw`, `lsass-keylog`, `proxy`, or
  `rsa-kx`; the project must not claim that a plain pcap plus server key
  decrypts ECDHE.
- `lsass-keylog` is the preferred opt-in for server-side Schannel (IIS, LDAPS,
  RDP, WinRM) and is the only mode that covers all of them with real TLS 1.3
  keys. By default it disables LSA protection and carries an LSASS-crash risk;
  both are acceptable only in a disposable lab. `--disable-lsass-weakening`
  opts out of the LSA change at the cost of this coverage.
- `etw` runs on all three Windows guests and is the cheapest complement for
  client-side components (WSUS, LDAP, SMB). It needs no key material, but it
  cannot see inbound IIS/LDAPS or RDP/WinRM. It runs only inside the manual
  capture window, so the operator controls volume by timing rather than by
  continuous tracing. Output goes to the per-lab share, not through a second
  network pull.
- A key-stream disconnect is visible rather than silent: the client prints a
  notice and reconnects, and the final keylog is reconciled from the share, so a
  dropped live stream does not lose entries written while it was down.
- `proxy` changes the network path and can break channel binding; `rsa-kx`
  changes the cipher suite. Both are documented as analysis modes, not as
  production-representative configurations.
- Key material is sensitive even in a lab; it lives only in `capture/keys/` with
  restricted permissions and is destroyed with the lab.

**Research note.** The survey in
[`tls-decrypt-deep-dive.md`](./tls-decrypt-deep-dive.md) contains the per-flow
coverage table, the `ncrypt.dll` hook details, and the reasons ETW cannot
replace a server-side key log. The `etw` and `lsass-keylog` modes above are
adopted from that research; `rsa-kx` is demoted to a last resort.

---

## ADR-0022

### Separate host IPs for capture share and relay listener

**Status:** Accepted · 2026-11-29

**Context.** Two host services both need TCP 445 on a lab network: the per-lab
SMB capture share (Samba) and the NTLM relay listener (`impacket-smbserver`).
They cannot bind the same address and port. They also have different trust
requirements — the capture share is write-only storage, the relay listener is an
offensive service — so sharing one process would be fragile and hard to audit.

**Decision.**

- `10.213.NN.1` — host primary: Certipy, the capture share
  `\\10.213.NN.1\capture` (Samba, authenticated with a lab-only SMB account;
  guest access disabled), and the ESC17 WSUS TLS listener on 443.
- `10.213.NN.2` — host relay listener: `impacket-smbserver` serving
  `\\10.213.NN.2\relay` for the ESC8/ESC11 harness.
- The lab wrapper adds `.2` as an alias on the isolated bridge, and
  `lab.yaml` records `hosts.relay: 2`.
- Both services bind only to the lab bridge and are removed with the lab.

**Consequences.**

- No port collision; capture and relay can run in the same lab.
- The relay harness target changes to `.2`, so existing references to
  `\\10.213.NN.1\share` are obsolete.
- The host needs one extra IP alias per lab; this must be created and removed by
  the wrapper, and included in the network audit.
- Capture-share failures and relay failures are separate, which makes both
  easier to diagnose.

---

## ADR-0023

### Windows host uses VirtualBox, not Hyper-V

**Status:** Accepted · 2026-11-29

**Context.** Vagrant support under WSL is documented as beta. The operator has a
Windows 11 Pro host with Hyper-V present (WSL2), and wants to run Vagrant from
Windows. Vagrant's Hyper-V provider ignores Vagrantfile networking, cannot set
static IPs, and prompts for a switch; that is incompatible with the fixed
`10.213.NN.0/24` lab plan. VirtualBox supports host-only private networks with
static addresses, which the labs require. VirtualBox can run alongside Hyper-V
through the Windows Hypervisor Platform, though slower.

Windows also owns TCP 445 through `LanmanServer`, which conflicts with a
host-side `impacket-smbserver` relay listener.

**Decision.**

- The Windows provider is **VirtualBox**. `ADCS_PROVIDER` defaults to
  `virtualbox` on Windows and `libvirt` elsewhere.
- The Vagrant helper is provider-aware; the lab `Vagrantfile` only sets
  libvirt-specific management-network options when the provider is libvirt.
- A PowerShell wrapper (`lab.ps1`) mirrors the bash `lab` commands on Windows.
  The bash wrapper remains for Linux/WSL2.
- Hyper-V is **not supported** in this pass; its networking limitations are
  documented rather than worked around with fragile host triggers.
- Windows capture uses VirtualBox NIC tracing (`VBoxManage nictrace`) for wire
  pcap and a shared folder or WinRM pull for ETW/keylog files, not the SMB
  capture share.
- ESC8/ESC11 relay on Windows requires stopping `LanmanServer` while
  `impacket-smbserver` owns 445, or running the relay in a small Linux VM. This
  is documented as a Windows-only concession.

**Consequences.**

- The same lab folder works on Linux/WSL2 and Windows, but the box must be built
  for the chosen provider (`qemu` vs `virtualbox-iso`).
- Windows performance depends on the VirtualBox/Hyper-V coexistence mode; if
  VirtualBox cannot start guests, use WSL2/libvirt or temporarily disable
  Hyper-V.
- Windows capture and relay are less transparent than the Linux host story;
  `docs/windows-host.md` is the operator contract.
- Hyper-V remains a future option only if it grows first-class static networking
  in Vagrant.

---

## ADR-0024

### Optional Windows attacker VM selection

**Status:** Accepted · 2026-11-30 · **amended by ADR-0025:** `verify -InVm` runs the verifier inside the selected VM · **amended by ADR-0026:** VM selection is now the default; the host is opt-in

> **Amended by ADR-0026.** The default `up` now prompts for an existing VM. The
> Windows host requires `-AttackerOnHost` (alias `--attacker-on-host`); there is
> no host fallback and no `-AttackerVm` flag. The body below records the original
> opt-in design.

**Context.** The baseline design puts Certipy on the host and provisions no
attacker VM (ADR-0012). On Windows, users often already have a Kali/Parrot VM in
VirtualBox, and Windows' TCP 445 conflict makes a guest relay listener attractive
for ESC8/ESC11. Forcing the host toolchain is therefore unnecessarily rigid, but
making a VM mandatory would break the single-host, reproducible baseline.

**Decision.**

- The Windows wrapper accepts `-AttackerVm` on `up`. It lists non-lab
  VirtualBox VMs, lets the operator choose one or the host, and attaches a spare
  NIC to the lab host-only adapter (`10.213.1.1`).
- The chosen VM is expected to use `10.213.1.50/24`, DNS `10.213.1.10`.
- The selector does **not** execute commands in the guest. The operator installs
  Certipy/Impacket and runs the documented commands there.
- The choice is recorded in `esc01/.lab/attacker-vm.json`, outside the lab
  snapshot and git.
- The host remains the default. `lab.ps1 verify` still runs on the host unless
  the operator runs the verifier in the VM.
- For ESC8/ESC11, running the relay listener in the attacker VM on `.50` is the
  recommended Windows path because it avoids stopping `LanmanServer`.

**Consequences.**

- The optional VM is a convenience, not part of the reproducible baseline; two
  runs are only comparable if they use the same attacker position and tool
  versions.
- The VM must be powered off to add the NIC; all four VirtualBox NIC slots may
  already be used.
- The guest network/IP configuration is manual; the project does not assume a
  particular Linux distribution or Guest Additions.
- The state file must be removed/reset when switching back to the host attacker.

---

## ADR-0025

### Verify inside the selected attacker VM

**Status:** Accepted · 2026-11-30

**Context.** ADR-0024 attaches an existing VirtualBox VM to the lab network, but
`lab.ps1 verify` still ran the host's PowerShell verifier. On Windows that is
awkward when the real toolchain lives in the Kali VM, and it verifies the lab
from the wrong position. The verifier also must not leave credentials, scripts,
PFX files, or ccaches behind.

**Decision.**

- `.\lab.ps1 verify -InVm` reads `esc01/.lab/attacker-vm.json`, requires Guest
  Additions, and runs the existing `attack/verify.sh` inside the VM.
- Credentials come from `ADCS_GUEST_USER` / `ADCS_GUEST_PASSWORD`, or an
  interactive prompt. They are never written to the state file.
- A stopped VM is started headless and polled for Guest Additions, `bash`, and
  `certipy` for up to five minutes. The VM is left running afterwards.
- The host writes no temporary files. `verify.sh` is normalised to LF in memory,
  base64-encoded, and decoded into the guest through `guestcontrol run`.
- The guest uses exactly one `/tmp/adcs-verify.<guid>/` directory, removed in a
  `finally` block. `verify.sh` runs in a prefixed `mktemp -d` and removes it via
  `trap`. Directories older than 60 minutes are swept at the start of the next
  run, covering an interrupted or hard-killed session.
- Exit codes are preserved: `0` success, `1` exploit failed, `2` lab unhealthy
  or guest prerequisites missing.

**Consequences.**

- `-InVm` supports Linux guests only in v1. A Windows attacker VM would need a
  different verifier and is out of scope.
- Guest tooling is operator-managed; Certipy/Impacket versions can drift from
  the host lockfile and change results.
- Guest Additions and valid guest credentials are prerequisites; `guestcontrol`
  fails without them.
- The wrapper does not stop the VM it started. That is deliberate: the VM may
  be the operator's working environment.
- A hard kill can still leave a guest directory; the next run removes it after
  it is an hour old. Normal errors and Ctrl+C clean up immediately.

---

## ADR-0026

### Attacker VM selection is the Windows default

**Status:** Accepted · 2026-11-30

**Context.** ADR-0024 made an existing VirtualBox VM an opt-in attacker
(`up -AttackerVm`), with the Windows host as the silent default. With Vagrant,
VirtualBox, and Packer installed, the intended Windows workflow is to run the
exploitation from a real Linux attacker VM. A silent host fallback hides the
choice and makes two runs incomparable when they used different attacker
positions.

**Decision.**

- `.\lab.ps1 up` always calls `Select-LabAttackerVm` unless `-AttackerOnHost`
  is passed. `--attacker-on-host` is accepted as an alias.
- Selection runs after `vagrant up root` (which creates the host-only adapter)
  and before `dc`/`ca`/`ws`, so a bad choice costs only the root boot.
- The prompt lists only non-lab VirtualBox VMs; the Windows host is not a menu
  option. An empty selection, invalid number, or no VMs at all is a hard error
  with a message that names `-AttackerOnHost`.
- A VM that already has the lab host-only NIC is reused, even while running. A
  VM without it must be powered off before a spare NIC (1–4) is attached; runtime
  NIC mutation is deliberately not attempted.
- `-AttackerOnHost` removes `.lab\attacker-vm.json` and proceeds without a
  prompt, so `verify -InVm` cannot silently use a stale VM choice.
- `status` prints `Attacker VM: none selected (host mode or not set up yet)`
  when there is no state file.
- `destroy` removes `.lab\attacker-vm.json` but leaves any NIC the selector
  attached to the VM, so the next run can reuse it.

**Consequences.**

- The default Windows path is interactive; CI or unattended runs must pass
  `-AttackerOnHost` explicitly.
- A running VM that lacks the lab NIC fails fast instead of being modified
  underneath the operator.
- The attacker choice is per-lab state, not part of the reproducible box or
  snapshot; `up` must be rerun after `destroy` to select again (or pass
  `-AttackerOnHost`).
- `Select-LabAttackerVm` accepts an internal `-Choice` value for non-interactive
  tests; normal use prompts.
