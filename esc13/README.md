# ESC13 — Issuance Policy Linked to a Privileged Group

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC13](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc13-issuance-policy-with-privileged-group-linked)

## How an administrator creates this configuration

On `DC01`:

1. Create a group `ESC13-Priv` with **no members**, and grant it
   `Replicating Directory Changes All` (enough to DCSync).
2. In `ADSIEdit.msc`, create an OID object under
   `CN=OID,CN=Public Key Services,CN=Services,CN=Configuration,DC=corp,DC=test`.
3. Set its `msDS-OIDToGroupLink` attribute to the DN of `ESC13-Priv`.
4. On `CA01`, duplicate the **User** template as `ESC13-Vuln`.
5. Keep **Client Authentication** and add the OID as an **Issuance Policy**
   (`msPKI-Certificate-Policy`).
6. **Security** → grant `CORP\Domain Users` **Enroll**.
7. Publish the template on `CORP-CA`.

When `attacker` authenticates with the certificate, the KDC reads the OID,
follows the link, and adds `ESC13-Priv` to the PAC.

## How to mitigate

1. Clear `msDS-OIDToGroupLink` on the OID object.
2. Remove the OID from the template's issuance policy, or remove the template's
   client-auth EKU.
3. Remove `Replicating Directory Changes All` from `ESC13-Priv`; delete the
   empty group if unused.
4. The TGT PAC should no longer contain the group; DCSync fails; `./lab verify`
   exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §12.

## Lab notes

- Target: any account the certificate is issued to (`attacker`), with DCSync
  through the linked group.
- The group must have no direct members or the lab proves nothing.
- DCSync must use the Kerberos TGT, not the NT hash, so the PAC group is
  honoured. The host needs a temporary `dc01.corp.test` hosts entry.
