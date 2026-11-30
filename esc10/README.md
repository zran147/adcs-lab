# ESC10 — Weak Schannel Certificate Mapping

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC10](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc10-weak-certificate-mapping-for-schannel-authentication)

## How an administrator creates this configuration

On `DC01`:

1. Set `HKLM\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\CertificateMappingMethods`
   to a value that includes the UPN bit `0x4` (for example `0x1F`).
2. Restart the DC (or at least the relevant services) so Schannel picks it up.
3. Grant `CORP\attacker` **GenericWrite** on `CORP\victim`.
4. Ensure `CORP\victim` can enroll in the default **User** template.

No template flag is required. The attack changes the victim's UPN to `DC01$`,
enrolls for a normal client-auth certificate, reverts the UPN, and authenticates
over LDAPS.

## How to mitigate

On every DC, remove the UPN bit from `CertificateMappingMethods`:

```powershell
$p = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL'
$v = (Get-ItemProperty $p -Name CertificateMappingMethods).CertificateMappingMethods
Set-ItemProperty $p -Name CertificateMappingMethods -Value ($v -band -bnot 0x4) -Type DWord
```

Also set `StrongCertificateBindingEnforcement = 2`, restart `Kdc`, and remove
`GenericWrite` from the victim. The LDAP bind should remain `attacker`, not
`DC01$`; `./lab verify` exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §10.

## Lab notes

- Target: the `DC01$` machine account over LDAPS.
- This is a Schannel path, not PKINIT; the verifier asserts on the LDAP bind
  identity, not a TGT.
