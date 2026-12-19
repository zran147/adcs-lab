# Troubleshooting

| Field | Value |
| --- | --- |
| Scope | Diagnose a failed lab, seed, exploit, or capture |
| Related | `host-setup.md`, `pki-provisioning.md`, `capture-runbook.md` |

Work from the bottom up: host → libvirt → guest → AD → CA → exploit → capture.
Most "the exploit is broken" reports are a lower-layer failure.

---

## 1. First triage

```bash
./lab status
vagrant status
virsh list --all
```

Then, inside the guest:

```powershell
Get-Service ADWS,DNS,Kdc,Netlogon,CertSvc
dcdiag /test:dns /v
w32tm /query /status
```

Check the seed marker:

```powershell
Get-Content C:\ProgramData\adcs-lab\seed.json | ConvertFrom-Json | Format-List
```

The marker records the box variant, OS build, CA flags, DC binding mode, and
account SIDs. If it is missing, the seed did not complete; do not debug the
exploit.

---

## 2. Host and Vagrant

| Symptom | Check |
| --- | --- |
| `vagrant up` cannot connect to libvirt | `qemu:///system`, user in `libvirt`, `vagrant plugin list` |
| `/dev/kvm` missing | Windows nested virtualisation, `.wslconfig`, `wsl --shutdown` |
| Network creation fails | `10.213.NN.0/24` already exists; stale libvirt network; Docker overlap |
| Second lab refuses to start | single-lab lock; `./lab status`; stale lock after a crash |
| Very slow boot | WSL memory/CPU; nested virt; Windows Defender on the host |
| Disk full | snapshots, base boxes, captures; `df -h`, `virsh vol-list` |

Remove a stale lab network only after confirming no domain uses it:

```bash
virsh net-list --all
virsh net-destroy adcs-escNN
virsh net-undefine adcs-escNN
```

Do not delete `10.213.NN.1` from a live bridge; libvirt owns it.

---

## 3. Domain and DNS

| Symptom | Check |
| --- | --- |
| Guest cannot resolve `corp.test` | DC DNS, guest DNS server, `nltest /dsgetdc:corp.test` |
| Domain join fails | clock skew, DNS, `adcsadmin` rights, SMB/RPC |
| Kerberos `KRB_AP_ERR_SKEW` | `w32tm /resync`; host suspend/resume; NFR-05 |
| `certipy find` cannot reach DC | `-dc-ip 10.213.NN.10`; LDAP 389/636; firewall |
| Replication lag after seed | wait, `repadmin /syncall`, re-run `certipy find` |

Time is the most common cause. All guests must be within five minutes of the
host. After a WSL suspend, run `./lab up` again or `w32tm /resync` in each guest.

---

## 4. CA and PKI

| Symptom | Check |
| --- | --- |
| `CertSvc` stopped | CA certificate missing/invalid, root CRL unreachable (`0x80092013`), clock skew |
| Subordinate install cannot reach root | root offline, RPC, parent credential (`CORP\adcsadmin`, or `root01\Administrator` for a workgroup root) |
| Subordinate setup fails `0x80071709` | `ValidityPeriod`/`ValidityPeriodUnits` passed for a subordinate CA |
| `certutil -dspublish` fails `0x800704dc` | run on a DC as a domain logon; a remote WinRM hop uses a network token |
| PKINIT `KDC_ERROR_CLIENT_NOT_TRUSTED` | issuing CA missing from NTAuth, root untrusted, or DC KDC cert still from the old CA |
| `pkiview.msc` red | AIA/CDP files missing, MIME types, URL typo, root CRL expired |
| Chain validation fails | root cert/CRL not in `C:\inetpub\wwwroot\pki` |
| Template missing from CA | not published: `Get-CATemplate`; `Add-CATemplate` |
| Template edit not visible | AD replication; re-open `certtmpl.msc`; check schema version |
| `certutil -crl` fails | publication path permissions, missing folder, invalid URL |
| Root CRL expired | boot `ROOT01`, regenerate, copy to CA01, halt |

Useful commands on `CA01`:

```powershell
Get-Service CertSvc
certutil -CAInfo
certutil -getreg CA\CRLPublicationURLs
certutil -getreg CA\CACertPublicationURLs
certutil -crl
certutil -URL http://ca01.corp.test/pki/
```

If `CertSvc` starts and stops immediately, read the application event log before
changing anything; the CA usually names the missing file or unreachable URL.

---

## 5. ESC-specific failures

| ESC | Typical failure | Check |
| --- | --- | --- |
| 1 | `certipy req` denied | template published, `Domain Users` enroll, no approval, subject flag |
| 2 | Cert not usable for auth | Any Purpose/empty EKU; target template; agent path |
| 3 | On-behalf-of denied | agent EKU, target template agent rights, no issuance policy |
| 4 | Template rewrite fails | attacker ACE on template, CA publishes it, `-save-old` |
| 5 | NTAuth write denied | `WriteProperty` on `cACertificate`, not just the object |
| 6 | Cert has SID extension | ESC6 alone is insufficient; pair with ESC9/ESC16 |
| 7 | `issue-request` fails | attacker has `ManageCa`, not enroll; `SubCA` unpublished |
| 8 | Relay gets no auth | scheduled task running, `.2` relay listener, DC01 machine context |
| 9 | TGT maps to victim | `StrongCertificateBindingEnforcement=1`, template no-SID flag |
| 10 | LDAP bind as attacker | `CertificateMappingMethods` includes `0x4`, UPN swap reverted |
| 11 | RPC relay denied | `IF_ENFORCEENCRYPTICERTREQUEST` absent, `.2` listener |
| 12 | n/a | hardware-only |
| 13 | DCSync denied | OID group link, PAC group, TGT (not NT hash), hosts entry |
| 14 | Cert does not map | exact `altSecurityIdentities` string, subject CN, client-auth EKU |
| 15 | CA ignores policy | `CA01` on legacy box, V1 template, enrollee-supplied subject |
| 16 | Cert still has SID | OID in `DisableExtensionList`, `CertSvc` restarted, DC mode |
| 17 | WS01 does not trust WSUS | DNS to `.1`, server-auth cert, WSUS policy, CA trust |

For ESC7, remember the seed grants only `ManageCa`; `-add-officer` grants
`ManageCertificates`. If the seed accidentally grants enroll, the lab passes
without testing ESC7.

For ESC13, DCSync must use the Kerberos TGT, not the NT hash, so the PAC group is
honoured. The host needs a temporary `dc01.corp.test` hosts entry; `./lab down`
removes it.

---

## 6. Relay and SMB

| Symptom | Check |
| --- | --- |
| `impacket-smbserver` cannot bind 445 | `.2` vs `.1` conflict; Samba and relay must use different addresses |
| DC01 never authenticates | scheduled task exists/running; UNC path `\\10.213.NN.2\relay`; DNS/ARP |
| Relay connects but no cert | certsrv URL, NTLM enabled, EPA off, template enroll rights |
| Capture share access denied | `labshare` password, `map to guest = never`, `net use` |
| Samba not listening | lab network up; `interfaces`/`bind interfaces only`; restart `smbd` |

Verify the split:

```bash
ip -br addr show "$BRIDGE"       # .1 and .2
ss -ltnp | grep ':445'           # two listeners, different addresses
```

---

## 7. Capture and decryption

| Symptom | Check |
| --- | --- |
| No wire pcap | `./lab capture status`; capture started before the exercise |
| ETW missing | Wireshark 4.6.10, `etwdump` extcap, provider selected, guest share mapped |
| ETW has no server-side TLS | expected; use `lsass-keylog` on CA01/DC01 |
| Key stream empty | `Start-LsaTlsKeyLog` before the handshake; file exists; port 1337 |
| Reconnect notice | expected behavior; reconcile from `tls-<vm>.keys` at stop |
| `editcap` file does not decrypt | wrong keylog, missing TLS 1.3 labels, client random mismatch |
| TLS 1.3 fails | `rsa-kx` cannot do it; use `lsass-keylog` or `proxy` |
| Merged ETW looks wrong | `DLT_ETW` is synthetic; keep per-VM, do not merge with wire pcap |

Diagnose TLS decryption in Wireshark with **TLS debug file** or:

```bash
tshark -r capture/wire/dc01-tls.pcapng -o tls.debug_file:/tmp/tlsdebug.txt -Y tls
```

---

## 8. Tooling drift

| Symptom | Check |
| --- | --- |
| Certipy output changed | pinned version in `lib/tools/requirements.txt`; golden `certipy find` |
| `certipy find` differs from golden | seed drift, patch drift, AD replication |
| `impacket` Kerberos fails | `KRB5CCNAME`, SPN/hostname, clock, keytab |
| Wireshark cannot see `etwdump` | 4.6.10 installed, extcap selected at install |
| PowerShell module missing | PSPKI vendored; `Import-Module` path; execution policy |

When in doubt, compare against the golden `certipy find -json` for the lab. A
difference in template flags or CA settings is a seed problem, not an exploit
problem.

---

## 9. Windows host (VirtualBox)

| Symptom | Check |
| --- | --- |
| Vagrant cannot create host-only adapter | Run the first `.\lab.ps1 up` elevated; VirtualBox installed |
| Guest gets no `10.213.1.x` address | Host-only adapter exists; `private_network` in Vagrantfile; `Get-NetIPAddress` |
| `VBoxManage` not found | Add `C:\Program Files\Oracle\VirtualBox` to `PATH` |
| VirtualBox refuses to start with Hyper-V | VirtualBox/Hyper-V coexistence; use WSL2/libvirt or temporarily disable Hyper-V |
| Relay cannot bind 445 | Windows `LanmanServer` owns it; stop it or use a Linux relay VM |
| Capture share missing | Windows uses a shared folder/WinRM pull, not Samba; see `windows-host.md` §6 |

Windows-specific setup is in `docs/windows-host.md`.

## 10. Reset

If a guest is wedged:

```bash
./lab reset        # revert to post-provision snapshot
./lab destroy -f   # rebuild from the base box
```

Do not hand-edit AD or the CA to "make it work" unless you are deliberately
testing the manual mitigations; the next reset will discard the change.
