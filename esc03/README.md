# ESC3 — Enrollment Agent Certificate Template

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC3](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc3-enrollment-agent-certificate-template)

## How an administrator creates this configuration

On `CA01`:

1. Duplicate the built-in **Enrollment Agent** template as `ESC3-Agent`.
2. Keep the **Certificate Request Agent** EKU
   (`1.3.6.1.4.1.311.20.2.1`).
3. **Security** → grant `CORP\Domain Users` **Enroll**.
4. **Issuance Requirements** → no manager approval, **0** authorized
   signatures.
5. Publish `ESC3-Agent` on `CORP-CA`.
6. Leave a target template such as **User** at its defaults: no authorized
   signatures and no issuance policy that restricts which agents may enroll on
   behalf of another user.

The agent template is the first half; the permissive target template is the
second half.

## How to mitigate

1. Remove the **Certificate Request Agent** EKU from the agent template, or
   remove enroll rights from `Domain Users`.
2. On every target template, open **Issuance Requirements** and require at least
   one authorized signature. If the template is V2+, add an issuance policy that
   only trusted agents hold.
3. Remove unused agent templates from the CA issuance list.
4. `certipy req -on-behalf-of` should fail; `./lab verify` exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §3.

## Lab notes

- Target: `CORP\adcsadmin`; agent enrollment as `CORP\attacker`.
- The verifier requests the agent cert, then requests on behalf of `adcsadmin`
  from the `User` template.
