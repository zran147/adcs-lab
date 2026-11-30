# Two-Tier PKI Provisioning

| Field | Value |
| --- | --- |
| Scope | Build `ROOT01` (standalone root) and `CA01` (enterprise subordinate) for a lab |
| Applies to | Every lab; ESC15 uses the dedicated pre-Nov-2024 box for `CA01` |
| Related | ADR-0005, ADR-0018, `esc-lab-matrix.md`, `host-setup.md` |

This is the repeatable procedure behind ADR-0018. It assumes the host, domain,
and guest networking from `host-setup.md` are already working.

The target hierarchy is:

```
CORP-ROOT (ROOT01, workgroup, offline after setup, 20 years)
   └── CORP-CA (CA01, domain-joined, enterprise subordinate, 10 years)
          └── templates published to the domain
```

The root is powered on only while it issues the subordinate certificate; then it
is halted. The enterprise CA does all template issuance.

---

## 0. Values used in this guide

| Item | Value |
| --- | --- |
| Root CA common name | `CORP-ROOT` |
| Root host | `ROOT01` / `root01.corp.test` / `10.213.NN.12` |
| Issuing CA common name | `CORP-CA` |
| Issuing host | `CA01` / `ca01.corp.test` / `10.213.NN.11` |
| Domain | `corp.test` |
| PKI web root | `C:\inetpub\wwwroot\pki` on `CA01` |
| AIA/CDP base URL | `http://ca01.corp.test/pki/` |
| Root CRL validity | 10 years (must outlive the lab) |
| Issuing CRL validity | 1 year |

`NN` is the ESC number. Replace it in every command.

Before starting:

- Both VMs use the pinned baseline box, except `CA01` in ESC15.
- Time is synced; a CA will refuse to start with a large clock skew.
- `CA01` is domain-joined and can resolve `root01.corp.test`.
- `adcsadmin` is a member of Domain Admins and Enterprise Admins.
- Snapshot both VMs before changing CA configuration.

---

## 1. Prepare the web endpoint on `CA01`

The root and issuing CRLs must remain reachable while `ROOT01` is offline. Use
IIS on `CA01`; no extra VM.

```powershell
Install-WindowsFeature Web-Server -IncludeManagementTools
New-Item -ItemType Directory -Force C:\inetpub\wwwroot\pki
```

Set MIME types so clients can fetch the files:

```powershell
Import-Module WebAdministration
Add-WebConfigurationProperty -PSPath IIS:\ -Filter system.webServer/staticContent `
  -Name "." -Value @{fileExtension='.crl'; mimeType='application/pkix-crl'}
Add-WebConfigurationProperty -PSPath IIS:\ -Filter system.webServer/staticContent `
  -Name "." -Value @{fileExtension='.crt'; mimeType='application/x-x509-ca-cert'}
```

Allow anonymous read on `/pki` only. Do not expose the rest of IIS to the lab.

---

## 2. Install the standalone root on `ROOT01`

`ROOT01` is a workgroup machine. It is not domain-joined and does not read AD
templates.

```powershell
Install-WindowsFeature ADCS-Cert-Authority -IncludeManagementTools

$params = @{
    CAType              = 'StandaloneRootCA'
    CACommonName        = 'CORP-ROOT'
    CryptoProviderName  = 'RSA#Microsoft Software Key Storage Provider'
    KeyLength           = 4096
    HashAlgorithmName   = 'SHA256'
    ValidityPeriod      = 'Years'
    ValidityPeriodUnits = 20
    Force               = $true
}
Install-AdcsCertificationAuthority @params
```

Verify:

```powershell
certutil -getreg CA\CAType
certutil -getreg CA\CommonName
Get-Service CertSvc
```

### 2.1 Root CRL and AIA

Set a long CRL validity so the lab does not break when the root is offline, and
publish the root certificate and CRL to the local `CertEnroll` folder and the
`CA01` web URL.

```cmd
certutil -setreg CA\CRLPeriodUnits 10
certutil -setreg CA\CRLPeriod Years
certutil -setreg CA\CRLDeltaPeriodUnits 0
certutil -setreg CA\CRLDeltaPeriod Days
certutil -setreg CA\CRLOverlapPeriodUnits 12
certutil -setreg CA\CRLOverlapPeriod Hours

certutil -setreg CA\CRLPublicationURLs "1:%WINDIR%\System32\CertSrv\CertEnroll\%3%8%9.crl\n2:http://ca01.corp.test/pki/%3%8%9.crl"
certutil -setreg CA\CACertPublicationURLs "1:%WINDIR%\System32\CertSrv\CertEnroll\%1_%3%4.crt\n2:http://ca01.corp.test/pki/%1_%3%4.crt"

net stop certsvc
net start certsvc
certutil -crl
```

The tokens are AD CS publication macros (`%1` server DNS name, `%3` CA name,
`%8` CRL name suffix, `%9` delta flag). Do not rename the generated files
manually; copy them with their original names.

Copy the root certificate and CRL to `CA01`:

```powershell
# On ROOT01
$src = "$env:SystemRoot\System32\CertSrv\CertEnroll"
Copy-Item "$src\*.crt","$src\*.crl" \\ca01.corp.test\c$\inetpub\wwwroot\pki\ -Force
```

If the administrative share is disabled, use `scp`/`WinRM` or a temporary lab
share. Do not leave `C$` open.

Verify from `CA01`:

```powershell
Invoke-WebRequest http://ca01.corp.test/pki/ -UseBasicParsing
```

### 2.2 Root CA policy file (optional but recommended)

Create `C:\Windows\CAPolicy.inf` before installation if you need explicit
policy settings:

```ini
[Version]
Signature="$Windows NT$"

[PolicyStatementExtension]
Policies=InternalPolicy

[InternalPolicy]
OID=1.3.6.1.4.1.311.21.8.1
Notice="Lab root for ADCS attack labs"
URL=http://ca01.corp.test/pki/cps.html

[Certsrv_Server]
RenewalKeyLength=4096
RenewalValidityPeriod=Years
RenewalValidityPeriodUnits=20
CRLPeriod=Years
CRLPeriodUnits=10
CRLDeltaPeriod=Days
CRLDeltaPeriodUnits=0
```

The file is read at install time. If you add it later, it only affects renewal,
not the current CA.

---

## 3. Install the enterprise subordinate on `CA01`

`CA01` is domain-joined. The root must be online for this step.

```powershell
Install-WindowsFeature ADCS-Cert-Authority -IncludeManagementTools

$rootCred = Get-Credential 'root01\Administrator'

$params = @{
    CAType              = 'EnterpriseSubordinateCA'
    CACommonName        = 'CORP-CA'
    ParentCA            = 'root01.corp.test\CORP-ROOT'
    Credential          = $rootCred
    CryptoProviderName  = 'RSA#Microsoft Software Key Storage Provider'
    KeyLength           = 4096
    HashAlgorithmName   = 'SHA256'
    ValidityPeriod      = 'Years'
    ValidityPeriodUnits = 10
    Force               = $true
}
Install-AdcsCertificationAuthority @params
```

`-ParentCA` submits the request over RPC and installs the issued certificate.
The root can be workgroup; the credential is a local account on `ROOT01`.

If `-ParentCA` is blocked (RPC/firewall), use the request/response fallback:

1. On `CA01`, install the role with
   `-CAType EnterpriseSubordinateCA -OutputCertRequestFile C:\pki\ca01.req`.
2. Copy `ca01.req` to `ROOT01`; submit it with `certreq -submit -config
   "root01.corp.test\CORP-ROOT" ca01.req ca01.cer`.
3. On `ROOT01`, issue the pending request in `certsrv.msc`.
4. Copy `ca01.cer` back, `certreq -accept ca01.cer`, then install the CA
   certificate from `certsrv.msc` (All Tasks → Install CA Certificate) or
   `Install-AdcsCertificationAuthority -CAType EnterpriseSubordinateCA
   -CertFile C:\pki\ca01.pfx -CertFilePassword ...`.

Either path must end with `CertSvc` running and the CA certificate chained to
`CORP-ROOT`.

Verify:

```powershell
Get-Service CertSvc
certutil -getreg CA\CommonName
certutil -CAInfo
```

### 3.1 Issuing CA AIA/CDP

```cmd
certutil -setreg CA\CRLPeriodUnits 1
certutil -setreg CA\CRLPeriod Years
certutil -setreg CA\CRLDeltaPeriodUnits 0
certutil -setreg CA\CRLDeltaPeriod Days

certutil -setreg CA\CRLPublicationURLs "1:%WINDIR%\System32\CertSrv\CertEnroll\%3%8%9.crl\n2:http://ca01.corp.test/pki/%3%8%9.crl"
certutil -setreg CA\CACertPublicationURLs "1:%WINDIR%\System32\CertSrv\CertEnroll\%1_%3%4.crt\n2:http://ca01.corp.test/pki/%1_%3%4.crt"

net stop certsvc
net start certsvc
certutil -crl
```

Copy the issuing CA certificate and CRL to the web root:

```powershell
$src = "$env:SystemRoot\System32\CertSrv\CertEnroll"
Copy-Item "$src\*.crt","$src\*.crl" C:\inetpub\wwwroot\pki\ -Force
```

The web root now contains both the root and issuing files. Clients need the root
certificate and root CRL even when `ROOT01` is off.

### 3.2 Validate the chain

```powershell
certutil -URL http://ca01.corp.test/pki/
pkiview.msc
```

`pkiview.msc` should show the root and issuing CA with AIA and CDP status OK.
Fix chain errors before publishing templates; every lab inherits them.

---

## 4. Template model

Templates are AD objects under:

```
CN=Certificate Templates,CN=Public Key Services,CN=Services,CN=Configuration,DC=corp,DC=test
```

Rules for this project:

- **Clone a built-in template; do not author from scratch.** The project brief
  and the AD CS console both assume duplicate-then-edit.
- **Schema version matters.** ESC15 requires a V1 template. V2+ templates have
  separate Subject and Application Policy tabs.
- **Set every security-relevant flag explicitly.** Do not rely on a built-in
  default; the pinned boxes differ.
- **Publish only what the lab needs.** An unpublished template cannot be
  requested even if it is vulnerable (that is the ESC7 setup).

### 4.1 Attributes that decide the lab

| Attribute / UI setting | Typical values | Used by |
| --- | --- | --- |
| `msPKI-Template-Schema-Version` | `1` or `2` | ESC15 requires 1 |
| `msPKI-Certificate-Name-Flag` | `CT_FLAG_ENROLLEE_SUPPLIES_SUBJECT` (`0x1`) | ESC1, ESC15, ESC17 |
| `msPKI-Enrollment-Flag` | `CT_FLAG_NO_SECURITY_EXTENSION` (`0x80000`), `CT_FLAG_PEND_ALL_REQUESTS` (`0x2`), `CT_FLAG_ADD_EMAIL` etc. | ESC9, ESC16 |
| `pKIExtendedKeyUsage` | Client Auth `1.3.6.1.5.5.7.3.2`, Server Auth `1.3.6.1.5.5.7.3.1`, Any Purpose `2.5.29.37.0`, Certificate Request Agent `1.3.6.1.4.1.311.20.2.1` | ESC1–3, ESC17 |
| `msPKI-Certificate-Application-Policy` | Same OIDs as EKU, plus issuance policies | ESC13, ESC15 |
| `msPKI-RA-Signature` | `0` normally; `>0` requires authorized signatures | ESC1/2/3/17 gates |
| `msPKI-Certificate-Policy` | Issuance policy OIDs | ESC13 |
| Enrollment permissions | `Domain Users`, specific group, or none | Every ESC |
| Manager approval | on/off | ESC1/2/3/17 gates |

### 4.2 Creating and publishing with PSPKI

PSPKI is vendored at a pinned version. It edits existing templates and publishes
them; it does not create a template from scratch. Duplicate the built-in
template first in `certtmpl.msc` (right-click → **Duplicate Template**), give it
the short name the seed expects, then edit it with PSPKI.

```powershell
Import-Module PSPKI

# The template must already exist (duplicated in certtmpl.msc)
$t = Get-CertificateTemplate -Name 'ESC1-Vuln'

$t | Set-CertificateTemplate -Property @{
    'msPKI-Certificate-Name-Flag' = 1          # enrollee supplies subject
    'pKIExtendedKeyUsage'         = @('1.3.6.1.5.5.7.3.2','1.3.6.1.4.1.311.20.2.2')
    'msPKI-RA-Signature'          = 0
}

# Publish on the issuing CA
Get-CertificationAuthority -Name 'CORP-CA' |
  Get-CATemplate |
  Add-CATemplate -Name 'ESC1-Vuln' |
  Set-CATemplate
```

The shared `New-LabTemplate` helper wraps this sequence (and the COM/ADSI
duplication step) so each ESC seed is one call. If `Set-CertificateTemplate`
rejects a property name, set the same attribute with `Set-ADObject` using the
schema name and re-read the template.

### 4.3 Publishing without PSPKI

On `CA01`:

```powershell
Add-CATemplate -Name 'ESC1-Vuln' -WhatIf
Add-CATemplate -Name 'ESC1-Vuln'
Get-CATemplate
```

`Add-CATemplate` only publishes; the template must already exist in AD.

### 4.4 Template ACLs

ESC4 is an ACL problem on the template object, not a template setting. Use
`certtmpl.msc` → Security, or `dsacls`/`Set-Acl` on the object's
`nTSecurityDescriptor`. The lab seed grants `WriteDacL`/`WriteProperty` to
`CORP\attacker`; the mitigation removes those ACEs.

### 4.5 CA roles

ESC7 needs `ManageCa` and later `ManageCertificates` on the CA object. For the
vulnerable seed, grant only `ManageCa` to `attacker`; the exploit adds the
officer role. Use `certsrv.msc` → CA Properties → Security, or PSPKI
`Add-CertificationAuthorityAcl`.

Do not grant `ManageCa` to `Authenticated Users` outside ESC7.

---

## 5. Root offline

After the subordinate is installed, the issuing AIA/CDP is live, and
`pkiview.msc` is green:

```bash
vagrant halt root
```

`ROOT01` is now the offline root. `./lab up --with-root` boots it for
inspection or CRL renewal. The root's certificate and CRL remain available from
`CA01` IIS, which is why every client can validate the chain while the root is
off.

If the root CRL expires, the whole lab breaks. The 10-year validity is the
guard; if you change it, document the new expiry in the seed marker.

---

## 6. Health checks

Run on `CA01`:

```powershell
Get-Service CertSvc
certutil -CAInfo
certutil -getreg CA\CRLPublicationURLs
certutil -getreg CA\CACertPublicationURLs
certutil -crl
```

Run on a domain member:

```powershell
certutil -URL http://ca01.corp.test/pki/
certutil -verify -urlfetch <certfile>
```

Run from the host:

```bash
certipy find -u adcsadmin@corp.test -p 'Passw0rd!' -dc-ip 10.213.NN.10 -stdout
```

The find output should show `CORP-CA`, the root chain, and only the templates the
lab intends to publish.

---

## 7. Common failures

| Symptom | Likely cause |
| --- | --- |
| Subordinate install cannot reach parent | Root offline, RPC blocked, wrong `root01\Administrator` password |
| `CertSvc` starts then stops | CA certificate missing/invalid, root CRL unreachable, clock skew |
| `pkiview` shows CDP/AIA errors | Files not copied to `C:\inetpub\wwwroot\pki`, MIME type wrong, URL typo |
| Certificates fail chain validation | Root cert/CRL missing from the web root, or root CRL expired |
| Template not requestable | Template not published on `CORP-CA` (`Get-CATemplate`) |
| `Add-CATemplate` says not found | Wrong template *name* (short name, no spaces) or AD replication lag |
| ESC15 verifier refuses | `CA01` is on the baseline box, not `windows-2022-esc15` |

---

## 8. What is deliberately not here

- HSM/YubiHSM installation (ESC12 is documentation-only).
- OCSP; the labs use CRLs.
- Cross-forest trust; ESC5's forest variant has its own topology.
- Production hardening, backup, and key custody. This is a disposable lab.
