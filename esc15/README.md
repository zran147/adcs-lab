# ESC15 — Application Policy Injection in V1 Templates

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.
> This lab uses the dedicated pre-November-2024 CA box.

**Certipy wiki:** [ESC15](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc15-arbitrary-application-policy-injection-in-v1-templates-cve-2024-49019-ekuwu)

## How an administrator creates this configuration

On `CA01` (running the `windows-2022-esc15` box):

1. Use the built-in **WebServer** template (schema version **1**).
2. Enable **Supply in the request** and grant `CORP\Domain Users` **Enroll**.
3. Publish it on `CORP-CA`.
4. Do **not** install the November 2024 CVE-2024-49019 fix on the CA.

A V1 template has no separate Application Policies tab. An unpatched CA copies
attacker-supplied Application Policy OIDs from the CSR into the issued
certificate, even when the template does not define them.

`DC01`, `ROOT01`, and `WS01` use the patched baseline box; only the issuing CA
is legacy.

## How to mitigate

1. Patch `CA01` for CVE-2024-49019. This is the primary fix.
2. If patching is impossible, remove enroll rights from the V1 template and
   disable **Supply in the request**.
3. Upgrade the template to schema V2 before adding Application Policies, or
   retire it.
4. `certipy req -application-policies 'Client Authentication'` should no longer
   inject the policy; `./lab verify` exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §14.

## Lab notes

- Target: `CORP\adcsadmin`.
- The verifier refuses to run if `CA01` is on the baseline box.
