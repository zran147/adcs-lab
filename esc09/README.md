# ESC9 — No Security Extension on the Template

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC9](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc9-no-security-extension-on-certificate-template)

## How an administrator creates this configuration

On `CA01`:

1. Duplicate the **User** template as `ESC9-Vuln`.
2. Keep **Client Authentication** in the EKU list.
3. Set `CT_FLAG_NO_SECURITY_EXTENSION` (`0x80000`) in the template's
   `msPKI-Enrollment-Flag`. The template UI does not expose this consistently;
   use ADSIEdit/`Set-ADObject` or a `certutil` template edit.
4. **Security** → grant `CORP\victim` **Enroll**.
5. Publish the template on `CORP-CA`.

On `DC01`:

1. Set
   `HKLM\SYSTEM\CurrentControlSet\Services\Kdc\StrongCertificateBindingEnforcement`
   to `1` (compatibility).
2. Restart the KDC service.
3. Grant `CORP\attacker` **GenericWrite** on `CORP\victim` so it can change the
   victim's UPN.

The attack changes the victim's UPN to `adcsadmin`, enrolls as the victim, then
reverts the UPN and authenticates.

## How to mitigate

1. Clear `CT_FLAG_NO_SECURITY_EXTENSION` from the template.
2. Set `StrongCertificateBindingEnforcement = 2` on every DC and restart KDC.
3. Remove `GenericWrite`/`WriteProperty` on the victim from `attacker`.
4. Re-requested certificates must contain the SID extension; the UPN-swap chain
   should fail; `./lab verify` exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §9.

## Lab notes

- Target: `CORP\adcsadmin`; victim: `CORP\victim`.
- The UPN must be reverted before authentication; that is part of the exploit.
