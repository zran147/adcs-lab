# ESC16 — Security Extension Disabled on the CA

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC16](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc16-security-extension-disabled-on-ca-globally)

## How an administrator creates this configuration

On `CA01`:

```cmd
certutil -getreg policy\DisableExtensionList
certutil -setreg policy\DisableExtensionList +1.3.6.1.4.1.311.25.2
net stop certsvc
net start certsvc
```

That adds the SID security extension OID to the CA-wide disabled list, so every
certificate issued by `CORP-CA` lacks the extension.

On `DC01`, either:

- set `StrongCertificateBindingEnforcement = 1` (compatibility), or
- pair the lab with **ESC6** so a SAN SID URL is accepted even in full
  enforcement.

The default lab uses compatibility mode.

## How to mitigate

```cmd
certutil -getreg policy\DisableExtensionList
certutil -setreg policy\DisableExtensionList -1.3.6.1.4.1.311.25.2
net stop certsvc
net start certsvc
```

Also set `StrongCertificateBindingEnforcement = 2` on every DC and restart
`Kdc`. New certificates must contain the SID extension; the UPN-swap chain
should fail; `./lab verify` exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §15.

## Lab notes

- Target: `CORP\adcsadmin`; victim: `CORP\victim`.
- This is the CA-wide version of ESC9; any client-auth template is usable once
  the extension is missing.
