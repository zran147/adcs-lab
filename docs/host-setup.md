# Host Setup — Linux/WSL2, libvirt/KVM, Vagrant, Samba, and Tooling

| Field | Value |
| --- | --- |
| Scope | Prepare the Ubuntu-on-WSL2 host so `escNN` can boot |
| Reference host | Ubuntu 26.04.1 LTS, WSL2, 8 vCPU, 15 GiB RAM, ~850 GB free |
| Windows host | See [`windows-host.md`](./windows-host.md) for VirtualBox + PowerShell |
| Related | ADR-0003, ADR-0016, ADR-0022, requirements Appendix A |

This guide is the runnable version of the platform validation in the
requirements. It ends with a verification checklist; if every item passes, the
host is ready for `./lab up`. Commands containing `NN` use the ESC number as a
placeholder; replace it before running them.

> **Do not skip the preflight.** The reference host already runs Docker bridges
> on `172.17.0.0/16` through `172.23.0.0/16`, including `172.20.0.0/16`. The lab
> range is therefore `10.213.NN.0/24`, not the more common `172.20.NN.0/24`.

---

## 1. Preflight

Run these before installing anything:

```bash
uname -a
test -r /dev/kvm && echo "KVM OK"
egrep -c '(vmx|svm)' /proc/cpuinfo
nproc
free -h
df -h /home
ip route | grep -E '10\.213\.' || echo "10.213.0.0/16 is free"
```

Expected:

- `/dev/kvm` exists and is readable.
- `vmx` or `svm` is exposed (nested virtualisation is enabled).
- At least 8 vCPU and 12 GiB free for one two-tier lab.
- No route or interface already owns `10.213.0.0/16`.

If `10.213.0.0/16` is taken on another host, override `network.subnet` in
`lab.yaml`; the default is chosen only to avoid Docker and WSL pools.

### 1.1 WSL2 settings

Nested virtualisation must be enabled on the Windows side. The reference host
already exposes `/dev/kvm`; on a fresh machine, create
`%UserProfile%\.wslconfig`:

```ini
[wsl2]
memory=14GB
processors=8
swap=4GB
nestedVirtualization=true
```

Then, from Windows:

```powershell
wsl --shutdown
```

Set `systemd=true` in `/etc/wsl.conf` if `systemctl` is not active:

```ini
[boot]
systemd=true
```

Restart WSL again. Verify:

```bash
systemctl is-system-running
```

A `degraded` state is common in WSL and is acceptable if the failed unit is not
`libvirtd`, `smbd`, or `systemd-networkd`.

---

## 2. Base packages

```bash
sudo apt update
sudo apt install -y \
  build-essential pkg-config git curl wget jq unzip \
  libvirt-daemon-system libvirt-clients virtinst qemu-system-x86 \
  libvirt-dev libxml2-dev libxslt1-dev zlib1g-dev \
  samba smbclient \
  python3 python3-venv pipx \
  tshark wireshark \
  shellcheck
```

The `wireshark` package may ask whether non-root users can capture. Accept it, or
preseed `wireshark-common/install-setuid` if this is scripted.

Packer is installed from the same HashiCorp repository used for Vagrant:

```bash
sudo apt install -y packer
```

If the repository does not carry `packer` for this release, use the pinned
binary from `releases.hashicorp.com`.

`tshark`/`wireshark` from the distribution may not be 4.6.10. Check:

```bash
tshark --version | head -1
```

The **guests** must run Wireshark **4.6.10** for the ETW work. The host only
needs a compatible `tshark`/Wireshark for analysis; if the distro version is too
old, install 4.6.10 from the official Wireshark packages or build it, and pin it
in `lib/tools/`.

For host-side capture without running `dumpcap` as root:

```bash
sudo usermod -aG wireshark "$USER"
newgrp wireshark
```

---

## 3. libvirt

The reference host already has libvirtd active and the user in `libvirt`/`kvm`.
On a fresh host:

```bash
sudo systemctl enable --now libvirtd
sudo usermod -aG libvirt,kvm "$USER"
newgrp libvirt
```

Verify access without sudo:

```bash
virsh --connect qemu:///system version
virt-host-validate qemu
```

Expected: `virt-host-validate` passes hardware virtualisation, `/dev/kvm`,
vhost-net, and cgroup checks.

The default libvirt network (`192.168.122.0/24`) may stay active; the labs create
their own isolated networks (`adcs-escNN`, `10.213.NN.0/24`). Do not attach lab
VMs to `default`.

---

## 4. Vagrant

Vagrant is **not** in the configured Ubuntu 26.04 apt sources on the reference
host. Install it from HashiCorp, not from a random distro package.

### 4.1 HashiCorp apt repository

```bash
wget -O- https://apt.releases.hashicorp.com/gpg \
  | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg

echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] \
https://apt.releases.hashicorp.com $(lsb_release -cs) main" \
  | sudo tee /etc/apt/sources.list.d/hashicorp.list

sudo apt update
sudo apt install -y vagrant
```

If `resolute` is not yet published by HashiCorp, the apt install will fail with
"Unable to locate package". In that case use the pinned binary:

```bash
VAGRANT_VERSION=2.4.9   # replace with the pinned version in lib/tools/
curl -fsSLO "https://releases.hashicorp.com/vagrant/${VAGRANT_VERSION}/vagrant_${VAGRANT_VERSION}_linux_amd64.zip"
sudo unzip -o "vagrant_${VAGRANT_VERSION}_linux_amd64.zip" -d /usr/local/bin
vagrant --version
```

Do not mix an apt Vagrant with a plugin built against a different embedded Ruby.

### 4.2 Plugins

```bash
vagrant plugin install vagrant-libvirt
vagrant plugin install vagrant-reload
vagrant plugin list
```

`vagrant-libvirt` builds native extensions; the `libvirt-dev`, `libxml2-dev`,
`libxslt1-dev`, `zlib1g-dev`, and `build-essential` packages above are required.
If the plugin build fails, install `ruby-dev` and retry.

Set the provider once:

```bash
echo 'export VAGRANT_DEFAULT_PROVIDER=libvirt' >> ~/.bashrc
```

### 4.3 Why not the distro package

Ubuntu's `vagrant` package is often older than the plugin ecosystem expects, and
the embedded Ruby must match the plugin build. Use one installation method and
keep it pinned.

---

## 5. Host toolchain

Use a dedicated virtual environment so Certipy/Impacket/NetExec do not collide
with system Python:

```bash
uv venv ~/.local/share/adcs-lab/venv
source ~/.local/share/adcs-lab/venv/bin/activate
uv pip install certipy-ad impacket netexec
```

Pin the versions in `lib/tools/requirements.txt` once they are validated. Add the
activation to your shell profile or call the venv binaries by absolute path from
the lab wrapper.

Verify:

```bash
certipy -h | head
impacket-secretsdump -h | head
nxc --version
```

The attacker runs on the host; no attacker VM is provisioned. Ensure the host
can bind the lab services it needs:

| Service | Address | Purpose |
| --- | --- | --- |
| Samba `capture` | `10.213.NN.1:445` | ETW/keylog upload |
| `impacket-smbserver` | `10.213.NN.2:445` | ESC8/ESC11 relay |
| WSUS TLS listener | `10.213.NN.1:443` | ESC17 impersonation |
| Key-log TCP server | guest `:1337` → host client | LSASS key stream |

---

## 6. Directories and permissions

```bash
sudo install -d -m 0750 -o "$USER" -g "$USER" /srv/adcs-lab
mkdir -p ~/.local/share/adcs-lab ~/.cache/adcs-lab
```

Per-lab layout:

```
/srv/adcs-lab/
├── current -> esc05/          # symlink to the active lab (one at a time)
└── esc05/
    ├── capture/               # Samba share target: ETW, keylogs
    └── keys/                  # host-side merged tls.keys
```

`current` exists because only one lab runs at a time and the Samba share path
must be stable. `./lab up` points `current` at the active lab and restarts
`smbd` after the `10.213.NN.1` interface exists; `./lab down` removes the
symlink.

---

## 7. Samba capture share

The capture share is an authenticated SMB share, not guest access. Windows
disables insecure guest SMB by default, and a silent auth failure would lose ETW
and keylog files.

### 7.1 Account

```bash
sudo useradd --system --no-create-home --shell /usr/sbin/nologin labshare
sudo smbpasswd -a labshare
```

Use the lab password (`Passw0rd!`). This is a host Samba account, not an AD
account.

### 7.2 Share configuration

Append to `/etc/samba/smb.conf`:

```ini
[global]
   server role = standalone server
   map to guest = never
   interfaces = lo 10.213.0.0/16
   bind interfaces only = yes
   smb encrypt = desired

[capture]
   path = /srv/adcs-lab/current/capture
   valid users = labshare
   read only = no
   browseable = no
   create mask = 0660
   directory mask = 0770
   force user = labshare
   force group = labshare
```

Then:

```bash
sudo testparm
sudo systemctl restart smbd
sudo systemctl enable smbd
```

The `interfaces`/`bind interfaces only` pair is important: Samba must not listen
on the WSL NAT address or on Docker bridges. It will only bind when a lab network
with an address in `10.213.0.0/16` exists, so `./lab up` restarts `smbd` after
creating the libvirt network.

### 7.3 Guest mapping

During provisioning, each Windows guest maps the share once:

```powershell
net use Z: \\10.213.NN.1\capture /user:labshare Passw0rd! /persistent:no
```

Use the drive only for capture copies; do not put lab source or secrets there.

---

## 8. The `.2` relay alias

The capture share and the relay listener both need TCP 445, so they use different
host addresses (ADR-0022). libvirt provides `.1`; the lab wrapper adds `.2`:

```bash
BRIDGE=$(virsh net-info adcs-escNN | awk '/^Bridge:/{print $2}')
sudo ip addr add 10.213.NN.2/24 dev "$BRIDGE"
```

Remove it on teardown:

```bash
sudo ip addr del 10.213.NN.2/24 dev "$BRIDGE"
```

Verify:

```bash
ip -br addr show "$BRIDGE"
```

Do not delete `10.213.NN.1`; libvirt owns it.

The relay listener runs as root or with `CAP_NET_BIND_SERVICE` because port 445
is privileged:

```bash
sudo impacket-smbserver relay /srv/adcs-lab/current/relay -smb2support
```

`./lab up` should start and stop this for ESC8/ESC11 only.

---

## 9. Base boxes and ISO custody

The public libvirt Windows boxes are fine for a smoke test but **not** for the
pinned patch levels. Two boxes are required:

| Box | Patch level | Used by |
| --- | --- | --- |
| `adcs-lab/windows-2022-baseline` | Current patched baseline | All labs |
| `adcs-lab/windows-2022-esc15` | Pre-Nov-2024 | `esc15/` only |

The **VirtualBox** recipe is implemented in [`lib/packer/`](../lib/packer/README.md):
build it on the Windows host with `lib\packer\build.ps1` and add the resulting
`.box` with `vagrant box add`.

The **QEMU/libvirt** Packer source is still a follow-up. Until it lands, use a
public libvirt-capable box only for smoke tests, never for the pinned baseline,
and do not claim ESC15 reproducibility on it. The planned QEMU build needs:

- Windows Server 2022 Evaluation ISO, checksummed.
- `virtio-win.iso` for disk/network drivers.
- Packer 1.11+ with the QEMU plugin.
- The ISO for the ESC15 box must predate the November 2024 CVE-2024-49019 fix.
  Microsoft does not keep old evaluation ISOs forever; archive it when found.
- Do not commit ISOs, box files, or evaluation media. Only the build recipe and
  checksums belong in `lib/packer/`.

Disable Windows Update and Defender real-time scanning in the box, install
`virtio-win` (QEMU) or Guest Additions (VirtualBox), and record the OS build.
The lab's seed marker records the build; ESC15's verifier refuses to run on the
baseline box.

---

## 10. Resource budget

| Item | Budget |
| --- | --- |
| One lab at provision time | 4 VMs: 3 + 2 + 2 + 2 GB ≈ 9 GB |
| One lab steady state | 3 VMs ≈ 7 GB (root halted) |
| Disk per lab | ~35 GB thin-provisioned |
| Base boxes | ~15–20 GB each |
| Snapshots | one per VM, plus captures capped at 5 GB |
| Concurrent labs | **none**; one at a time (ADR-0017) |

Do not run a second lab because RAM happens to be free; the host lock enforces
the decision.

---

## 11. Verification checklist

Run all of these before the first `./lab up`:

```bash
test -r /dev/kvm && echo "KVM OK"
virt-host-validate qemu
virsh --connect qemu:///system version
vagrant --version
vagrant plugin list | grep -E 'vagrant-libvirt|vagrant-reload'
tshark --version | head -1
certipy -h >/dev/null && echo "certipy OK"
impacket-secretsdump -h >/dev/null && echo "impacket OK"
sudo testparm -s >/dev/null && echo "samba config OK"
ip route | grep -E '10\.213\.' || echo "lab range free"
```

With a lab network up, additionally verify:

```bash
ip -br addr show "$BRIDGE"            # .1 and .2 present
smbclient -L 10.213.NN.1 -U labshare  # capture share visible
```

From `WS01`:

```powershell
net use Z: \\10.213.NN.1\capture /user:labshare Passw0rd!
dir Z:\
```

If any of these fail, fix the host before debugging a lab.

---

## 12. Security notes

- No bridged adapter, no NAT port-forward to a lab service. Host services bind
  only the lab bridge and are removed with the lab.
- The capture share is authenticated; guest access is disabled.
- Key material in `/srv/adcs-lab/*/keys` and `capture/keys` is equivalent to
  private keys. Keep it `0600`, never commit it, and let `./lab destroy` remove
  it.
- The relay listener is an offensive service; run it only for ESC8/ESC11 and
  stop it on teardown.
- The host is not a production PKI or AD host. Do not join it to a real domain.

---

## 13. Troubleshooting pointers

Common host-level failures and where to look:

| Symptom | Check |
| --- | --- |
| `vagrant up` cannot find libvirt | `qemu:///system`, user in `libvirt`, `vagrant plugin list` |
| No `/dev/kvm` | Windows nested virtualisation / `.wslconfig` |
| `smbd` not listening | lab network exists, `interfaces`/`bind interfaces only`, `systemctl status smbd` |
| Capture share access denied | `labshare` SMB password, `map to guest = never`, `net use` credentials |
| Relay port already in use | `.1` vs `.2` split; do not run Samba and `impacket-smbserver` on one address |
| ETW scenarios missing | Wireshark 4.6.10 pin, `etwdump` extcap installed |
| Clock skew | `w32tm /resync` in guests, WSL suspend/resume |

A dedicated `troubleshooting.md` will expand this table.

---

## 14. What this guide deliberately does not do

- It does not install a desktop environment or a browser on the host.
- It does not configure the two-tier PKI; see the planned `pki-provisioning.md`.
- It does not create the Windows boxes; see `lib/packer/`.
- It does not enable a bridged or NAT path. If a workflow needs one, document it
  as an explicit opt-in first.
