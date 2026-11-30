# ESC7 — Dangerous CA Permissions

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC7](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc7-dangerous-permissions-on-ca)

## How an administrator creates this configuration

On `CA01`:

1. Open `certsrv.msc` → right-click `CORP-CA` → **Properties** → **Security**.
2. Add `CORP\attacker` with **Manage CA**. Do **not** grant **Manage
   Certificates** yet; the exploit should add that role itself.
3. Leave the **SubCA** template unpublished. Do not grant `attacker` Enroll on
   it.
4. Leave request disposition at **Issue**; the request will be denied for lack
   of enrollment rights and can be issued by an officer.

With `Manage CA`, the attacker can add themselves as an officer, publish
`SubCA`, request it, and approve their own request.

## How to mitigate

1. Remove **Manage CA** and **Manage Certificates** from `attacker` and from
   broad groups (`Authenticated Users`, `Domain Users`).
2. Remove `SubCA` from the CA issuance list if it is not needed
   (`Remove-CATemplate -Name SubCA` or the CA console).
3. Keep CA officer roles to named PKI administrators.
4. `certipy ca -add-officer` should fail; `./lab verify` exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §7.

## Lab notes

- Target: `CORP\adcsadmin`; the `SubCA` certificate is used to forge a
  client-auth certificate.
- Do not seed enroll rights or `Manage Certificates`; that skips the exercise.
