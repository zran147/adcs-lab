# Glossary

Short definitions for the terms used across the docs. Where an ESC is listed, the
authoritative detail is in `esc-lab-matrix.md`.

---

## AD CS and PKI

| Term | Meaning |
| --- | --- |
| **AD CS** | Active Directory Certificate Services. Microsoft's PKI role set: CA, Web Enrollment, NDES, Online Responder, etc. |
| **CA** | Certification Authority. Signs and issues certificates. |
| **Root CA** | Trust anchor. In this project `ROOT01` is a standalone root, offline after setup. |
| **Subordinate / issuing CA** | CA whose certificate is signed by another CA. Here `CA01` is an enterprise subordinate. |
| **Standalone CA** | CA that does not require AD; does not use AD certificate templates. |
| **Enterprise CA** | Domain-joined CA that uses AD templates and AD-based enrollment. |
| **Certificate template** | AD object (`pKICertificateTemplate`) defining subject rules, EKUs, validity, enrollment rights, and issuance requirements. |
| **Schema version** | Template format version. V1 is the older model; V2+ adds separate Subject/Application Policy controls. ESC15 depends on V1. |
| **EKU** | Extended Key Usage. OID list defining what a certificate can do (Client Auth, Server Auth, Any Purpose, Certificate Request Agent). |
| **OID** | Object Identifier. A dotted-decimal identifier for an EKU, policy, or extension. |
| **Issuance policy** | OID attached to a template; the KDC can map it to an AD group via `msDS-OIDToGroupLink` (ESC13). |
| **SAN** | Subject Alternative Name. DNS names, UPNs, email addresses, or SIDs embedded in a certificate. |
| **UPN** | User Principal Name, e.g. `adcsadmin@corp.test`. |
| **SID** | Security Identifier. The `szOID_NTDS_CA_SECURITY_EXT` extension binds a certificate to an account SID. |
| **PKINIT** | Kerberos public-key logon using a certificate. The usual end state of an AD CS escalation. |
| **TGT / PAC** | Kerberos ticket-granting ticket / Privilege Attribute Certificate. The PAC carries group SIDs, including ESC13's linked group. |
| **DCSync** | Replicating directory secrets over DRSUAPI. Used as proof of domain-admin-equivalent access. |
| **NTAuthCertificates** | AD store of CA certificates trusted for domain authentication. A weak ACL here is ESC5. |
| **AIA** | Authority Information Access. Where clients fetch CA certificates. |
| **CDP** | CRL Distribution Point. Where clients fetch revocation lists. |
| **CRL** | Certificate Revocation List. Must remain reachable when the root is offline. |
| **EPA** | Extended Protection for Authentication (channel binding). Relevant to ESC8 and LDAPS relaying. |
| **NTLM relay** | Forwarding a victim's NTLM authentication to another service. The basis of ESC8/ESC11. |
| **Coercion** | Forcing a machine or user to authenticate to an attacker (PetitPotam, PrinterBug, etc.). |

## Windows internals and TLS

| Term | Meaning |
| --- | --- |
| **Schannel** | Windows native TLS/SSL provider. Performs handshakes inside LSASS. |
| **SSPI** | Security Support Provider Interface. The API applications use to call Schannel, Kerberos, NTLM, etc. |
| **LSASS** | Local Security Authority Subsystem Service. Holds Schannel key material due to key isolation. |
| **Key isolation** | Windows design where TLS secrets never enter the application process. |
| **CNG / `ncrypt.dll`** | Cryptography Next Generation. Exposes `SslGenerateMasterKey`, `SslGenerateSessionKeys`, `SslExpandTrafficKeys`, etc. |
| **SSLKEYLOGFILE** | Text format for TLS secrets, standardized by RFC 9850. Wireshark consumes it. |
| **ETW** | Event Tracing for Windows. `etwdump` can capture pre-encryption plaintext for specific components. |
| **DLT_ETW** | Wireshark link type for synthetic ETW frames; not Ethernet. |
| **PPL** | Protected Process Light. Can prevent LSASS hooking; `RunAsPPL=0` is the lab's opt-out. |
| **ECDHE** | Ephemeral elliptic-curve Diffie-Hellman. Why a server private key alone cannot decrypt TLS. |
| **EMS** | Extended Master Secret (RFC 7627). Replaces client/server randoms with a handshake hash in the master-secret derivation. |

## ESC quick reference

| ESC | One line |
| --- | --- |
| 1 | Enrollee-supplied subject + client-auth EKU |
| 2 | Any Purpose EKU (or no EKU) |
| 3 | Enrollment agent / Certificate Request Agent EKU |
| 4 | Attacker can rewrite a template object |
| 5 | Weak ACL on a PKI object (default: NTAuthCertificates) |
| 6 | CA allows SAN via request attributes |
| 7 | Dangerous CA roles (`ManageCa` / `ManageCertificates`) |
| 8 | NTLM relay to Web Enrollment |
| 9 | Template omits the SID security extension |
| 10 | Weak Schannel UPN mapping |
| 11 | NTLM relay to the CA RPC interface |
| 12 | YubiHSM2 local-access issue (hardware-only) |
| 13 | Issuance policy linked to a privileged group |
| 14 | Weak explicit `altSecurityIdentities` mapping |
| 15 | Application policy injection in V1 templates (CVE-2024-49019) |
| 16 | CA globally disables the SID security extension |
| 17 | Enrollee-supplied subject + server-auth EKU |

## Lab terms

| Term | Meaning |
| --- | --- |
| **Lab** | One `escNN/` directory and its running VMs. |
| **Seed** | The function that applies the vulnerable configuration to a lab. |
| **Seed marker** | `C:\ProgramData\adcs-lab\seed.json`, recording what was applied and the effective patch/registry state. |
| **Wrapper** | `./lab`, the `up`/`capture`/`verify`/`reset`/`destroy` entry point. |
| **Profile** | `two-tier` (default) or `two-tier-forest` (ESC5 forest variant). |
| **Variant** | `vulnerable` or `mitigated` (ADR-0010). |
| **Capture share** | `\\10.213.NN.1\capture`, authenticated Samba share for ETW/keylog upload. |
| **Relay listener** | `impacket-smbserver` on `10.213.NN.2:445` for ESC8/ESC11. |
| **Capture mode** | `credentials`, `etw`, `lsass-keylog`, `proxy`, or `rsa-kx`. |
| **Host lock** | Exclusive lock enforcing one lab at a time (ADR-0017). |
