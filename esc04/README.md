# ESC4 — Template Hijacking

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC4](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc4-template-hijacking)

## How an administrator creates this configuration

On `CA01`:

1. Publish a normal template such as **User** as `ESC4-Target`. It should start
   secure: subject built from AD, no broad enroll, no client-auth abuse.
2. Open `certtmpl.msc` → `ESC4-Target` → **Security** → **Advanced**.
3. Add `CORP\attacker` with **WriteDacl**, **WriteOwner**, or **WriteProperty**
   on the template object. In AD terms, this is an ACE on the
   `pKICertificateTemplate` object, not an enroll right.
4. Do not grant `attacker` Enroll. The point is that the attacker can rewrite
   the template first.
5. Ensure the template is published on `CORP-CA`.

The attacker can now add enrollee-supplied subject, a client-auth EKU, and
enroll rights, then request a certificate.

## How to mitigate

1. `certtmpl.msc` → `ESC4-Target` → **Security** → remove `attacker` and any
   broad group with write rights.
2. Restore the intended template settings: subject from AD, correct EKUs, no
   broad enroll.
3. Audit all template ACLs for `WriteDacl`, `WriteOwner`, `WriteProperty`, and
   `FullControl` granted outside the PKI administrators.
4. `certipy template` should fail to write; `certipy find` should not report
   ESC4; `./lab verify` exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §4.

## Lab notes

- Target: `CORP\adcsadmin`; `CORP\attacker` has the template ACE.
- The verifier rewrites the template, requests a certificate, then restores the
  saved template.
