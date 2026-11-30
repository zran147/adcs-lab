# ESC5 — Vulnerable PKI Object Access Control

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC5](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc5-vulnerable-pki-object-access-control)

## How an administrator creates this configuration

Default mode: `ntauth` (single domain, two-tier PKI).

1. On `DC01`, open `ADSIEdit.msc` and connect to the Configuration naming
   context.
2. Navigate to
   `CN=NTAuthCertificates,CN=Public Key Services,CN=Services,CN=Configuration,DC=corp,DC=test`.
3. **Properties** → **Security** → **Advanced** → add `CORP\attacker` with
   **WriteProperty** on the `cACertificate` attribute (or `GenericWrite`).
4. Do not grant write on the whole `Public Key Services` container; scope the
   ACE to the attribute that matters.

With that right, `attacker` can add a rogue CA certificate to the store of CAs
trusted for domain authentication, then forge a certificate for `adcsadmin`.

Optional variants (`esc5.mode`) are `aia-cdp`, `ca-acl`, and the forest-wide
`forest-da-to-ea`; they use different objects and are documented in
`docs/esc-lab-matrix.md`.

## How to mitigate

1. Remove the rogue CA certificate from `NTAuthCertificates`
   (`certutil -store NTAuth`, then `ADSIEdit`/`certutil -delstore`).
2. Remove `WriteProperty`/`WriteDacl` for `attacker` on the object.
3. Audit `AIA`, `CDP`, and the `Certification Authorities` container for the
   same ACE.
4. The forged certificate should no longer authenticate; `./lab verify` exits
   `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §5.

## Lab notes

- Target: `CORP\adcsadmin`.
- The rogue CA keypair is generated on the host during provisioning; the
  attacker only writes the certificate into AD.
- The forest variant adds a child domain and is a separate topology.
