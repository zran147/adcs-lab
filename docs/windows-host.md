# Windows Host Setup — VirtualBox + Vagrant

| Field | Value |
| --- | --- |
| Scope | Run the labs from a Windows 11 Pro host instead of WSL2 |
| Provider | VirtualBox 7.1+ with Vagrant |
| Related | ADR-0023, `host-setup.md` (Linux/WSL2) |

Vagrant's WSL support is beta. This guide runs Vagrant and VirtualBox from the
Windows host; the Linux/WSL2 guide remains the reference for libvirt/KVM.

> **Why VirtualBox and not Hyper-V?** Vagrant's Hyper-V provider ignores
> Vagrantfile networking, cannot assign static IPs, and requires manual switch
> selection. VirtualBox gives host-only networks with static addresses, which
> the labs need. Hyper-V is therefore not supported in this first pass.

> **Hyper-V coexistence:** VirtualBox 7 can run with Hyper-V/WSL2 enabled via
> Windows Hypervisor Platform, but it is slower. If VirtualBox refuses to start
> a guest, either run the labs from WSL2/libvirt, or temporarily disable Hyper-V
> (which also disables WSL2). Do not mix the two in one lab run.

---

## 1. Host requirements

- Windows 11 Pro, Enterprise, or Education (Home is not a target). The reference
  host is Windows 11 Pro, build 26300.
- 8+ cores, 16 GB RAM, 60+ GB free disk.
- VirtualBox 7.1 or newer, including the matching Extension Pack if you use
  USB/VRDP (not required for the labs).
- Vagrant 2.4.x for Windows (MSI).
- Python 3.11+ (64-bit) for Certipy/Impacket/NetExec.
- Optional: Git for Windows, Wireshark 4.6.10 (host analysis).

Do not clone the repo under `\\wsl$` or a OneDrive-synced folder. Use a local
path such as `C:\adcs`.

---

## 2. Install

### 2.1 VirtualBox

Install VirtualBox and reboot if prompted. Confirm:

```powershell
VBoxManage --version
```

### 2.2 Vagrant

Install the Windows MSI, then in a new **elevated** PowerShell (Vagrant needs
elevation to create VirtualBox host-only adapters):

```powershell
vagrant --version
vagrant plugin install vagrant-reload
vagrant plugin list
```

`vagrant-libvirt` is Linux-only; do not install it on Windows.

### 2.3 Python toolchain

```powershell
py -3 -m venv "$env:USERPROFILE\.local\share\adcs-lab\venv"
& "$env:USERPROFILE\.local\share\adcs-lab\venv\Scripts\Activate.ps1"
python -m pip install --upgrade pip
pip install -r .\lib\tools\requirements.txt
certipy -h
```

The `lab.ps1` wrapper prepends the venv `Scripts` directory to `PATH`, so the
activation is optional once the venv exists.

---

## 3. Provider selection

The Vagrant helper defaults to `virtualbox` on Windows and `libvirt` elsewhere.
Override explicitly if needed:

```powershell
$env:ADCS_PROVIDER = "virtualbox"
```

Supported values: `libvirt` (Linux/WSL2) and `virtualbox` (Windows). Anything
else fails fast with a clear error.

The pinned boxes must exist for the provider you use:

| Provider | Box format |
| --- | --- |
| VirtualBox | `*.box` built with the Packer `virtualbox-iso` builder |
| libvirt | `*.box` built with the Packer `qemu` builder |

`adcs-lab/windows-2022-baseline` must be added for VirtualBox separately from the
libvirt build. Build both from the same ISO and patch level; see
`docs/host-setup.md` §9 and `lib/packer/`.

---

## 4. Lab networking

VirtualBox host-only networking is created by Vagrant from the
`private_network` entries in the Vagrantfile. The host gets `.1`; the labs also
need `.2` for the relay listener (ADR-0022).

After the first `vagrant up` (or after the host-only adapter exists):

```powershell
Get-NetAdapter | Where-Object Name -Like '*VirtualBox*'
$if = (Get-NetAdapter | Where-Object Name -Like '*VirtualBox*' | Select-Object -First 1).Name
New-NetIPAddress -InterfaceAlias $if -IPAddress 10.213.1.2 -PrefixLength 24 -ErrorAction SilentlyContinue
```

Check:

```powershell
Get-NetIPAddress -AddressFamily IPv4 |
  Where-Object IPAddress -Like '10.213.1.*' |
  Select-Object InterfaceAlias,IPAddress,PrefixLength
```

The host-only adapter must not be bridged to the physical LAN. Do not enable
Internet Connection Sharing on it.

Allow the host services only on the lab addresses (run elevated):

```powershell
New-NetFirewallRule -DisplayName "ADCS lab host services" -Direction Inbound `
  -Protocol TCP -LocalPort 443,445 -LocalAddress 10.213.1.1,10.213.1.2 `
  -Action Allow -Profile Any
```

The key-log TCP server runs on the guests (port 1337); the host only connects
outbound, so no host rule is needed for it.

---

## 5. Run a lab

```powershell
cd C:\adcs\esc01
.\lab.ps1 up
.\lab.ps1 verify
.\lab.ps1 reset
.\lab.ps1 destroy
```

Run this from an **elevated** PowerShell, at least the first time, so Vagrant can
create the host-only adapter. `up` boots `root` → `dc` → `ca` → `ws`, halts the
root, and saves the `clean` snapshot. `-WithRoot` keeps the root running:

```powershell
.\lab.ps1 up -WithRoot
```

The Windows wrapper mirrors the bash `./lab` commands. The bash wrapper remains
for Linux/WSL2.

### 5.1 Optional attacker VM

If you already have a Kali/Parrot/Ubuntu VM in VirtualBox, you can use it as the
attacker instead of the Windows host:

```powershell
.\lab.ps1 up -AttackerVm
```

The wrapper lists the non-lab VirtualBox VMs and asks you to choose one (or `0`
for the host). It:

1. requires the VM to be powered off;
2. finds the VirtualBox host-only adapter with IP `10.213.1.1`;
3. attaches a spare NIC (1–4) to that adapter;
4. records the choice in `.lab\attacker-vm.json`.

Inside the VM:

- assign `10.213.1.50/24`, DNS `10.213.1.10`;
- install Certipy/Impacket (a Kali VM usually has Impacket);
- run the same `certipy` commands shown in `esc01/README.md`.

For ESC8/ESC11, run `impacket-smbserver` in this VM on `10.213.1.50`. That avoids
the Windows 445 conflict entirely and is the recommended Windows relay path.

`.\lab.ps1 verify` still runs from the Windows host unless you run the command
inside the VM. The selector does not execute commands in the guest; it only
prepares the network attachment.

---

## 6. Capture and relay on Windows

The Windows host differs from Linux in two places.

### 6.1 Capture

Do not rely on the Windows SMB share for capture while a relay listener is
running: Windows `LanmanServer` owns TCP 445. For v2 capture:

- **Wire pcap:** enable VirtualBox per-VM tracing on the lab NIC (NIC 2):

  ```powershell
  New-Item -ItemType Directory -Force C:\adcs\esc01\capture\wire | Out-Null
  VBoxManage modifyvm "adcs-esc01-dc" --nictrace2 on --nictracefile2 "C:\adcs\esc01\capture\wire\dc.pcap"
  ```

  The VM must be powered off for `modifyvm`; start it afterward. Disable with
  `--nictrace2 off`.
- **ETW/keylog files:** use a VirtualBox shared folder or a WinRM pull, not the
  SMB capture share, while the relay is active. A shared folder requires Guest
  Additions in the box; otherwise pull with PowerShell Remoting.

### 6.2 Relay (ESC8/ESC11)

Windows file sharing occupies 445. For a relay lab:

```powershell
Stop-Service LanmanServer
# run impacket-smbserver on 10.213.NN.2:445 from the venv
# ... exercise ...
Start-Service LanmanServer
```

This stops host file sharing for the duration of the relay. If that is not
acceptable, run the relay in a small Linux VM attached to the same host-only
network; the host still runs Certipy. This is the one place where the Windows
host needs an extra listener.

`esc01` does not need the relay; the conflict becomes relevant at ESC8/ESC11.

---

## 7. Verification

```powershell
.\lab.ps1 status
.\lab.ps1 verify
```

If `verify` fails, check in this order:

1. `vagrant status` and `VBoxManage list runningvms`.
2. Host-only adapter addresses (`10.213.1.1`, `10.213.1.2`).
3. Guest WinRM (`vagrant winrm dc -c "hostname"`).
4. DC DNS/AD (`nltest /dsgetdc:corp.test` from a guest).
5. Certipy in the venv (`certipy -h`).

---

## 8. Known limitations

- VirtualBox with Hyper-V enabled is slower; nested Windows guests are not used.
- Hyper-V provider is not supported; its networking model cannot express the
  static lab network without custom host triggers.
- Windows SMB server and the relay listener cannot both own 445; see §6.2.
- VBoxManage nictrace captures one pcap per VM; merge them for a single view.
- The Windows wrapper is PowerShell; the bash wrapper is for Linux/WSL2.
