# ESC1 — Enrollee-Supplied Subject for Client Authentication

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

> **Scaffold status:** the Vagrant/provisioning path exists but has not been
> booted against the pinned boxes yet; capture is not implemented. Treat it as
> the reference structure for the other labs.

**Certipy wiki:** [ESC1](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc1-enrollee-supplied-subject-for-client-authentication)

## How an administrator creates this configuration

On `CA01`:

1. Open `certtmpl.msc` and duplicate the built-in **User** template as
   `ESC1-Vuln`.
2. **Subject Name** → select **Supply in the request**. This sets
   `CT_FLAG_ENROLLEE_SUPPLIES_SUBJECT`.
3. **Extensions** → **Application Policies** → add **Client Authentication**
   (and, if desired, **Smart Card Logon**).
4. **Security** → grant `CORP\Domain Users` **Enroll**. Remove broad enroll
   rights from any group that should not use the template.
5. **Issuance Requirements** → no manager approval, **0** authorized
   signatures.
6. **General** → publish the template on `CORP-CA` (Certificate Templates →
   New → Certificate Template to Issue).

No CA registry change is needed; the template itself is the misconfiguration.

> **Scaffold note:** the first `Seed-Esc01` implementation edits the built-in
> `User` template in place because template cloning is not automated yet. A
> later revision should clone it as `ESC1-Vuln`; the exposure is identical.

## Why it is exploitable

`attacker` can request a certificate with any UPN/SID in the SAN because the
template lets the enrollee supply the subject. The CA signs it, and the DC maps
it to the target account through PKINIT. The `-sid` value is what keeps the
attack working on a patched DC.

## How to mitigate

1. `certtmpl.msc` → `ESC1-Vuln` → **Subject Name** → **Build from this Active
   Directory information**; clear **Supply in the request**.
2. **Security** → remove **Enroll** from `Domain Users`; grant only the group
   that legitimately needs it.
3. If supply-in-request is required, enable **CA certificate manager approval**
   and/or authorized signatures.
4. Remove Client Authentication / Smart Card Logon if the template does not
   need them, or retire the template.
5. Re-run `certipy find -vulnerable`; it should no longer report ESC1.
   `./lab verify` should exit `1`.

The exact commands are in [`../docs/mitigations.md`](../docs/mitigations.md)
§1.

## Lab notes

- Target: `CORP\adcsadmin` (Domain Admin).
- `CORP\attacker` performs the request; `adcsadmin` is only for inspection.
- Linux/WSL2: `./lab up`, `./lab verify`, `./lab reset`, `./lab destroy`.
- Windows: `.\lab.ps1 up`, `.\lab.ps1 verify`, `.\lab.ps1 reset`,
  `.\lab.ps1 destroy`.
