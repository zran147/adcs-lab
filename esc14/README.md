# ESC14 — Weak Explicit Certificate Mapping

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC14](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc14-weak-explicit-certificate-mapping)

## How an administrator creates this configuration

On `DC01`:

1. Pick a privileged account, `adcsadmin`.
2. Set its `altSecurityIdentities` attribute to a weak, non-cryptographic
   mapping:

```powershell
Set-ADUser adcsadmin -Replace @{altSecurityIdentities=@('X509:<S>CN=adcsadmin')}
```

3. On `CA01`, duplicate the **User** template as `ESC14-Cert`.
4. Allow enrollee-supplied subject and keep a **Client Authentication** EKU.
5. **Security** → grant `CORP\attacker` **Enroll**.
6. Publish the template on `CORP-CA`.

`attacker` requests a certificate with `CN=adcsadmin`; the explicit mapping
makes the DC treat it as `adcsadmin`.

## How to mitigate

1. Inspect `altSecurityIdentities` on privileged accounts:

```powershell
Get-ADUser adcsadmin -Properties altSecurityIdentities |
  Select-Object -ExpandProperty altSecurityIdentities
```

2. Remove CN-only or otherwise weak mappings. Replace them with a strong mapping
   such as issuer DN + serial (`X509:<I>...<SR>...`) or
   `X509:<SHA1-PUKEY>...`.
3. Audit other privileged accounts for the same pattern.
4. A certificate with `CN=adcsadmin` should no longer authenticate as
   `adcsadmin`; `./lab verify` exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §13.

## Lab notes

- Target: `CORP\adcsadmin`.
- Certipy does not detect or exploit ESC14 automatically; the verifier is
  hand-written.
