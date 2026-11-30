# ESC17 — Enrollee-Supplied Subject for Server Authentication

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC17](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc17-enrollee-supplied-subject-for-server-authentication)

## How an administrator creates this configuration

On `CA01`:

1. Duplicate the **WebServer** template as `ESC17-Vuln` (or use it directly).
2. Enable **Supply in the request**.
3. Keep the **Server Authentication** EKU.
4. **Security** → grant `CORP\Domain Users` **Enroll**.
5. Publish the template on `CORP-CA`.

On `WS01`:

1. Configure Windows Update through policy/registry to use
   `https://wsus.corp.test`.
2. Add a DNS A record so `wsus.corp.test` resolves to `10.213.NN.1` (the host).

The host can then request a certificate with `-dns wsus.corp.test`, present it
as the WSUS server, and capture `WS01$`'s authentication or serve a malicious
update.

## How to mitigate

1. On `ESC17-Vuln`, clear **Supply in the request** and remove the **Server
   Authentication** EKU if it is not needed.
2. Remove **Enroll** from `Domain Users`; require manager approval if the
   template must stay.
3. Remove the `wsus.corp.test` A record and the WSUS policy if the service is
   not required.
4. A request with `-dns wsus.corp.test` should be denied; `./lab verify` exits
   `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §16.

## Lab notes

- Default proof: `WS01$` machine account authenticated to the host's LDAP relay.
- Opt-in `--update-exec`: malicious-update code execution on `WS01`.
- No separate WSUS VM; the host impersonates the service.
