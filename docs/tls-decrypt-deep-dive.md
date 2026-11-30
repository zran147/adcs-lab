# TLS Decryption on Windows Schannel — Deep Dive

| Field | Value |
| --- | --- |
| Status | Research note for v2 (capture + decryption) |
| Date | 2026-11-29 |
| Related | ADR-0020 (capture), ADR-0021 (decryption), requirements §13 |
| Scope | Windows Server 2022 / Windows 10+ guests using Schannel; host-side analysis in Wireshark |

This note answers one question: **when our lab traffic is TLS-protected by
Windows Schannel, how do we actually get the plaintext into Wireshark?**

It covers the three projects requested, the underlying Windows mechanism, and
the other public tools that solve the same problem. It ends with a concrete
recommendation for this lab's v2 decryption tiers.

---

## 1. TL;DR

- Windows Schannel performs the TLS handshake **inside `lsass.exe`**. TLS secrets
  never enter the client or server process; this is "key isolation". Hooking the
  application is therefore useless for Schannel — the hook has to be in LSASS.
  (Chromium-based Edge is the exception on the browser side: it uses BoringSSL,
  not Schannel, and does support `SSLKEYLOGFILE`.)
- A pcap plus the server's private key **does not decrypt ECDHE** (TLS 1.2) and
  **cannot decrypt TLS 1.3 at all**. A key log (`SSLKEYLOGFILE` format, now
  RFC 9850) is the only universal method.
- Schannel has **no native `SSLKEYLOGFILE` support**. Unlike OpenSSL/NSS/
  BoringSSL, you cannot just set an environment variable for IIS, LDAPS, RDP, or
  WinRM.
- The practical Windows method is to hook `ncrypt.dll` inside `lsass.exe` and
  reconstruct key-log lines from the CNG structures. The three hook families are:
  `SslGenerateMasterKey` / `SslImportMasterKey` (TLS 1.2 non-resumed),
  `SslGenerateSessionKeys` (TLS 1.2, resumed and non-resumed — the best single
  hook), and `SslExpandTrafficKeys` / `SslExpandExporterMasterKey` (TLS 1.3).
- `wireshark-rdp` is **not a tool**. It is a resource repo: instructions, sample
  captures, and Wireshark RDP tips. The working code is `AwakeCoding.DebugTools`
  (`Start-LsaTlsKeyLog`), which uses `PSDetour` to install the LSASS hooks.
- `friTap` is a general Frida-based key extractor. On Windows it defaults to an
  LSASS hook for Schannel, and also supports OpenSSL/BoringSSL/NSS. It is more
  automated but no less invasive; its docs say Windows verification was on
  Windows 10.
- Wireshark's new `etwdump` does **not** decrypt Schannel. It captures
  **pre-encryption plaintext** from specific ETW providers: WinInet, WinHTTP
  (WebIO), LDAP client, and SMB client/server. No keys, works with TLS 1.3, but
  only for those components.
- For our lab, the best opt-in addition is an **LSASS keylog tier** (stream keys
  from each Windows guest to the host), not `rsa-kx`. It covers IIS, LDAPS, RDP,
  and WinRM, and works with TLS 1.3. It requires disabling LSA protection and is
  lab-only.
- `etwdump` is a useful complementary tier for WS01 client traffic (WinHTTP
  WSUS, LDAP, SMB) but cannot see the CA's inbound HTTPS or LDAPS server side.

---

## 2. Why this matters for the lab

ADR-0021 currently defines three tiers:

| Tier | Mechanism | TLS payload? |
| --- | --- | --- |
| `credentials` | keytab + NT hashes; Kerberos/NTLM/LDAP/SMB | No |
| `proxy` | TLS termination using exported service keys | Yes, for proxied services |
| `rsa-kx` | force TLS 1.2 RSA key exchange + server key | Yes, TLS 1.2 only |

The research below shows a fourth option that is a better fit than `rsa-kx`:

- **`lsass-keylog`** — hook `ncrypt.dll` in LSASS, emit SSLKEYLOGFILE lines, and
  stream them to the host. It gives real TLS 1.3 decryption for every Schannel
  service, at the cost of admin access and disabling LSA protection.

The rest of this document explains why, and what the alternatives are.

---

## 3. How Windows actually does TLS

### 3.1 The process split

```
┌──────────────────────────────┐
│ Application (IIS, mstsc,     │
│ w3wp, lsass client, .NET)    │
│                              │
│  SSPI: InitializeSecurity-   │
│  Context / AcceptSecurity-   │
│  Context                     │
└──────────────┬───────────────┘
               │ ALPC
               ▼
┌──────────────────────────────┐
│ lsass.exe                    │
│  ┌────────────────────────┐  │
│  │ schannel.dll           │  │
│  │  TLS state machine     │  │
│  │  master/traffic secrets│  │
│  └───────────┬────────────┘  │
│              │ CNG           │
│  ┌───────────▼────────────┐  │
│  │ ncrypt.dll / bcrypt.dll│  │
│  │ SslGenerateMasterKey,  │  │
│  │ SslGenerateSessionKeys,│  │
│  │ SslExpandTrafficKeys…  │  │
│  └────────────────────────┘  │
└──────────────────────────────┘
```

Key isolation means:

- The application never holds the TLS master secret, traffic secrets, or write
  keys. It only holds an opaque SSPI context handle.
- Every Schannel-using process on the machine funnels its handshake through the
  same `schannel.dll` copy inside `lsass.exe`.
- Therefore **one hook point in LSASS covers IIS, RDP, LDAPS, WinRM, PowerShell,
  .NET, Windows Update, and legacy Edge** — everything that uses Schannel.

This is also why process-level Frida hooks on `w3wp.exe` or `mstsc.exe` do not
work for Schannel: there is nothing to hook there.

### 3.2 Why a pcap plus the server key is not enough

| Case | Server private key sufficient? |
| --- | --- |
| TLS ≤ 1.2, RSA key exchange (non-PFS) | Yes |
| TLS ≤ 1.2, (EC)DHE key exchange | **No** — ephemeral session keys required |
| TLS 1.3 | **No** — all key exchange is (EC)DHE or PSK; no RSA key transport |

Wireshark's own documentation states the RSA-key method only works when the
cipher suite is not (EC)DHE, the version is ≤ TLS 1.2, the key matches the
*server* certificate, and the session was not resumed.

So for our lab, exporting the CA's or IIS's certificate private key is not a
decryption strategy. It is useful for the `proxy` tier and for certificate
inspection, nothing more.

### 3.3 TLS 1.2 vs TLS 1.3 key schedules

- **TLS 1.2** — pre-master → master secret → write keys/MAC keys. The key log
  needs one line, `CLIENT_RANDOM <client_random> <master_secret>`.
- **TLS 1.3** — early/handshake/master secrets → traffic keys. The key log needs
  at least four lines per connection: client/server handshake traffic secrets
  and client/server application traffic secrets, plus optionally the exporter
  secret.

This matters because the hook set differs: TLS 1.2 can be covered by one
function (`SslGenerateSessionKeys`), while TLS 1.3 needs
`SslExpandTrafficKeys` (called twice) and `SslExpandExporterMasterKey`.

### 3.4 Extended Master Secret and session resumption

Two Windows-specific wrinkles:

- **RFC 7627 Extended Master Secret (EMS)** changes the master-secret input from
  "client random + server random" to a hash of the handshake. In that case
  `SslGenerateMasterKey`'s parameter list may contain
  `NCRYPTBUFFER_SSL_SESSION_HASH` instead of the client random. Wireshark cannot
  correlate a key-log line by session hash, so the hook must recover the client
  random separately.
- **Session resumption** (session IDs or tickets) means
  `SslGenerateMasterKey` is not called at all. Schannel caches the master secret
  in `CSslCache{Client,Server}Item` structures. `SslGenerateSessionKeys` is
  called for both resumed and non-resumed TLS 1.2 sessions and always receives
  the client random, which is why it is the preferred hook.

The `SslHashHandshake` hook solves both: it is called with the ClientHello
bytes, so the client random can be read from offset 6 of the handshake message
and cached per thread.

---

## 4. Taxonomy of approaches

| Approach | What it gives | Keys needed | Changes traffic | Works with TLS 1.3 |
| --- | --- | --- | --- | --- |
| LSASS / Schannel keylog | Real key log | None beyond admin | No | Yes |
| ETW pre-encryption capture | Plaintext at API boundary | None | No | Yes |
| TLS interception proxy | Plaintext at proxy | Service cert/key or lab CA | Yes (path/DNS) | Yes |
| RSA-kx + server key | Decrypted pcap | Server private key | Yes (cipher policy) | No |
| Memory forensics | Keys from a dump | Admin + dump | No | Yes (with offsets) |
| API hooking (NetRipper) | Plaintext before encryption | Admin/injection | No | Library-dependent |

The first two are the most useful for a lab because they do not change the
protocol path. The proxy is useful for HTTP(S) and LDAPS but breaks channel
binding. RSA-kx is the least realistic. Memory forensics is an offline last
resort.

---

## 5. Project 1 — Wireshark ETW (`CaptureSetup/ETW/HTTPS`)

### 5.1 What it is

Wireshark 4.6.10 ships an extcap called `etwdump`. It is a live ETW consumer
that exposes Windows event-trace scenarios as capture interfaces. The "HTTPS"
page is really **"capture decrypted HTTP(S) before it is encrypted"**, not
"decrypt a pcap".

It uses the ETW providers that Windows components already emit:

| Display name | Provider | Covers |
| --- | --- | --- |
| WinInet pre-encryption | `Microsoft-Windows-WinINet-Capture` | Client HTTP(S) through WinINet: IE/legacy Edge, Office, many desktop apps |
| WebIO (WinHTTP) pre-encryption | `Microsoft-Windows-WebIO` | WinHTTP clients: Windows Update, winget, BITS, services |
| SASL LDAP pre-encryption | `Microsoft-Windows-LDAP-Client` | LDAP client via `wldap32.dll`, including LDAPS |
| SMB Client Payloads | `Microsoft-Windows-SMBClient` | SMB client payloads, before SMB encryption |
| SMB Server Payloads | `Microsoft-Windows-SMBServer` | SMB server payloads |
| Local Packet Capture | `Microsoft-Windows-NDIS-PacketCapture` | Raw packets (no decryption) |
| Bluetooth Host Radio | `Microsoft-Windows-BTH-BTHPORT` | Bluetooth HCI |

Relevant source: `extcap/etwdump.c` lists these scenario names, e.g.
`Scenario-WinINet-Capture`, `Scenario-WebIO-Capture`,
`Scenario-SASL-LDAP-Capture`, `Scenario-SMBClient-Capture`,
`Scenario-SMBServer-Capture`.

### 5.2 How to use it

1. Install Wireshark 4.6.10 on the Windows guest, including the `etwdump`
   extcap component.
2. Run Wireshark **as Administrator**.
3. Select the `etwdump` interface, click **Add**, choose the provider/scenario,
   and start capturing.
4. For LDAP, first register the executable:
   `HKLM\System\CurrentControlSet\Services\ldap\Tracing\<ProcessName>` (empty
   key is enough; optional `PID` DWORD to scope to one process). Microsoft's
   ETW flags `DEBUG_BYTES_SENT` (0x800) and `DEBUG_BYTES_RECEIVED` (0x10000)
   log the unencrypted bytes even over SSL.
5. `etwdump` can also replay an existing `.etl` file (`--etlfile`) and can write
   to a pcapng FIFO (`--fifo`), so captures can be scripted:
   `etwdump --extcap-interface etwdump --fifo=out.pcapng --capture --params "--p=Microsoft-Windows-WinINet-Capture"`.

### 5.3 What it does well

- No key extraction, no LSASS hooking, no PPL changes.
- Transparent to TLS version; works with TLS 1.3.
- Excellent for **client-side** traffic: WS01 talking to WSUS, LDAP, SMB, or an
  HTTP enrollment endpoint.
- The LDAP provider explicitly logs plaintext over LDAPS (`DEBUG_BYTES_*`
  always logs unencrypted data), which is a rare and useful property.

### 5.4 Limits

- It is **not** Schannel decryption. It only works where the component emits the
  relevant ETW events. It cannot see:
  - IIS/`certsrv` inbound HTTPS (HTTP.sys + Schannel server side),
  - LDAPS server side (the DC's `ntdsa`/LDAP server),
  - RDP,
  - WinRM server side,
  - arbitrary third-party TLS stacks.
- It is local to the Windows machine. Our capture is host-side on libvirt taps;
  `etwdump` has to run in the guest and the output has to be pulled to the host.
- ETW events are not wire packets. They are synthetic captures at the API
  boundary; 5-tuple and timing may not line up perfectly with the libvirt pcap.
  Treat them as a parallel plaintext channel, not a replacement.
- The LDAP provider requires the registry registration and is per-executable.
- ETW volume is controlled by time: start `capture` immediately before the
  exploitation step and stop immediately after. Provider keyword/level filters
  are secondary; there is no continuous tracing.
- Wireshark **4.6.10** is the pinned stable version. The upstream wiki is
  written against 4.7.3, so the base-box smoke test must confirm that the
  WinInet, WebIO, LDAP, and SMB scenarios are present in our build; if one is
  missing, bump the pin rather than silently losing coverage.
- ETW sessions can be blocked by policy or disabled on Server Core. Our labs use
  Desktop Experience, so this is manageable.

### 5.5 Relevance to this project

Use it as an opt-in **`etw` tier** for WS01 client traffic and for SMB/LDAP. It
is the cheapest way to get plaintext for ESC8 (client-side certsrv requests),
ESC13 (LDAP), ESC17 (WSUS/WinHTTP), and SMB relaying, with no key material and
no protocol changes. It does not replace a keylog for server-side TLS.

---

## 6. Project 2 — `awakecoding/wireshark-rdp`

### 6.1 What the repo actually is

The repository contains only `README.md`, `captures/`, `documents/`, and
`images/`. It is a **guide and sample-capture collection**, not a decryptor. Its
value is:

- A working recipe for Schannel key logging using `AwakeCoding.DebugTools`
  (`Start-LsaTlsKeyLog`) and `PSDetour`.
- RDP-specific Wireshark fixes (TPKT dissector, UDP transport, compression).
- Client-side keylog options for FreeRDP and IronRDP.
- Sample pcapng files with embedded TLS secrets.

### 6.2 The actual mechanism

From the README:

1. Run elevated **PowerShell 7** (Windows PowerShell 5.1 is not compatible).
2. Disable LSA protection and reboot:
   `Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name RunAsPPL -Value 0`.
3. Install `PSDetour` and `AwakeCoding.DebugTools`.
4. Run `Start-LsaTlsKeyLog`. By default it writes
   `C:\Windows\Temp\tls-lsa.log`.
5. Point Wireshark's **TLS → (Pre)-Master-Secret log filename** at that file.

`AwakeCoding.DebugTools` is a thin PowerShell module over `PSDetour` (a
PowerShell C-API hooking library, x64-only, PowerShell 7.4+). `Start-LsaTlsKeyLog`
attaches to `lsass.exe` and hooks `ncrypt.dll` exports:

| Hook | Purpose |
| --- | --- |
| `SslHashHandshake` | Read the ClientHello and cache the client random per thread |
| `SslGenerateSessionKeys` | TLS 1.2 master secret for resumed and non-resumed sessions; always has the client random |
| `SslExpandTrafficKeys` | TLS 1.3 handshake and application traffic secrets (called twice) |
| `SslExpandExporterMasterKey` | TLS 1.3 exporter secret |

The module also includes `Start-TlsKeyLogServer` / `Start-TlsKeyLogClient`, which
stream key-log lines over TCP to another machine. The server side is what we use
in each Windows guest; the host client is a small Python script, because the
module's own client is Windows-only. That is directly useful for our lab: run
the server in the guest and the Python client on the WSL2 host to write
`capture/keys/<vm>.keys`.

### 6.3 RDP-specific Wireshark advice

The README documents problems that will otherwise waste hours:

- Wireshark associates TCP/3389 with TPKT and often does not hand off to TLS.
  Right-click → **Decode As…** → **TLS** for the connection. The X.224 packets
  then show as "Ignored Unknown Record", which is expected.
- Disable RDP UDP transport (`fClientDisableUDP=1`) to get one clean TCP flow.
- Disable bandwidth/network auto-detection and bulk compression in the `.RDP`
  file (`connection type:i:6`, `networkautodetect:i:0`,
  `bandwidthautodetect:i:0`, `compression:i:0`).
- Disable SmartScreen to reduce background noise.
- Use `editcap --inject-secrets tls,keys.txt in.pcapng out-tls.pcapng` to embed
  the secrets in the capture so it decrypts on another machine.
- FreeRDP: `/tls:secrets-file:<path>`. IronRDP: set `SSLKEYLOGFILE`.

Note that decrypted RDP TLS reveals the CredSSP exchange, but the user's
credentials inside CredSSP are protected by NTLM/Kerberos, not by TLS. Do not
expect plaintext passwords.

### 6.4 Limits and risks

- Requires **disabling LSA protection** (`RunAsPPL=0`) and a reboot, unless
  LSASS is already unprotected or the lab uses `--disable-lsass-weakening`. If
  VBS/HVCI/Credential Guard is active, this may not be sufficient.
- `PSDetour` is explicitly "highly experimental"; a bad hook can crash
  `lsass.exe`, which reboots the machine. It only supports x64 processes.
- Offsets into `NcryptSslKey`/`SslMasterSecret` are Windows-build-specific. The
  module is more maintainable than raw Frida offsets but still version-sensitive.
- The underlying `win-frida-scripts` project has a known Windows 11 issue where
  `lsass.exe` crashes after the first intercept. Test on the pinned box, not on
  an arbitrary Windows build.
- Only x64 processes; no ARM64, no 32-bit.

### 6.5 Relevance to this project

This is the **best fit for our Windows guests**, because:

- It covers every Schannel service, including IIS/`certsrv`, LDAPS, RDP, and
  WinRM — the gaps left by `etwdump`.
- It produces a standard SSLKEYLOGFILE, so the same Wireshark workflow and
  `editcap --inject-secrets` apply.
- The key-streaming client/server means we do not have to copy files out of the
  guest manually.

The cost is the PPL change and LSASS injection. In a disposable lab that is
acceptable; on a production host it is not.

---

## 7. Project 3 — `fkie-cad/friTap`

### 7.1 What it is

friTap is a Python/Frida framework for extracting TLS keys and plaintext from
running processes. It supports OpenSSL, BoringSSL, NSS, GnuTLS, WolfSSL,
MbedTLS, and others across Linux, Windows, Android, macOS, and iOS. It is the
most automated of the three projects.

### 7.2 Windows / Schannel path

The Windows platform guide describes the same LSASS architecture:

- Schannel performs the handshake in `lsass.exe`; TLS secrets never leave it.
- friTap hooks LSASS by default and intercepts:
  - `SslGenerateMasterKey` (TLS 1.2 master secret),
  - `SslExpandTrafficKeys` (TLS 1.3 traffic secrets),
  - `SslHashHandshake` (client random).
- `--no-lsass` disables that and hooks only the target process, which is correct
  for OpenSSL/BoringSSL/NSS but wrong for Schannel.
- Target processes that use Schannel: IE, .NET apps, PowerShell 5.1, Windows
  Update, built-in `curl.exe`, `svchost` services.
- Target processes that do not: Chrome/Edge Chromium (BoringSSL), Firefox (NSS),
  Python (OpenSSL).

Usage:

```bash
fritap -k keys.log svchost.exe
fritap -k keys.log --pcap traffic.pcap powershell.exe
```

`-k` writes a key log; `-p` writes a decrypted-payload pcap. Neither needs
Npcap. `-f/--full_capture` (raw packets) does.

### 7.3 Limits

- Requires administrator and Frida injection into LSASS.
- PPL/EDR/Credential Guard can block it; Defender may quarantine it.
- The docs say Windows verification was on **Windows 10 only**. Our Server 2022
  guests are close but not identical.
- The compatibility table lists OpenSSL/BoringSSL/NSS as "R/W-Hook only" on
  Windows; Schannel is documented separately via the LSASS hook, so treat
  Schannel support as documented but less battle-tested than the Linux paths.
- Live Wireshark FIFO modes (`-l`, TUI options 4/5) are Linux/macOS only.
- The TUI/auto-decrypt pipeline is convenient but adds moving parts; for a
  reproducible lab, prefer `-k` + a pinned Wireshark.

### 7.4 Relevance to this project

friTap is the best option if we want a **single cross-platform tool** and are
comfortable with Frida. For a Windows-only lab, `AwakeCoding.DebugTools` is
smaller, has the key-streaming server, and is easier to reason about. friTap is
a good fallback and a good way to handle third-party TLS stacks in the same lab.

---

## 8. Hook-level reference

This is the part worth preserving even if the tools change.

### 8.1 CNG functions

| Function | When called | What to read | Key-log output |
| --- | --- | --- | --- |
| `SslGenerateMasterKey` | TLS 1.2, non-resumed, client or server | `phMasterKey` (arg 4) → `NcryptSslKey` → `SslMasterSecret`; `pParameterList` (arg 7) for client random | `CLIENT_RANDOM` |
| `SslImportMasterKey` | TLS 1.2, server side, RSA key exchange | `phMasterKey` (arg 3); `pParameterList` (arg 6) | `CLIENT_RANDOM` |
| `SslGenerateSessionKeys` | TLS 1.2, resumed **and** non-resumed | `hMasterKey` (arg 2); `pParameterList` (arg 5) always has client random | `CLIENT_RANDOM` |
| `SslHashHandshake` | Every handshake; EMS and TLS 1.3 | Buffer (arg 3), length (arg 4); ClientHello type at 0, version at 4, client random at 6 | Client random cache |
| `SslExpandTrafficKeys` | TLS 1.3; called twice (handshake, then traffic) | Two out handles (args 4/5); walk `BDDD` → `3lss` → `RUUU` → `YKSM` | `CLIENT_/SERVER_HANDSHAKE_TRAFFIC_SECRET`, `CLIENT_/SERVER_TRAFFIC_SECRET_0` |
| `SslExpandExporterMasterKey` | TLS 1.3 | Out handle (arg 4) | `EXPORTER_SECRET` |

Argument numbers are 1-based in the table; the Frida scripts use 0-based
`args[]`.

### 8.2 Structures and offsets (x64, Windows 10-era)

- `NcryptSslKey`: magic `BDDD` at +0x04; pointer to `SslMasterSecret` at +0x10.
- `SslMasterSecret`: magic `5lss` at +0x04; TLS 1.2 master secret at +0x1C,
  48 bytes.
- TLS 1.3 secret walk: `BDDD` +0x10 → `3lss`; `3lss` +0x20 → `RUUU`;
  `RUUU` +0x10 → `YKSM`; `YKSM` +0x18 → secret pointer; `YKSM` +0x10 → size.
- `NCryptBufferDesc`: `cBuffers` at +0x04, `pBuffers` at +0x08.
- `NCryptBuffer`: `cbBuffer` at +0x00, `BufferType` at +0x04, `pvBuffer` at
  +0x08.
- Buffer types: `0x14` = `NCRYPTBUFFER_SSL_CLIENT_RANDOM`,
  `0x15` = `NCRYPTBUFFER_SSL_SERVER_RANDOM`,
  `0x19` = `NCRYPTBUFFER_SSL_SESSION_HASH`.

These offsets are **not ABI-stable**. They changed between Windows versions and
will change again. Any production-quality tool must either derive them from
symbols/PDBs or fail loudly when the magic values are not found.

### 8.3 Key-log format

The format is now standardized as **RFC 9850** (July 2026, Informational):

```
CLIENT_RANDOM <client_random> <master_secret>            # TLS 1.2
CLIENT_HANDSHAKE_TRAFFIC_SECRET <client_random> <secret> # TLS 1.3
SERVER_HANDSHAKE_TRAFFIC_SECRET <client_random> <secret>
CLIENT_TRAFFIC_SECRET_0 <client_random> <secret>
SERVER_TRAFFIC_SECRET_0 <client_random> <secret>
EXPORTER_SECRET <client_random> <secret>
```

Wireshark loads it via **Preferences → Protocols → TLS → (Pre)-Master-Secret log
filename**, and can embed it in a pcapng:

```bash
editcap --inject-secrets tls,keys.txt in.pcapng out-dsb.pcapng
```

---

## 9. Other projects worth knowing

| Project | Approach | Platform | Schannel? | Notes |
| --- | --- | --- | --- | --- |
| `awakecoding/AwakeCoding.DebugTools` | PSDetour hooks in LSASS → SSLKEYLOGFILE | Windows x64 | **Yes** | Used by `wireshark-rdp`; includes key streaming |
| `jborean93/PSDetour` | PowerShell C-API hooking | Windows x64 | Framework | Experimental; PS 7.4+ |
| `solidlab-net/win-frida-scripts` | Frida hooks in LSASS | Windows | **Yes** | The `ngo` research scripts; Windows 11 crash issue |
| `fkie-cad/friTap` | Frida, multi-library + LSASS | Win/Linux/Android | **Yes** (LSASS) | Most automated; Win10 verified |
| `google/ssl_logger` | Frida hooks `SSL_read`/`SSL_write` | Linux/macOS | No | OpenSSL/BoringSSL only; plaintext |
| `KJTsanaktsidis/tlskeydump` | ptrace/GDB key extraction | Linux | No | Runtime key extraction |
| `blechschmidt/tlsdump` | ptrace + memory scan | Linux | No | PoC; master-secret search |
| `NytroRST/NetRipper` | DLL injection + API hooking | Windows | Partial | Old (2015); plaintext via API hooks; coverage depends on target library |
| Wireshark `etwdump` | ETW pre-encryption capture | Windows | Partial | WinInet/WebIO/LDAP/SMB only; pinned 4.6.10 |
| `pktmon` + `etl2pcapng` | Windows packet capture | Windows | No | Built-in; capture only |
| `sslsplit` | Transparent MITM proxy + keylog (`-M`) | POSIX | Yes (proxy) | `autossl` handles RDP preamble |
| `PolarProxy` | Transparent TLS proxy, writes decrypted pcap | Windows/Linux | Yes (proxy) | Netresec; incident-response oriented |
| `mitmproxy` | HTTP(S) proxy | Cross-platform | Yes (proxy) | Addon scripting; CA trust required |
| Fiddler / Burp | HTTP(S) interception proxy | Windows/cross | Yes (proxy) | HTTP-centric |
| `libsslkeylog` / `wpbrown/openssl-keylog` | `LD_PRELOAD` OpenSSL keylog | Linux | No | OpenSSL only |
| `jSSLKeyLog` / `extract-tls-secrets` | Java agent | Cross | No | JSSE only |
| `monkeywave/tlsLibHunter` | Frida library detection | Cross | No | Helper for friTap |
| `monkeywave/BoringSecretHunter` | Ghidra byte-pattern finder | Cross | No | Helper for stripped BoringSSL |
| Kambic (DefCon 24) / Volatility plugin | LSASS memory forensics | Offline | Yes | `NcryptSslKey`/`SslCacheItem`; plugin unreleased |
| Choi & Lee (2016) | LSASS hooking | Windows 32-bit | Yes | Not public |
| Gary Nebbett `ExportSecurityContext` | SSPI context blob with write keys | Windows | Yes | Wireshark cannot consume write keys directly |

---

## 10. Comparison for our use case

| Approach | Covers IIS/certsrv | Covers LDAPS server | Covers RDP | TLS 1.3 | Needs PPL off | Protocol changes | Reproducibility |
| --- | --- | --- | --- | --- | --- | --- | --- |
| LSASS keylog (`AwakeCoding`/friTap) | Yes | Yes | Yes | Yes | Usually (unless already off) | None | Medium (offsets/build) |
| ETW `etwdump` | **No** | **No** | **No** | Yes | No | None | Medium (Wireshark version) |
| TLS proxy | Yes | Yes (with EPA off) | Yes (CredSSP caveat) | Yes | No | Yes (DNS/path) | Medium |
| RSA-kx + server key | Yes | Yes | Yes | **No** | No | Yes (cipher policy) | High but unrealistic |
| Memory forensics | Yes (offline) | Yes | Yes | Yes | Dump access | None | Low |

For a lab that wants to see **the actual protocol bytes**, the LSASS keylog is
the only approach that covers all Schannel services without changing the path.
ETW is the cheapest complement for client-side components. The proxy remains
useful when we specifically want an inline, replayable plaintext stream (and
when channel binding is already disabled, as in ESC8).

---

## 11. Risks and limitations

1. **LSA protection.** `RunAsPPL=0` is a lab-only change. If VBS/HVCI or
   Credential Guard is enabled, more work is needed (disable VBS in the VM
   firmware/BCD, clear `LsaCfgFlags`), and the result is not representative of a
   hardened host. `--disable-lsass-weakening` skips the change; if LSASS is
   already unprotected the hook proceeds, otherwise the wrapper prompts to
   continue without the keylog.
2. **LSASS stability.** Injecting into LSASS can crash it; PSDetour warns that
   misuse can crash the hooked process. Snapshot before enabling the keylog.
3. **Build-specific offsets.** `BDDD`/`5lss`/`3lss`/`RUUU`/`YKSM` layouts and
   the +0x10/+0x1C offsets are not stable. Pin the box; re-test after any
   Windows update.
4. **Windows 11.** The ngo Frida scripts have an open issue where LSASS crashes
   after the first intercept on Windows 11. Treat Windows 11 as unverified.
5. **TLS 1.3 / ECH.** Traffic secrets are enough for the connection, but ECH
   hides the inner ClientHello; our lab does not use ECH, so this is not a
   concern, but it is a limitation of the approach in general.
6. **QUIC/HTTP3.** Not covered by Schannel keylog or ETW; it needs QUIC key
   extraction, which is a separate problem.
7. **CredSSP.** Decrypting RDP TLS does not reveal the user's password; CredSSP
   protects it with NTLM/Kerberos. Do not overclaim.
8. **ETW scope.** `etwdump` is per-component and per-machine; it does not see
   server-side IIS/LDAPS unless those components emit the corresponding events
   (they do not, for the cases we care about).
9. **Key material sensitivity.** A key-log file is equivalent to the session
   keys; it can also be used to *inject* data into a live connection (RFC 9850
   §3). Store it `0600`, never commit it, delete it with the lab.
10. **Tool supply chain.** Frida/PSDetour/Wireshark versions matter. Pin them in
    `lib/tools` and record versions in the capture manifest.
11. **Key-stream gaps and share exposure.** A reconnect cannot recover lines the
    reference server emitted while the client was down; the client prints a
    notice and `capture stop` reconciles from the per-VM keylog on the capture
    share. That share is writable by the lab SMB account, so bind it only to the
    lab bridge and remove it with the lab.

---

## 12. Recommendation for this lab

### 12.1 Tiers adopted for v2

| Tier | Status | Use |
| --- | --- | --- |
| `credentials` | default | Kerberos, NTLM, LDAP signing/sealing, SMB; no TLS payload |
| `etw` | opt-in (adopted) | WS01 client HTTP(S)/LDAP/SMB plaintext; no keys; TLS 1.3 |
| `lsass-keylog` | opt-in (adopted, recommended) | IIS/certsrv, LDAPS, RDP, WinRM; full TLS 1.2/1.3 payload |
| `proxy` | opt-in | certsrv, WSUS, LDAPS when channel binding is off |
| `rsa-kx` | last resort | TLS 1.2-only services that cannot be hooked or proxied |

ADR-0021 now adopts `etw` and `lsass-keylog`; `credentials` stays the default,
and `proxy` / `rsa-kx` stay opt-in.

### 12.2 Implementation sketch

On each Windows guest, at `./lab capture start`:

1. Snapshot the VM (so a crashed LSASS can be reverted).
2. If `lsass-keylog` is in `tls.modes`, start automatically with
   `./lab capture start`:
   - set `RunAsPPL=0` and reboot once during provisioning (not per capture),
     unless `--disable-lsass-weakening` was passed,
   - with `--disable-lsass-weakening`: if LSASS is already unprotected, continue
     automatically; if it is protected, prompt to continue without
     `lsass-keylog` (non-interactive runs need `--yes`),
   - start `Start-LsaTlsKeyLog -LogFile C:\adcs-lab\tls.keys`,
   - start `Start-TlsKeyLogServer -LogFile C:\adcs-lab\tls.keys -Port 1337`
     (bind to the lab interface only).
3. On the host:
   - run a small Python TCP client that connects to `<guest-ip>:1337`,
     reconnects on disconnect, appends to `capture/keys/<vm>.keys`, and prints a
     timestamped notice on disconnect, reconnect, and any suspected gap, e.g.:
     ```
     [key-stream] dc01: disconnected at 2026-11-29T12:00:03Z; reconnecting
     [key-stream] dc01: reconnected; appended 42 lines; possible gap 12:00:03–12:00:07
     ```
   - at `capture stop`, have the guest copy `C:\adcs-lab\tls.keys` to
     `\\<HOST>\capture\tls-<vm>.keys`, then reconcile that complete file with
     the streamed file, deduplicate, and merge into `capture/keys/tls.keys`.
4. Run the exercise.
5. Stop capture; `editcap --inject-secrets tls,capture/keys/tls.keys ...` to
   produce a shareable pcapng.
6. Optionally record the key-stream offset/time in the manifest.

If `etw` is in `tls.modes`:

1. Install Wireshark 4.6.10 in **all three** Windows guests (bake it into the
   base box).
2. Start `etwdump` for the needed providers on each guest:
   - `Microsoft-Windows-WinINet-Capture`
   - `Microsoft-Windows-WebIO`
   - `Microsoft-Windows-LDAP-Client` (after registering the process)
   - `Microsoft-Windows-SMBClient` / `SMBServer`
3. Write each guest's capture locally, then copy it to
   `\\<HOST>\capture\etw-<vm>.pcapng` at capture stop; the host reads the
   per-lab share directly. Keep the ETW files separate from the wire pcap.

### 12.3 What to prototype first

1. A minimal TLS 1.2/1.3 test server on the host and the built-in `curl.exe`
   (Schannel) in a Windows guest, with `AwakeCoding.DebugTools` writing keys.
   Verify `CLIENT_RANDOM` and `CLIENT_TRAFFIC_SECRET_0` lines appear and
   Wireshark decrypts.
2. The same with IIS/`certsrv` inbound HTTPS and LDAPS, to prove server-side
   coverage.
3. `etwdump` on WS01 against the lab's WSUS URL and LDAP, to prove the ETW tier
   without touching LSASS.
4. A resumed TLS 1.2 session, to confirm `SslGenerateSessionKeys` handles it.
5. A crashed-LSASS recovery test, to validate the snapshot/revert path.

### 12.4 What not to claim

Do not promise "all encrypted protocols decryptable". Even with the tiers above,
the following remain out of scope unless separately solved:

- QUIC/HTTP3,
- ECH,
- certificate-pinned applications that use their own TLS stack,
- IPsec,
- CredSSP's inner authentication,
- server-side TLS in components that neither emit ETW plaintext nor run under
  Schannel (rare, but possible).

The honest claim is: **all Schannel TLS in the lab, plus plaintext for the
instrumented WinInet/WinHTTP/LDAP/SMB paths, plus optional proxy coverage for
HTTP/LDAPS.**

---

## 13. Can we run ETW on every guest and merge the captures?

This is a natural question, because every Windows VM can run Wireshark. The
answer is: **mechanically yes, but it does not replace a server-side keylog or
the host-side pcap.** ETW is component-level pre-encryption capture, not a
per-packet decryptor, and the attacker in this lab is the Linux host.

### 13.1 What each guest would actually see

| Flow | WS01 ETW | CA01 ETW | DC01 ETW | What actually covers it |
| --- | --- | --- | --- | --- |
| Host → CA01 `/certsrv` HTTPS (ESC8) | — | **No** (IIS server side) | — | CA01 LSASS keylog, or proxy |
| Host → DC01 LDAPS (ESC13, DCSync) | — | — | **No** (LDAP server side) | DC01 LSASS keylog, or proxy |
| Host → DC01 RDP / WinRM | — | — | **No** | DC01 LSASS keylog |
| WS01 → host `wsus.corp.test` (ESC17) | **Yes** (WebIO/WinHTTP) | — | — | ETW on WS01, or host-side key |
| DC01 → host SMB (relay harness) | — | — | **Yes** (SMB client) | ETW on DC01, or host keylog |
| WS01 → CA01 SMB | **Yes** (SMB client) | **Yes** (SMB server) | — | Either side |
| CA01 → DC01 LDAP | — | **Yes** (LDAP client) | **No** (server side) | ETW on CA01 |
| WS01 → DC01 LDAP | **Yes** | — | **No** (server side) | ETW on WS01 |
| WS01 → CA01 HTTP enrollment (if WS01 is the client) | **Yes** (WinInet/WinHTTP) | **No** (server side) | — | ETW on WS01, or CA01 keylog |

The pattern:

- ETW is strongest when the Windows VM is the **client** (WinInet, WinHTTP, LDAP
  client, SMB client).
- ETW has **no provider for IIS/HTTP.sys inbound TLS, LDAPS server, RDP, or
  WinRM server**, so installing it on CA01 and DC01 does not decrypt the attack
  traffic that terminates there.
- In this lab, **Certipy runs on the Linux host**, so ESC8/ESC13/ESC11 traffic
  is host-originated. No Windows guest ETW session sees it as a client.

### 13.2 What merging produces

`mergecap -w etw-all.pcapng ws01-etw.pcapng ca01-etw.pcapng dc01-etw.pcapng`
will merge the ETW captures chronologically, provided the files use compatible
encapsulations. But:

- ETW frames are **synthetic** (`DLT_ETW`), not Ethernet frames. Merging ETW
  with the libvirt tap pcap is not a packet-level merge; the two views have
  different link types and different notions of a "packet".
- Capturing both endpoints of the same SMB or LDAP exchange gives **two copies**
  of the same logical operation (client view and server view), with different
  framing. Counting requests or bytes from the merged file is misleading.
- ETW timestamps come from each guest's clock. Our time sync helps, but the
  synthetic events do not carry the same TCP sequence numbers as the wire pcap,
  so cross-correlation is by time and 5-tuple, not by packet identity.
- Wireshark filters such as `ip.addr` may not apply to `DLT_ETW` frames, so a
  merged file is harder to navigate than separate per-VM files.

Practical rule: **merge ETW files only with other ETW files**, and keep the
wire pcap separate. A single "combined" artefact should be a directory or
manifest containing the wire pcap, the per-VM ETW pcapng files, the keylog, and
the manifest — not one merged pcap.

### 13.3 The architecture that actually covers everything

```
host tap pcap  ──►  authoritative wire record (all flows, including host→guest)
      +
keylog from the TLS server endpoint:
  CA01 LSASS keylog  ──►  certsrv / HTTPS
  DC01 LSASS keylog  ──►  LDAPS / RDP / WinRM
  host TLS keylog    ──►  ESC17 WSUS impersonation
      +
ETW (optional) on DC01/CA01/WS01 ──►  client-side plaintext for WinHTTP/LDAP/SMB
```

The TLS key has to come from the machine that **terminates** TLS, not every
machine that touches the flow. For host→CA01, that is CA01. For host→DC01, that
is DC01. For ESC17, the host is the server, so the host's own key log is enough.

### 13.4 Recommendation

- Install `etwdump` on **all three** Windows guests. Each guest contributes the
  client-side plaintext it can see; the IIS/LDAPS/RDP/WinRM server-side gaps remain.
- Do **not** rely on ETW for the core ESC evidence; use the adopted
  `lsass-keylog` mode on CA01 and DC01 for server-side TLS.
- Keep the host tap pcap as the authoritative capture; use ETW as a parallel
  plaintext channel.
- If you want a convenience merge, merge only the ETW files and label the result
  as a synthetic view, not the wire capture.

## 14. Resolved implementation details

1. **ETW file transport** — per-lab share at `\\<HOST>\capture`; each guest
   writes `etw-<vm>.pcapng`, and the host reads the directory directly.
2. **Key-stream reconnect** — the Python client reconnects and appends, printing
   a timestamped notice on disconnect/reconnect. The reference server streams
   only new lines, so the client warns about a possible gap; `capture stop`
   reconciles the complete per-VM keylog from the share.

---

## 15. References

**Requested projects**

- Wireshark wiki, CaptureSetup/ETW/HTTPS — <https://wiki.wireshark.org/CaptureSetup/ETW/HTTPS>
- Wireshark wiki, CaptureSetup/ETW/LDAP — <https://wiki.wireshark.org/CaptureSetup/ETW/LDAP>
- Wireshark wiki, CaptureSetup/ETW/SMB — <https://wiki.wireshark.org/CaptureSetup/ETW/SMB>
- `awakecoding/wireshark-rdp` — <https://github.com/awakecoding/wireshark-rdp>
- `fkie-cad/friTap` — <https://github.com/fkie-cad/friTap>
- friTap Windows platform guide — <https://github.com/fkie-cad/friTap/blob/main/docs/platforms/windows.md>

**Underlying research and tools**

- Jacob Kambic, "Cunning With CNG: Soliciting Secrets from Schannel", DefCon 24 / Black Hat 2016.
- ngo, "Decrypting Schannel TLS traffic, Part 1: Getting secrets from lsass" — <https://ngo.github.io/decrypting-schannel-tls-part-1>
- ngo, "Decrypting Schannel TLS traffic, Part 2: Session resumption" — <https://ngo.github.io/decrypting-schannel-tls-part-2>
- `solidlab-net/win-frida-scripts` — <https://github.com/solidlab-net/win-frida-scripts>
- `awakecoding/AwakeCoding.DebugTools` — <https://github.com/awakecoding/AwakeCoding.DebugTools>
- `jborean93/PSDetour` — <https://github.com/jborean93/PSDetour>
- `NytroRST/NetRipper` — <https://github.com/NytroRST/NetRipper>
- `google/ssl_logger` — <https://github.com/google/ssl_logger>
- `KJTsanaktsidis/tlskeydump` — <https://github.com/KJTsanaktsidis/tlskeydump>
- `blechschmidt/tlsdump` — <https://github.com/blechschmidt/tlsdump>
- `monkeywave/tlsLibHunter` — <https://github.com/monkeywave/tlsLibHunter>
- `monkeywave/BoringSecretHunter` — <https://github.com/monkeywave/BoringSecretHunter>

**Specifications and Wireshark**

- RFC 9850, "The SSLKEYLOGFILE Format for TLS", July 2026 — <https://www.rfc-editor.org/rfc/rfc9850>
- Wireshark wiki, TLS — <https://wiki.wireshark.org/TLS>
- `etwdump(1)` manual — <https://www.wireshark.org/docs/man-pages/etwdump.html>
- Microsoft, "Using ETW to troubleshoot LDAP connections" — <https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/troubleshoot/troubleshoot-ldap-using-etw>
- `SslGenerateMasterKey` — <https://learn.microsoft.com/en-us/windows/win32/seccng/sslgeneratemasterkey>
- `SslImportMasterKey` — <https://learn.microsoft.com/en-us/windows/win32/seccng/sslimportmasterkey>
- `SslGenerateSessionKeys` — <https://learn.microsoft.com/en-us/windows/win32/seccng/sslgeneratesessionkeys>
- `SslHashHandshake` — <https://learn.microsoft.com/en-us/windows/win32/seccng/sslhashhandshake>
- `SslExpandTrafficKeys` — <https://microsoft.github.io/windows-docs-rs/doc/windows/Win32/Security/Cryptography/type.SslExpandTrafficKeysFn.html>
