# Capture and Decryption Runbook (v2)

| Field | Value |
| --- | --- |
| Scope | Operate `./lab capture` for one running lab |
| Applies to | v2 capture modes; see ADR-0020 and ADR-0021 |
| Related | `tls-decrypt-deep-dive.md`, `host-setup.md`, requirements §13 |

This is the operator procedure, not the research. It assumes one lab is up and
`host-setup.md` is complete. On a Windows/VirtualBox host, the SMB share and
host-side relay are replaced by the provider-specific flow in
`windows-host.md` §6; the rest of the workflow is the same.

> **One lab at a time.** Capture, the key stream, the relay listener, and the
> Samba share all assume the single-lab lock.

---

## 0. What is captured

| Layer | File | Contains |
| --- | --- | --- |
| Wire | `capture/wire/<vm>.pcapng` | Every frame on each VM's tap, including guest-to-guest and host-to-guest |
| ETW | `capture/etw-<vm>.pcapng` | Pre-encryption plaintext for WinInet/WebIO/LDAP/SMB on that guest |
| TLS keys | `capture/keys/<vm>.keys` | SSLKEYLOGFILE lines streamed from LSASS |
| Reconstructed | `capture/keys/tls.keys` | Per-VM keys reconciled and deduplicated |
| Manifest | `capture/manifest.json` | VM/IP/MAC, mode, providers, PIDs, share path, versions, hashes |

ETW and the wire pcap are separate views. Do not merge them into one file; see
`tls-decrypt-deep-dive.md` §13.

---

## 1. Choose modes

Edit `lab.yaml` before booting:

```yaml
capture:
  enabled: false          # still opt-in; capture start turns it on
tls:
  modes:
    - credentials         # always useful
    - etw                 # optional: client-side plaintext on all three guests
    - lsass-keylog        # optional: Schannel TLS keys from the server side
```

Rules:

- `credentials` is the default and does not need a protocol change.
- `etw` and `lsass-keylog` may run together.
- `proxy` and `rsa-kx` are alternatives for specific services; do not stack all
  modes "just in case".
- `lsass-keylog` starts automatically with `capture start`; there is no separate
  key flag.
- `--disable-lsass-weakening` prevents the `RunAsPPL=0` change. If LSASS is
  already unprotected, the mode proceeds; if it is protected, the wrapper asks
  whether to continue without it.

`etw` requires Wireshark 4.6.10 in `DC01`, `CA01`, and `WS01`.
`lsass-keylog` requires PowerShell 7 and `PSDetour` in the TLS server guests.

---

## 2. Start

```bash
./lab capture start
```

The wrapper:

1. Takes the single-lab lock.
2. Starts the host tap capture for every VM.
3. Creates/publishes the per-lab Samba share
   `\\10.213.NN.1\capture` and points `current` at this lab.
4. Adds the `10.213.NN.2` relay alias (ESC8/ESC11).
5. Starts ETW on all three guests (if `etw` is selected), writing locally first.
6. Starts the LSASS keylog and TCP server on each TLS server VM (if
   `lsass-keylog` is selected), port `1337`.
7. Starts the Python key-stream client on the host.
8. Writes `capture/manifest.json`.

Check:

```bash
./lab capture status
```

Expected: wire capture running for each VM, Samba reachable, key-stream clients
connected, ETW sessions active.

If a mode fails, fix it before running the exploit; a capture that starts after
the authentication is not useful.

---

## 3. Run the exercise

```bash
./lab verify            # or the specific exploit steps in escNN/README.md
```

Keep the capture window short. Start immediately before the exploitation steps,
stop immediately after. There is no continuous tracing.

---

## 4. Stop and reconcile

```bash
./lab capture stop
```

The wrapper:

1. Stops ETW and copies `C:\adcs-lab\etw-<vm>.pcapng` to
   `\\10.213.NN.1\capture\etw-<vm>.pcapng`.
2. Stops the keylog and copies `C:\adcs-lab\tls.keys` to
   `\\10.213.NN.1\capture\tls-<vm>.keys`.
3. Stops the Python client.
4. Reconciles the streamed `<vm>.keys` with the complete share copy,
   deduplicates, and writes `capture/keys/tls.keys`.
5. Stops the tap capture and computes sha256 sums.
6. Leaves the lab running; capture files are now static.

Inspect the manifest:

```bash
jq . capture/manifest.json
```

---

## 5. Key-stream terminal output

The Python client reconnects and appends. It must be visible, not silent:

```
[key-stream] dc01: connected to 10.213.9.10:1337
[key-stream] dc01: disconnected at 2026-11-29T12:00:03Z; reconnecting
[key-stream] dc01: reconnected; appended 42 lines; possible gap 12:00:03–12:00:07
```

The reference `Start-TlsKeyLogServer` only sends new lines. A reconnect does not
replay lines written during the gap; the notice warns you, and step 4 reconciles
from `tls-<vm>.keys` on the share. If the gap matters, rerun the exercise rather
than trusting the incomplete stream.

---

## 6. Apply keys to the wire capture

```bash
editcap --inject-secrets tls,capture/keys/tls.keys \
  capture/wire/dc01.pcapng capture/wire/dc01-tls.pcapng
```

Repeat per VM, or merge the wire captures first if you need one view:

```bash
mergecap -w capture/wire/all.pcapng capture/wire/*.pcapng
editcap --inject-secrets tls,capture/keys/tls.keys \
  capture/wire/all.pcapng capture/wire/all-tls.pcapng
```

`editcap` writes a Decryption Secrets Block (DSB), so the resulting pcapng
decrypts on another machine without the key file.

For a quick check:

```bash
tshark -r capture/wire/dc01-tls.pcapng -Y 'tls.handshake.type == 1' | head
tshark -r capture/wire/dc01-tls.pcapng -Y 'http' | head
```

Open the TLS keylog in Wireshark instead if you prefer a live view:

**Edit → Preferences → Protocols → TLS → (Pre)-Master-Secret log filename**.

---

## 7. Per-flow coverage

| Flow | Wire pcap | ETW | LSASS keylog | Proxy | RSA-kx |
| --- | --- | --- | --- | --- | --- |
| Host → CA01 `/certsrv` HTTPS | Yes | No (server side) | **Yes** on CA01 | Yes | TLS 1.2 only |
| Host → DC01 LDAPS | Yes | No (server side) | **Yes** on DC01 | Yes | TLS 1.2 only |
| Host → DC01 RDP/WinRM | Yes | No | **Yes** on DC01 | RDP caveat | TLS 1.2 only |
| WS01 → host WSUS | Yes | **Yes** on WS01 | n/a (host is server) | Yes | TLS 1.2 only |
| DC01 → host SMB (relay) | Yes | **Yes** on DC01 | n/a | n/a | n/a |
| CA01 → DC01 LDAP | Yes | **Yes** on CA01 | n/a | n/a | n/a |
| Kerberos / NTLM / SMB | Yes | Partial | n/a | n/a | n/a |

`credentials` decrypts the Kerberos/NTLM/LDAP/SMB rows with the keytab and NT
hashes. TLS payload requires `etw`, `lsass-keylog`, `proxy`, or `rsa-kx`.

---

## 8. Wireshark helpers

Useful display filters:

```
kerberos
ntlmssp
ldap
tls.handshake.type == 1
http.request
smb2
```

`tshark` examples:

```bash
# Kerberos exchanges
tshark -r capture/wire/dc01.pcapng -Y kerberos -V | head -80

# LDAP binds
tshark -r capture/wire/dc01.pcapng -Y 'ldap.bindRequest' -T fields -e frame.time -e ip.src -e ip.dst

# Certificate Services web enrollment
tshark -r capture/wire/ca01.pcapng -Y 'http.request.uri contains "certsrv"'
```

The repo ships a Wireshark profile and a query pack under `lib/capture/wireshark/`.

---

## 9. Cleanup

```bash
./lab capture stop        # if still running
./lab destroy             # removes capture unless --keep-captures
```

`./lab destroy --keep-captures` keeps `capture/` for analysis; a second
`./lab destroy` removes it. Key material is deleted with the lab.

If you keep a capture, remember that it contains authentication traffic and, for
`lsass-keylog`, keys that can decrypt it. Treat it as sensitive.

---

## 10. Troubleshooting

| Symptom | Check |
| --- | --- |
| No wire packets | tap capture started? `./lab capture status`; VM actually running |
| ETW pcapng missing | Wireshark 4.6.10 + `etwdump` installed; provider started; share mapped |
| Key stream connected but empty | keylog file created? `Start-LsaTlsKeyLog` started before the handshake? |
| `CLIENT_RANDOM` but no decrypt | key applies to a different client random; reconcile keys; check TLS version |
| TLS 1.3 not decrypting | `lsass-keylog` not active; `rsa-kx` cannot do TLS 1.3 |
| Share access denied | `labshare` credentials; `net use`; Samba bound to `10.213.0.0/16` |
| ETW frames look like `DLT_ETW`, not Ethernet | expected; ETW is a synthetic view |
| Merged file has duplicates | client and server ETW views both captured; use one side |

For host-level failures, see `host-setup.md` §13.
