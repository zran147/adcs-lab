# ESC6 — CA Allows SAN via Request Attributes

> **Intentionally vulnerable lab.** Host-only network only. Do not expose it.

**Certipy wiki:** [ESC6](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc6-ca-allows-san-specification-via-request-attributes)

## How an administrator creates this configuration

On `CA01`, as an administrator:

```cmd
certutil -setreg policy\EditFlags +EDITF_ATTRIBUTESUBJECTALTNAME2
net stop certsvc
net start certsvc
```

That CA-wide flag lets a requester put a SAN in a request attribute
(`san:upn=...&sid=...`) even when the template does not allow
enrollee-supplied subjects.

Because a patched DC prefers the SID security extension, ESC6 alone is usually
not enough. The lab pairs it with **ESC16** (the CA also disables the SID
extension), or optionally with **ESC9**. The default is ESC6 + ESC16. For the
default pairing, also run on `CA01`:

```cmd
certutil -setreg policy\DisableExtensionList +1.3.6.1.4.1.311.25.2
net stop certsvc
net start certsvc
```

## How to mitigate

```cmd
certutil -getreg policy\EditFlags
certutil -setreg policy\EditFlags -EDITF_ATTRIBUTESUBJECTALTNAME2
net stop certsvc
net start certsvc
```

Then fix the paired weakness (ESC16 or ESC9); otherwise the SAN injection is
gone but the lab may still be exploitable through the other path.

`certipy find` should show **User Specified SAN: Disabled**; `./lab verify`
exits `1`.

See [`../docs/mitigations.md`](../docs/mitigations.md) §6.

## Lab notes

- Target: `CORP\adcsadmin`.
- The verifier must confirm the SID extension is absent before attempting
  `certipy auth`; otherwise ESC6 appears broken when it is actually just
  insufficient.
