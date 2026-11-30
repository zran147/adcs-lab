# ESC11 — NTLM Relay to the CA RPC Interface

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC11](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc11-ntlm-relay-to-ad-cs-rpc-interface)

## How an administrator creates this configuration

On `CA01`:

```cmd
certutil -getreg CA\InterfaceFlags
certutil -setreg CA\InterfaceFlags -IF_ENFORCEENCRYPTICERTREQUEST
net stop certsvc
net start certsvc
```

Removing `IF_ENFORCEENCRYPTICERTREQUEST` lets the MS-ICPR RPC interface accept
NTLM-authenticated requests without packet privacy. No Web Enrollment role is
needed.

The lab reuses the ESC8 deterministic harness: a scheduled task on `DC01` as
`SYSTEM` authenticates to `\\10.213.NN.2\relay`; the host relays it to
`rpc://10.213.NN.11`.

## How to mitigate

```cmd
certutil -getreg CA\InterfaceFlags
certutil -setreg CA\InterfaceFlags +IF_ENFORCEENCRYPTICERTREQUEST
net stop certsvc
net start certsvc
```

`certipy find` should show **Enforce Encryption for Requests: Enabled**;
`certipy relay` to RPC should fail; `./lab verify` exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §11.

## Lab notes

- Target: `DC01$`; the resulting certificate leads to DCSync.
- `.2` is the relay listener, not the capture share.
