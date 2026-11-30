# ADCS Attack Lab — Documentation

A reproducible, one-command-per-technique lab suite for the AD CS privilege
escalation techniques catalogued by Certipy (ESC1–ESC17).

## What this project is

Each ESC gets its own folder containing the Vagrant definition that boots a
small Active Directory domain deliberately misconfigured to be vulnerable to
that technique, plus the exploit and a non-interactive verification script.

The goal is **reproduction and training**, not a general-purpose AD lab:

- `vagrant up` in `escNN/` produces a working, vulnerable domain.
- `attack/verify.sh` proves the technique works (exit code 0).
- `vagrant destroy -f` returns the host to a clean state.
- The same lab can be booted in a **mitigated** variant so defenders can confirm
  that the fix actually blocks the technique.

## Documentation map

| Document | Purpose |
| --- | --- |
| [`application-development-requirements.md`](./application-development-requirements.md) | Scope, personas, functional and non-functional requirements, acceptance tests, folder contract. **Start here.** |
| [`host-setup.md`](./host-setup.md) | WSL2/libvirt/Vagrant/Samba/toolchain bootstrap and verification checklist. |
| [`windows-host.md`](./windows-host.md) | VirtualBox + Vagrant + PowerShell wrapper on a Windows host; capture/relay differences. |
| [`pki-provisioning.md`](./pki-provisioning.md) | Two-tier root/subordinate CA build, AIA/CDP, CRL publication, templates, CA roles. |
| [`esc-lab-matrix.md`](./esc-lab-matrix.md) | Per-ESC lab specification: what is seeded, which VMs are needed, how the exploit is verified. |
| [`capture-runbook.md`](./capture-runbook.md) | Operator procedure for wire/ETW/keylog capture, reconciliation, and Wireshark. |
| [`troubleshooting.md`](./troubleshooting.md) | Host, domain, CA, ESC, relay, and capture failure modes. |
| [`mitigations.md`](./mitigations.md) | Manual, in-place fixes for the running vulnerable guest (not a Vagrant variant). |
| [`tls-decrypt-deep-dive.md`](./tls-decrypt-deep-dive.md) | Research note: Schannel TLS capture/decryption approaches and hooks. |
| [`glossary.md`](./glossary.md) | AD CS, Windows TLS, ESC, and lab terminology. |
| [`adding-an-esc.md`](./adding-an-esc.md) | Folder/seed/verify contract for a new technique. |
| [`architecture-decisions.md`](./architecture-decisions.md) | Decision log (conventional ADR format) for the contested design choices. |

### A note on "ADR"

The project brief calls this an **Application Development Requirements** document,
so that is the name used here. The acronym ADR conventionally means
*Architecture Decision Record*; those are kept separately in
`architecture-decisions.md` so the two artefact types do not get mixed.

## Document status

All current docs are written. `testing-and-ci.md` and `safety-and-legal.md` are
intentionally out of scope for this pass; the acceptance tests live in the
requirements and the safety decisions live in ADR-0011. `mitigations.md` is a
manual runbook for the running guest, not another Vagrant variant.

## Conventions used throughout

| Thing | Value |
| --- | --- |
| Forest / domain | `corp.test` (NetBIOS `CORP`) |
| DC | `DC01` — `dc01.corp.test` |
| Enterprise CA | `CA01` — `ca01.corp.test`, CA name `CORP-CA` (subordinate) |
| Offline root CA | `ROOT01` — `root01.corp.test` (standalone, halted after setup) |
| Workstation | `WS01` — `ws01.corp.test` |
| Attacker | the WSL2 host itself, `10.213.<ESC>.1` — runs Certipy/Impacket and hosts the capture share |
| Relay listener | the same host, `10.213.<ESC>.2` — `impacket-smbserver` for ESC8/ESC11 |
| Subnet | `10.213.<ESC>.0/24` (e.g. ESC1 → `10.213.1.0/24`) |
| Host IPs | `.1` host/attacker + capture share, `.2` relay listener, `.10` DC, `.11` enterprise CA, `.12` root CA, `.20` WS |

Every lab uses a **two-tier PKI**: an offline standalone root (`ROOT01`) issues
the certificate of the domain-joined enterprise subordinate CA (`CA01`). The root
is powered off once setup is complete. Four VMs exist at provision time; three
run in steady state. Only one lab runs at a time.

### Lab accounts

All accounts use the password `Passw0rd!`.

| Account | Purpose |
| --- | --- |
| `CORP\adcsadmin` | Domain Admin / Enterprise Admin. Interactive login so the operator can inspect AD CS, templates, and CA configuration in the GUI. |
| `CORP\Administrator` | Built-in domain admin. Password randomised and account disabled after provisioning; not usable. |
| `CORP\attacker` | Ordinary domain user. Every exploit starts from this account. |
| `CORP\victim` | Ordinary user. Target of the ESC9/ESC10 UPN-manipulation steps. |

The relay harness is not an account: it is a scheduled task on `DC01` running as
`SYSTEM`, so the relayed principal is the machine account `DC01$`.

The capture share uses a lab-only Samba account (`labshare` / `Passw0rd!`), not
guest access; the relay listener on `.2` is anonymous and only captures the NTLM
exchange.

For v2, every lab gains full packet capture and a decryption profile for
Wireshark; see ADR-0020 and ADR-0021.

`.test` is used instead of `.local` to avoid mDNS collisions and to make clear
that the domain is synthetic.

## Status

Documentation is complete. Implementation has started: `esc01/` is the
first scaffold (Vagrantfile, provisioning scripts, seed, exploit, verifier), and
the other 16 labs currently contain READMEs only. The esc01 scaffold has not
been booted against the pinned boxes yet. It runs from Linux/WSL2 with libvirt or
from Windows with VirtualBox; see the host guides.
