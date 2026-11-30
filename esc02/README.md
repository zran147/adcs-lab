# ESC2 — Any Purpose Certificate Template

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC2](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc2-any-purpose-certificate-template)

## How an administrator creates this configuration

On `CA01`:

1. Duplicate the built-in **User** template as `ESC2-AnyPurpose`.
2. **Extensions** → **Application Policies** → add **Any Purpose**
   (`2.5.29.37.0`), or remove all EKUs (an empty EKU list also means any
   purpose).
3. **Security** → grant `CORP\Domain Users` **Enroll**.
4. **Issuance Requirements** → no manager approval, **0** authorized
   signatures.
5. Publish the template on `CORP-CA`.

Any Purpose implicitly includes Client Authentication and Certificate Request
Agent, so the same certificate can be used for logon or as an enrollment agent.

## How to mitigate

1. Replace **Any Purpose** with the specific EKUs the template needs (Client
   Authentication, Server Authentication, etc.).
2. If the template legitimately needs no EKU, treat it as Any Purpose: remove
   enroll rights and require approval, or retire it.
3. Apply the same restriction to any duplicated template that inherited an
   empty EKU list.
4. `certipy find -vulnerable` should no longer report ESC2; `./lab verify`
   should exit `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §2.

## Lab notes

- Target: `CORP\adcsadmin`; request as `CORP\attacker`.
- The certificate can be used directly or as an enrollment agent; the verifier
  uses the documented path.
