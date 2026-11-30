# Manual Mitigations on a Running Lab

| Field | Value |
| --- | --- |
| Scope | Mitigate an already-running vulnerable lab, in place |
| Not | A new Vagrant variant; no rebuild, no second lab definition |
| Related | ADR-0010, ADR-0019, `esc-lab-matrix.md`, `troubleshooting.md` |

This is a blue-team runbook. Log in to the running guest as `CORP\adcsadmin`,
apply the steps, and confirm the exploit now fails. The changes are manual and
disposable: `./lab reset` reverts to the post-provision snapshot and brings the
vulnerability back.

Use it to answer "does this fix actually stop the technique?" without rebuilding
the domain.

---

## 0. Rules of engagement

1. **Snapshot first.** `./lab snapshot` (or `vagrant snapshot save clean`). Manual
   changes are easy to make and hard to unwind.
2. **Baseline the exploit.** Run `./lab verify`; it must exit `0` before you
   change anything. If it already fails, fix the lab first.
3. **Apply one mitigation at a time.** Re-run `./lab verify` after each change so
   you know which setting mattered.
4. **Expect exit `1`.** `verify` failing after the fix is the success condition.
5. **Reset when done.** `./lab reset` restores the vulnerable state; do not carry
   manual changes into the next exercise.

Some changes restart `CertSvc` or `Kdc`; do them on a snapshot, not on a lab you
care about.

Useful baseline commands:

```powershell
# Run as adcsadmin on the relevant guest
certipy find -u attacker@corp.test -p 'Passw0rd!' -dc-ip 10.213.NN.10 -stdout
```

```bash
# On the host
./lab verify
```

---

## 1. ESC1 — Enrollee-supplied subject for client authentication

**Vulnerable setting:** a client-auth template with "Supply in the request" and
broad enroll rights.

**Mitigate:**

1. Open `certtmpl.msc` on `CA01` (or `certutil -template` from an admin shell).
2. Template → Properties → **Subject Name**:
   - select **Build from this Active Directory information**;
   - clear **Supply in the request**.
3. **Security** tab: remove **Enroll** for `Domain Users`/`Authenticated Users`;
   grant it only to the intended group.
4. **Issuance Requirements**: enable **CA certificate manager approval** and/or
   require authorized signatures if the template must keep supply-in-request.
5. If the client-auth EKU is not needed, remove it under **Extensions**.

**Verify:**

```powershell
certipy find -u attacker@corp.test -p 'Passw0rd!' -dc-ip 10.213.NN.10 -stdout -vulnerable
```

No `ESC1` line, and `./lab verify` fails because the request is denied.

---

## 2. ESC2 — Any Purpose template

**Mitigate:**

1. Remove the **Any Purpose** EKU (`2.5.29.37.0`) from the template; set specific
   EKUs (Client Auth, Server Auth, etc.).
2. If the template legitimately needs no EKU, treat it as Any Purpose and remove
   enroll rights instead.
3. Remove enroll for broad groups; require approval for sensitive templates.

**Verify:** `certipy find` no longer reports `ESC2`; a cert from the template is
not usable for client auth or as an enrollment agent.

---

## 3. ESC3 — Enrollment agent

**Mitigate:**

1. On the agent template, remove the **Certificate Request Agent** EKU
   (`1.3.6.1.4.1.311.20.2.1`) or remove enroll rights for `Domain Users`.
2. On target templates, open **Issuance Requirements** and require at least one
   authorized signature, with an application policy that only trusted agents
   hold.
3. Remove unused agent templates from the CA's issuance list (`Remove-CATemplate`
   or `certsrv.msc`).

**Verify:** `certipy req -on-behalf-of` fails with an enrollment/issuance error.

---

## 4. ESC4 — Template hijacking

**Vulnerable setting:** `CORP\attacker` has `WriteDacl`, `WriteOwner`,
`WriteProperty`, or `FullControl` on the template object.

**Mitigate:**

1. Open `certtmpl.msc` → template → **Security**.
2. Remove `attacker` (and any broad group) from the ACL. Keep only the PKI
   administrators.
3. If the template was already rewritten, restore the intended settings:
   subject from AD, correct EKUs, no broad enroll, approval as needed.
4. Optional command-line check:

```powershell
dsacls "CN=ESC4-Target,CN=Certificate Templates,CN=Public Key Services,CN=Services,CN=Configuration,DC=corp,DC=test"
```

**Verify:** `certipy template` fails to write; `certipy find` no longer shows
`ESC4`.

---

## 5. ESC5 — Weak ACL on a PKI object

**Vulnerable setting:** `attacker` can write a PKI object, by default the
`cACertificate` attribute of `CN=NTAuthCertificates`.

**Mitigate:**

1. Remove the rogue CA certificate from `NTAuthCertificates`:
   - `certutil -store NTAuth` to list;
   - remove the attacker CA with `certutil -delstore NTAuth <thumbprint>` or,
     if that does not touch AD, use `ADSIEdit.msc` and delete the value from
     `cACertificate`.
2. Remove `WriteProperty`/`WriteDacl` for `attacker` on the object:
   `ADSIEdit.msc` → Security, or `dsacls` on the object DN.
3. Audit the other PKI objects from `esc-lab-matrix.md` (AIA, CDP, CA container)
   for the same ACE.

**Verify:** `certipy auth` with the forged rogue-CA certificate no longer yields
a TGT.

---

## 6. ESC6 — CA allows SAN via request attributes

**Mitigate on `CA01`:**

```cmd
certutil -getreg policy\EditFlags
certutil -setreg policy\EditFlags -EDITF_ATTRIBUTESUBJECTALTNAME2
net stop certsvc
net start certsvc
```

**Verify:**

```powershell
certipy find ... -stdout
```

`User Specified SAN` should be `Disabled`. A request with `-upn`/`-sid` no longer
gets the attacker-supplied SAN.

> ESC6 alone is not exploitable on a patched DC with the SID extension. If the
> lab also has ESC9/ESC16, fix those too; otherwise the chain still works.

---

## 7. ESC7 — Dangerous CA permissions

**Mitigate on `CA01`:**

1. Open `certsrv.msc` → CA → Properties → **Security**.
2. Remove `Manage CA` and `Manage Certificates` from `attacker` and from broad
   groups (`Authenticated Users`, `Domain Users`).
3. Remove the `SubCA` template from the issuance list if it is not needed:
   `Remove-CATemplate -Name SubCA` or `certsrv.msc` → Certificate Templates.
4. Keep CA officer roles to named PKI administrators.

**Verify:**

```bash
certipy ca -u attacker@corp.test -p 'Passw0rd!' -dc-ip 10.213.NN.10 -ca CORP-CA -add-officer attacker
```

It should fail with access denied. `-enable-template SubCA` should also fail.

---

## 8. ESC8 — NTLM relay to Web Enrollment

**Mitigate on `CA01`:**

Preferred: remove the role if the lab does not need it.

```powershell
Uninstall-WindowsFeature ADCS-Web-Enrollment
```

If Web Enrollment must stay:

1. Require HTTPS.
2. Enable **Extended Protection for Authentication (EPA)** on the `/certsrv`
   application in IIS.
3. Disable NTLM on `/certsrv`; use Negotiate/Kerberos or certificate auth.
4. Disable anonymous access.
5. Do not expose `/certsrv` over plain HTTP.

**Verify:** `certipy relay` gets no certificate; `certipy find` shows HTTP
disabled and EPA enabled. With HTTP still enabled, assume it is relayable.

---

## 9. ESC9 — No security extension on the template

**Mitigate:**

1. On the template, clear `CT_FLAG_NO_SECURITY_EXTENSION` (`0x80000`) from
   `msPKI-Enrollment-Flag`.
2. On every DC, set full strong binding:

```powershell
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Kdc' `
  -Name StrongCertificateBindingEnforcement -Value 2 -Type DWord
Restart-Service Kdc
```

3. Remove `GenericWrite`/`WriteProperty` on the victim account from `attacker`.
4. Re-request a certificate; it should contain the SID extension.

**Verify:** the UPN-swap + `certipy auth` chain fails; the certificate shows a
`Security Extension SID`.

---

## 10. ESC10 — Weak Schannel mapping

**Mitigate:**

1. On every DC, remove the UPN bit (`0x4`) from the Schannel mapping methods:

```powershell
$p = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL'
$v = (Get-ItemProperty $p -Name CertificateMappingMethods).CertificateMappingMethods
Set-ItemProperty $p -Name CertificateMappingMethods -Value ($v -band -bnot 0x4) -Type DWord
```

2. Set `StrongCertificateBindingEnforcement = 2` on the DC (same as ESC9).
3. Restart `Kdc` (and reboot if the Schannel cache persists).
4. Remove `GenericWrite` on the victim account.

**Verify:** `certipy auth -ldap-shell` binds as `attacker`, not `DC01$`.

---

## 11. ESC11 — NTLM relay to the CA RPC interface

**Mitigate on `CA01`:**

```cmd
certutil -getreg CA\InterfaceFlags
certutil -setreg CA\InterfaceFlags +IF_ENFORCEENCRYPTICERTREQUEST
net stop certsvc
net start certsvc
```

**Verify:**

```powershell
certipy find ... -stdout
```

`Enforce Encryption for Requests` should be `Enabled`. `certipy relay` to
`rpc://10.213.NN.11` fails.

---

## 12. ESC13 — Issuance policy linked to a privileged group

**Mitigate:**

1. Clear the OID-to-group link:

```powershell
Set-ADObject -Identity "CN=<OID>,CN=OID,CN=Public Key Services,CN=Services,CN=Configuration,DC=corp,DC=test" `
  -Clear msDS-OIDToGroupLink
```

2. Remove the OID from the template's `msPKI-Certificate-Policy` (or remove the
   template's client-auth EKU).
3. Remove `Replicating Directory Changes All` from `ESC13-Priv` and delete the
   empty group if unused.

**Verify:** the TGT PAC no longer contains the linked group; DCSync fails.

---

## 13. ESC14 — Weak explicit certificate mapping

**Mitigate:**

1. Inspect the privileged account:

```powershell
Get-ADUser adcsadmin -Properties altSecurityIdentities |
  Select-Object -ExpandProperty altSecurityIdentities
```

2. Remove a CN-only mapping (`X509:<S>CN=...`) or replace it with a strong
   mapping (`X509:<I>...<SR>...` or `X509:<SHA1-PUKEY>...`):

```powershell
Set-ADUser adcsadmin -Clear altSecurityIdentities
# or -Replace @{altSecurityIdentities=@('X509:<I>...<SR>...')}
```

3. Audit other privileged accounts for the same weak pattern.

**Verify:** a certificate with `CN=adcsadmin` from the lab template no longer
authenticates as `adcsadmin`.

---

## 14. ESC15 — Application policy injection in V1 templates

**Mitigate:**

1. Patch `CA01` for CVE-2024-49019 (the baseline box is patched; the ESC15 lab
   uses the legacy box).
2. If the CA cannot be patched, remove enroll rights from the V1 template and
   disable **Supply in the request**.
3. Upgrade the template to schema V2 before adding Application Policies, or
   retire it.
4. Restrict enrollment and require manager approval.

**Verify:** `certipy req -application-policies 'Client Authentication'` no longer
produces a certificate with the injected policy; `./lab verify` fails.

> This is the only mitigation that is primarily patch-level. On an unpatched CA,
> template restrictions are the compensating control.

---

## 15. ESC16 — Security extension disabled on the CA

**Mitigate on `CA01`:**

```cmd
certutil -getreg policy\DisableExtensionList
certutil -setreg policy\DisableExtensionList -1.3.6.1.4.1.311.25.2
net stop certsvc
net start certsvc
```

Also set `StrongCertificateBindingEnforcement = 2` on every DC and restart
`Kdc`.

**Verify:** a newly issued certificate contains the SID extension;
`certipy find` no longer reports `ESC16`; UPN-swap auth fails.

---

## 16. ESC17 — Enrollee-supplied subject for server authentication

**Mitigate:**

1. On `ESC17-Vuln`, remove the **Server Authentication** EKU or clear
   **Supply in the request**.
2. Remove enroll rights for `Domain Users`; require approval if the template
   must stay.
3. Remove the `wsus.corp.test` A record / WSUS policy if the service is not
   needed.

**Verify:** a request with `-dns wsus.corp.test` is denied; the WSUS TLS
impersonation and machine-account relay fail.

---

## 17. ESC12 — YubiHSM2

There is no in-lab exploit; ESC12 is documentation-only. The practical
mitigations are:

- patch the YubiHSM2 software/firmware and the CA host;
- remove unnecessary local administrator rights from the CA;
- restrict interactive logon to the CA;
- monitor HSM/KSP access and CA signing events.

No `./lab verify` assertion exists for ESC12.

---

## 18. After-action checks

```bash
./lab verify          # expect exit 1
./lab reset           # restore the vulnerable snapshot
./lab verify          # expect exit 0 again
```

Record what you changed and which check failed; that is the useful output for a
blue-team comparison. Do not leave a manually mitigated lab running and call it
a new baseline; the seed marker and snapshot are the source of truth.
