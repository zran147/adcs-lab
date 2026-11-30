# ESC8 — NTLM Relay to Web Enrollment

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC8](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc8-ntlm-relay-to-ad-cs-web-enrollment)

## How an administrator creates this configuration

On `CA01`:

1. Install the **Certification Authority Web Enrollment** role service
   (`ADCS-Web-Enrollment`).
2. Enable HTTP for `/certsrv`, or enable HTTPS **without** Extended Protection
   for Authentication (EPA/channel binding).
3. Ensure the IIS site offers NTLM and anonymous access is off.
4. Confirm `DC01$` can enroll in the **DomainController** template (the default
   Domain Controllers permission).

The lab adds a deterministic authentication source: a scheduled task on `DC01`
running as `SYSTEM` authenticates to `\\10.213.NN.2\relay` every 60 seconds.
The host runs `impacket-smbserver` on `.2` and relays the NTLM exchange to
`/certsrv` on `CA01`.

## How to mitigate

Preferred: remove Web Enrollment if the lab does not need it.

```powershell
Uninstall-WindowsFeature ADCS-Web-Enrollment
```

If it must stay:

1. Require HTTPS.
2. Enable EPA on the `/certsrv` application.
3. Disable NTLM on `/certsrv`; require Kerberos or certificate auth.
4. Disable anonymous access.
5. `certipy relay` should get no certificate; `./lab verify` exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §8.

## Lab notes

- Target: the `DC01$` machine account; the certificate leads to DCSync.
- `.1` is the capture share, `.2` is the relay listener; do not merge them.
