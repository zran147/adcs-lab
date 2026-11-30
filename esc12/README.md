# ESC12 — YubiHSM2 Vulnerability (Specific Context)

> **Documentation-only lab.** Requires physical hardware. There is no automated
> Vagrant exploit.

**Certipy wiki:** [ESC12](https://github.com/ly4k/Certipy/wiki/06-%E2%80%90Privilege-Escalation#esc12-yubihsm2-vulnerability-specific-context)

## How an administrator creates this configuration

This is not an AD CS template misconfiguration. The prerequisites are:

1. The issuing CA stores its private signing key on a **YubiHSM2**.
2. An attacker has **low-privileged local shell** on the CA host (from an
   unrelated vulnerability).
3. The YubiHSM2 client software/driver has a flaw that lets that local user
   interact with the HSM beyond its intended permissions.

A normal AD CS installation with a software KSP does not reproduce ESC12. The
lab folder therefore contains documentation and a clearly labelled simulation
in which the CA key is readable from disk; that simulation demonstrates key
theft, not the HSM flaw.

## How to mitigate

- Patch the YubiHSM2 firmware, client software, and KSP/driver.
- Restrict interactive logon and local administrator rights on the CA host.
- Remove unnecessary local users and services from the CA.
- Monitor HSM audit logs and CA signing events.
- Treat any low-privileged shell on a CA as a critical incident.

There is no `./lab verify` assertion for ESC12.

## Lab notes

- Hardware is out of scope for CI and for the `all labs verify` acceptance test.
- The simulation must be labelled non-equivalent; do not present it as ESC12.
