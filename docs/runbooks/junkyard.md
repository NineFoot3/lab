# junkyard runbook

DIY NAS that replaces landfill (Synology). RHEL 10.3, headless.
`junkyard` / `junkyard.<domain>`, `<junkyard-ip>` (UDM DHCP reservation +
local DNS record), NIC `enp2s0` (NetworkManager).

Placeholders: `<domain>`, `<junkyard-ip>` and `<nuc-ip>` stand for `private_domain`,
`private_ips.junkyard` and `private_ips.nuc` in lab-private
(`inventory/group_vars/all/private.yml`).

History: first installed with Debian 13 (Phase 1 deployed 2026-11-26),
reinstalled with RHEL 10 on 2026-11-30 before any data was on it, and
reinstalled again on 2026-12-01 to encrypt the boot disk (LUKS2). The Debian
version of the play and this runbook are in the repo's old history, which is
archived privately (see PRIVACY.md).

Config is in `ansible/playbooks/junkyard.yml`. This file records what was done
**by hand**, plus the procedures. Every step names the machine first. Run them
in order, one at a time.

**Current state:** Phase 1 (everything except the data drives) is in the
play: registration, packages, dnf-automatic, the kernel + ZFS hold, SSH
hardening, firewalld, Cockpit, node-exporter and Pushover alerts. The
journal is persistent (`journal.yml`, all hosts), so `journalctl -b -1`
shows the previous boot. The boot disk unlocks by itself (Tang on nuc + Clevis,
`nbde.yml`, section 11). The data drives are installed and passed burn-in
(SMART long test and a `badblocks` write + read pass, both clean, 2026-12; the second
long test in 10d skipped on purpose). Both are LUKS2 (`junk-a`, `junk-b`) and
open at boot from `crypttab` with the keyfile (section 12, 2026-12-08). The
pool `junk` exists, imports at boot, and is released at shutdown by
zfs-dracut (section 13, 2026-12-08). Its 13 datasets exist, with their
SELinux label and owners, and mount at boot (section 14, 2026-12-09). Next:
NFS, snapshots and the rest of section 9.

**If Tang (nuc) or the TPM can't answer, the boot waits for the LUKS
passphrase at junkyard's console** (monitor + keyboard). dnf-automatic never
reboots.

## Contents

1. [Hardware](#1-hardware)
2. [BIOS settings](#2-bios-settings)
3. [RHEL install](#3-rhel-install)
4. [Boot disk layout](#4-boot-disk-layout)
5. [OpenZFS install (by hand)](#5-openzfs-install-by-hand)
6. [Ansible run](#6-ansible-run)
7. [Verify](#7-verify)
8. [Lifting the kernel hold](#8-lifting-the-kernel-hold)
9. [ZFS plan (data drives)](#9-zfs-plan-data-drives)
10. [Data drives: install and burn-in](#10-data-drives-install-and-burn-in)
11. [Network-bound unlock (Tang + Clevis)](#11-network-bound-unlock-tang--clevis)
12. [Data drives: LUKS2](#12-data-drives-luks2)
13. [The pool](#13-the-pool)
14. [Datasets](#14-datasets)

---

## 1. Hardware

| Part | Model | Notes |
|---|---|---|
| CPU | Intel i3-14100 | Stock (boxed) cooler, see BIOS notes |
| Board | MSI PRO B760-P WIFI DDR4 | |
| RAM | 32 GB DDR4-3200, 2 sticks | Non-ECC. Memtest86+ ~20 passes clean |
| Boot | Samsung 970 PRO 512 GB (NVMe) | |
| Data | 2x Toshiba MG08ACA16TE 16 TB (refurbished) | Installed (SATA5, SATA6); burn-in passed. ZFS mirror on LUKS2 (next) |
| Case | Fractal Define 7 XL | Room for more mirror pairs |
| TPM | Intel PTT (firmware TPM 2.0) | One of the two Clevis pins for the boot disk (section 9) |

BIOS version: 1.I0 (2026-07-28)

## 2. BIOS settings

Done by hand. Redo after a BIOS update or a CMOS reset.

1. **junkyard (BIOS):** Check the RAM sticks are in slots **A2 and B2** (the dual-channel pair).
2. **junkyard (BIOS):** Set **CPU Cooler Tuning = Boxed Cooler**. This keeps power limits sane for the stock cooler.
3. **junkyard (BIOS):** Set **Restore after AC Power Loss = Power On**, so the NAS comes back by itself after an outage.
4. **junkyard (BIOS):** Set **Secure Boot = Disabled**. The OpenZFS kmod is unsigned, and enrolling our own MOK key was decided against.
5. **junkyard (BIOS):** Save and exit.

Cooler history: the CPU hit **100 °C** at first. **Reseating the stock cooler** fixed it.
If temperatures climb again, check the cooler first.

**Done when:**

- **junkyard:** `mokutil --sb-state` prints `SecureBoot disabled`.
- **junkyard:** The CPU package temperature stays well under 100 °C under load (`sensors` once `lm_sensors` is installed).

## 3. RHEL install

RHEL 10.3 DVD ISO, USB stick. Red Hat Developer subscription.

Before a reinstall, unregister the old install (on junkyard:
`sudo subscription-manager unregister`), so the Red Hat console doesn't keep a
stale system.

Installer choices, in the order the installer shows them:

1. **Language:** English (United States). Keyboard `us`.
2. **Time & Date:** America/Chicago, network time on.
3. **Software Selection:** **Minimal Install**, no add-ons.
4. **Network & Host Name:** turn the Ethernet (`enp2s0`) **ON**. Host name `junkyard`, then **Apply**. (The installer names the volume group after the host name, and the play expects `rhel_junkyard`.)
5. **Connect to Red Hat:** Authentication **Activation Key**, the organization ID and the activation key from junkyard's vault (lab-private) (the same values you entered there). **Uncheck** "Connect to Red Hat Insights". Leave System Purpose empty. Click **Register**. The play's registration task then has nothing to do.
6. **Installation Destination:** select only the Samsung 970 PRO. Storage Configuration **Custom**. (The "Encrypt my data" box disappears here; it's on the next page.) Click **Done**.
7. **Manual Partitioning:** if an old install is listed, select any of its partitions, click **−**, check **Delete all file systems which are only used by Red Hat Enterprise Linux…**, and click **Delete It**. Without this there's no free space and step 9 fails. Leave the `/boot/efi` (`nvme0n1p1`) that stays under **Unknown**: the new install reuses it. Leave the USB stick (`sda`, `iso9660`) too.
8. **Manual Partitioning:** scheme **LVM**. Check **Encrypt my data**.
9. **Manual Partitioning:** click "Click here to create them automatically".
10. **Manual Partitioning:** select `/home`. Set **Desired Capacity** to `50 GiB`. Click **Update Settings**. (If the installer made no `/home`, add it with `+`: mount point `/home`, `50 GiB`, XFS.)
11. **Manual Partitioning:** with `/home` still selected, click **Modify...** under Volume Group. **Don't skip this:** until it's done, the Volume Group dropdown shows only about 4 MiB free. Check: name `rhel_junkyard`, **Encrypt** checked, LUKS version `luks2`. Set **Size policy** to **As large as possible** (otherwise the VG shrinks to fit the LVs and the free space is left outside LVM). Click **Save**. The dropdown now shows `rhel_junkyard (338.75 GiB free)`.
12. **Manual Partitioning:** check the list: `/boot/efi` about 600 MiB, `/boot` 2 GiB, `/` 70 GiB, `swap` about 15.6 GiB, `/home` 50 GiB, all XFS except efi and swap. Click **Done**.
13. **Disk Encryption Passphrase:** enter the LUKS passphrase. Use a long generated one, saved in Vaultwarden **and** on paper before you continue (nuc runs Vaultwarden, and nuc is also the Tang server). Click **Save Passphrase**, then **Accept Changes**.
14. **Root Account:** leave root **disabled**. Emergency mode still works through the GRUB step in section 7a.
15. **User Creation:** `richard`, **Make this user administrator** checked, a password (console, Cockpit and `sudo`; SSH is key-only after the play).
16. **KDUMP:** it shows "Kdump may require extra setup for encrypted devices" and blocks the install until opened. Open it, leave kdump **enabled**, click **Done**. (Whether a crash dump works with the encrypted root is untested; see section 9, Still open.)
17. Click **Begin Installation**.
18. When it finishes, click **Reboot System**. Leave the USB stick in for now: pulling it before the reboot confuses the installer.
19. **junkyard:** When the screen goes black, pull the USB stick. (If the installer's boot menu comes up anyway, pull the stick and press Ctrl-Alt-Del.)
20. **junkyard (console):** At boot, type the LUKS passphrase.

### 3a. After the first boot (done by hand)

The UDM DHCP reservation and both DNS records (`junkyard`, `junkyard-pit`)
stay the same across reinstalls: same MAC, same IP. The SSH host key changes
on every reinstall.

1. **junkyard (console):** Print the host key fingerprint:
   ```
   ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
   ```
2. **desk:** Remove the old host keys:
   ```
   ssh-keygen -R junkyard
   ```
3. **desk:**
   ```
   ssh-keygen -R junkyard.<domain>
   ```
4. **desk:**
   ```
   ssh-keygen -R <junkyard-ip>
   ```
5. **desk:** Connect. Accept only if the fingerprint matches step 1:
   ```
   ssh junkyard true
   ```
6. **desk:** Install desk's key:
   ```
   ssh-copy-id junkyard
   ```

7. **macbook:** Remove the old host keys:
   ```
   ssh-keygen -R junkyard
   ```
8. **macbook:**
   ```
   ssh-keygen -R junkyard.<domain>
   ```
9. **macbook:**
   ```
   ssh-keygen -R <junkyard-ip>
   ```
10. **phone:** In the SSH app, delete the saved host key for junkyard. (The macbook and phone keys arrive with the play's authorized_keys in section 6; they're tested there.)

**Done when (desk):** `ssh junkyard true` works without asking for a password.

## 4. Boot disk layout

Samsung 970 PRO, `nvme0n1`, as the installer made it (section 3):

| Partition | Size | Use |
|---|---|---|
| `nvme0n1p1` | 600 MiB | ESP, `/boot/efi` (vfat) |
| `nvme0n1p2` | 2 GiB | `/boot` (xfs, not encrypted) |
| `nvme0n1p3` | rest (474.4 GiB) | LUKS2, opened as `luks-<uuid>`; the LVM PV for VG `rhel_junkyard` |

| LV | Size | Mount | FS |
|---|---|---|---|
| `root` | 70 GiB | `/` | xfs |
| `swap` | 15.6 GiB | swap | |
| `home` | 50 GiB | `/home` | xfs |
| (free) | about 339 GiB | | |

Check after the install: `lsblk -f /dev/nvme0n1` and `sudo vgs rhel_junkyard`.
Fix the sizes here if the installer's differ.

The free space is for growing LVs and LVM practice. XFS **grows online**
(`lvextend -r`, seconds, no unmount) but **can never shrink**. Grow LVs by
changing `junkyard_lvs` in the play, never by hand. The play also mounts `/tmp`
as tmpfs (4 GiB, `nodev,nosuid,noexec`) and `/home` with `nodev,nosuid`.

History: the first RHEL install gave `home` the whole VG (388.8 GiB, no free
space), and shrinking it on a live system went badly (2026-12-01). Two lessons
from that, for any LV work here:

- **Never rename a mounted LV that fstab names.** systemd binds the mount to
  the device name: the rename unmounts it and ends every session using it.
- An LV can only be created if the VG has free extents (`vgs`, column `VFree`).

## 5. OpenZFS install (by hand)

What was done on 2026-11-30, before Ansible. On a rebuild, repeat it, then
run Ansible (section 6) **before** any `dnf update`: until the hold is in
place, an update installs the newest kernel and makes it the default.

1. **junkyard:** Install the repo package:
   ```
   sudo dnf install https://zfsonlinux.org/epel/zfs-release-3-0.el10.noarch.rpm
   ```
2. **junkyard:** Check the key fingerprint. Compare it with the one on the OpenZFS "RHEL-based distro" install page, not only with this file:
   ```
   gpg --show-keys --with-fingerprint /etc/pki/rpm-gpg/RPM-GPG-KEY-openzfs-el-10
   ```
   Expected: `7DC7 299D CF7C 7FD9 CD87  701B A599 FD5E 9DB8 4141` (OpenZFS <release@openzfs.org>).
3. **junkyard:** Turn off the DKMS repo:
   ```
   sudo dnf config-manager --disable zfs
   ```
4. **junkyard:** Turn on the kABI-tracking kmod repo:
   ```
   sudo dnf config-manager --enable zfs-kmod
   ```
5. **junkyard:** Install ZFS. If the installed kernel is from an older RHEL minor than the one the repo builds for, this also pulls in a kernel from that minor (2026-11-30, RHEL 10.3 media and a 10.2 kmod: `kernel-core-6.12.0-211.74.1.el10_2`). If it's the same minor, the installed kernel is kept and the kmod is linked into it (2026-12-01: kmod built for `264.22.1.el10_3`, installed kernel `264.14.1.el10_3`):
   ```
   sudo dnf install zfs
   ```
6. **junkyard:** Show which kernel the kmod was built for (the directory under `/lib/modules`):
   ```
   rpm -ql kmod-zfs | grep -m1 '^/lib/modules'
   ```
7. **junkyard:** Install exactly that kernel, if it isn't installed yet (replace the version with step 6's). It becomes the default, since the hold isn't in place yet:
   ```
   sudo dnf install kernel-6.12.0-264.22.1.el10_3
   ```
8. **desk:** Set `junkyard_boot_kernel` in `ansible/playbooks/junkyard.yml` to that kernel (plus `.x86_64`), if it differs.
9. **junkyard:** Update everything except the kernel:
   ```
   sudo dnf update --exclude='kernel*'
   ```
10. **junkyard (BIOS):** Secure Boot off (section 2, step 4).
11. **junkyard:** Reboot:
    ```
    sudo systemctl reboot
    ```
12. **junkyard (console):** Type the LUKS passphrase.
13. **junkyard:** Check it booted the kmod's kernel:
    ```
    uname -r
    ```
14. **junkyard:** Load the module. Its messages go to the console and the kernel log (`journalctl -k`), not to your SSH terminal; `module verification failed ... tainting kernel` and `license 'CDDL' taints kernel` are expected (unsigned, non-GPL module):
    ```
    sudo modprobe zfs
    ```

**Done when (junkyard):** `zfs version` prints both `zfs-2.x` and `zfs-kmod-2.x`, with the same version.

## 6. Ansible run

What it does: everything in the play's header comment. Pushover comes first:
the junkyard play refuses to run without `/usr/local/bin/pushover`.

The play checks a fresh key-only login from desk three times: after
authorized_keys, after the sshd reload, and after the firewall change. If a
check fails, the play stops.

1. **desk:** Open a terminal and SSH into junkyard. Leave this session open the whole time; it's the way back in if something goes wrong (an sshd reload doesn't drop it):
   ```
   ssh junkyard
   ```
2. **desk (new terminal):** Go to the repo:
   ```
   cd ~/git/lab/ansible
   ```
3. **desk:** Pushover dry run. Expect `/usr/local/bin/pushover` and `/etc/pushover.conf` (contents hidden by `no_log`):
   ```
   labup pushover --limit junkyard --check --diff
   ```
4. **desk:** Apply it:
   ```
   labup pushover --limit junkyard
   ```
5. **desk:** junkyard dry run. On the first run, the EPEL and COPR package tasks fail in check mode (the repos aren't there yet); those failures are ignored. Read the authorized_keys diff: only the three keys, with comments `desk`, `macbook` and `phone`:
   ```
   labup junkyard --check --diff
   ```
6. **desk:** Apply:
   ```
   labup junkyard
   ```
7. **macbook:** Check that a new SSH login still works:
   ```
   ssh junkyard true
   ```
8. **phone:** Open a new SSH login to junkyard in the SSH app.
9. **desk:** etckeeper dry run (EPEL has it now):
   ```
   labup etckeeper --limit junkyard --check --diff
   ```
10. **desk:** Apply etckeeper:
    ```
    labup etckeeper --limit junkyard
    ```
11. **desk:** motd dry run:
    ```
    labup motd --limit junkyard --check --diff
    ```
12. **desk:** Apply the motd:
    ```
    labup motd --limit junkyard
    ```
13. **desk:** Close the SSH session from step 1.

**Done when:** the play finishes with no failures. Then section 7.

## 7. Verify

1. **desk:** Password login is refused (expect `Permission denied (publickey)`):
   ```
   ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password junkyard
   ```
2. **junkyard:** Check the effective sshd settings. Expect `passwordauthentication no`, `kbdinteractiveauthentication no`, `permitrootlogin no`, `allowusers richard`, `x11forwarding no`:
   ```
   sudo sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|allowusers|x11forwarding) '
   ```
3. **junkyard:** Check the firewall. Expect no `ssh` or `cockpit` under `services` (`dhcpv6-client` stays), and the four rich rules:
   ```
   sudo firewall-cmd --zone=public --list-all
   ```
4. **junkyard:** The static hostname is set:
   ```
   hostnamectl --static
   ```
5. **junkyard:** The default kernel is the pinned one (`junkyard_boot_kernel` in the play):
   ```
   sudo grubby --default-kernel
   ```
6. **junkyard:** New kernels won't become the default. Expect `UPDATEDEFAULT=no`:
   ```
   grep UPDATEDEFAULT /etc/sysconfig/kernel
   ```
7. **junkyard:** The hold is active. This lists nothing named `kernel*`, `kmod-zfs` or `zfs*`:
   ```
   dnf check-update
   ```
8. **junkyard:** The hostid. Expect `73b8a4fa`:
   ```
   hostid
   ```
9. **junkyard:** Reboot, to test the play's boot-time pieces (`/tmp`, `/home` options, the pinned kernel, the boot check):
   ```
   sudo systemctl reboot
   ```
10. **junkyard (console):** Type the LUKS passphrase.
11. **junkyard:** Still the pinned kernel:
    ```
    uname -r
    ```
12. **junkyard:** The boot check ran at boot and passed (`status=0/SUCCESS`):
    ```
    systemctl status junkyard-boot-check.service
    ```
13. **junkyard:** Check `/home`. Expect `/dev/mapper/rhel_junkyard-home`, about 50G, and `nodev,nosuid` among the options:
    ```
    findmnt -o SOURCE,SIZE,OPTIONS /home
    ```
14. **junkyard:** Check `/tmp`. Expect `tmpfs` with `nosuid,nodev,noexec`:
    ```
    findmnt -o SOURCE,OPTIONS /tmp
    ```
15. **junkyard:** Check the free space. Expect `VFree` about 339g:
    ```
    sudo vgs rhel_junkyard
    ```
16. **junkyard:** The repos. Expect `epel`, `codeready-builder-for-rhel-10-x86_64-rpms`, the starship COPR and `zfs-kmod`, and no `zfs`:
    ```
    dnf repolist
    ```
17. **junkyard:** Still registered:
    ```
    sudo subscription-manager status
    ```
18. **junkyard:** Insights and rhc are gone. Expect "not installed" for both:
    ```
    rpm -q insights-client rhc
    ```
19. **junkyard:** The timers are scheduled. Expect `dnf-automatic.timer` and `zfs-kmod-watch.timer` with a next run time:
    ```
    systemctl list-timers dnf-automatic.timer zfs-kmod-watch.timer
    ```
20. **junkyard:** Run the kmod watcher once. Expect `No new kmod-zfs` (or a Pushover, if OpenZFS has published one):
    ```
    sudo systemctl start zfs-kmod-watch.service && journalctl -u zfs-kmod-watch.service -b -o cat --no-pager | grep kmod-zfs
    ```
21. **junkyard:** Send a test alert. Expect a "Junkyard Dawg" Pushover titled `junkyard: test failed`:
    ```
    sudo systemctl start junkyard-alert@test.service
    ```
22. **junkyard:** Check node-exporter answers locally:
    ```
    curl -s localhost:9100/metrics | head -3
    ```
23. **desk:** Open `https://junkyard-pit.<domain>` and log in to Cockpit as `richard`.
24. **junkyard:** Check etckeeper has a first commit:
    ```
    sudo git -C /etc log --oneline | tail -1
    ```
25. **desk:** Check the motd line appears at login:
    ```
    ssh junkyard
    ```

### 7a. Trouble

#### Locked out of SSH

The play checks login three times and stops before the next risky step, so
this should not happen. If it does:

1. **junkyard (console: monitor + keyboard):** Log in as `richard` with the password. Console login doesn't use sshd. Without a monitor: Cockpit (`https://junkyard-pit.<domain>`, password login, **Terminal** page) works too, as long as Cockpit's own firewall rule and nuc's Caddy are fine. Cockpit needs `/home` mounted (on 2026-12-01 it gave a 500 error without it); use the console then.
2. **junkyard (console):** Open SSH in the firewall until the next reload (runtime only; the saved config is unchanged):
   ```
   sudo firewall-cmd --add-service=ssh
   ```
3. **junkyard (console):** Move the hardening drop-in aside:
   ```
   sudo mv /etc/ssh/sshd_config.d/00-lab-hardening.conf /root/
   ```
4. **junkyard (console):** Reload sshd:
   ```
   sudo systemctl reload sshd
   ```
5. **desk:** Fix the cause in the repo (usually `private_ssh_authorized_keys` in lab-private, or `junkyard_fw_rich_rules`).
6. **desk:** Run `labup junkyard --check --diff`, then `labup junkyard`. That puts the drop-in back the managed way.
7. **junkyard (console):** Drop the runtime firewall opening:
   ```
   sudo firewall-cmd --reload
   ```

Steps 2 to 4 are an emergency exception to "no hand edits". Steps 6 and 7 undo them.

**Done when (desk):** `ssh junkyard true` works, and `labup junkyard --check` shows no changes.

#### Boot stops in emergency mode

Usually a mount from fstab failed. The root account is disabled, which
blocks the normal emergency login, so the GRUB step below allows it.

1. **junkyard (console):** At the GRUB menu, select the default entry and press `e`.
2. **junkyard (console):** At the end of the line starting with `linux`, add a space and then:
   ```
   systemd.setenv=SYSTEMD_SULOGIN_FORCE=1
   ```
3. **junkyard (console):** Boot with Ctrl-x. Type the LUKS passphrase if asked. At the emergency prompt, press Enter for a root shell.
4. **junkyard (console):** List what failed:
   ```
   systemctl --failed
   ```
5. **junkyard (console):** Check fstab. Expect `0 parse errors, 0 errors`; anything else names the bad line:
   ```
   findmnt --verify
   ```
6. **junkyard (console):** Read the log of the failed unit from step 4 (replace the name):
   ```
   journalctl -b -u home.mount --no-pager | tail -20
   ```

The fix depends on what step 4 to 6 show. A wrong fstab line comes from the
play: fix it in the repo. To boot meanwhile, put `#` in front of the bad line
(`nano /etc/fstab`) and reboot (`systemctl reboot`); the next `labup junkyard`
puts the line back. That's an emergency exception to "no hand edits".

The GRUB change in step 2 lasts for one boot only.

**Done when (desk):** `ssh junkyard` works, and `labup junkyard --check`
shows no changes.

## 8. Lifting the kernel hold

**Why the hold exists:** the OpenZFS kmod is built for one RHEL minor
release's kernel ABI. The `zfs-kmod` repo URL (`epel/10/`) always serves the
newest minor OpenZFS supports, and RHEL ships kernels for the newest RHEL
minor. Between the two dates they don't match, and a kernel the kmod doesn't
support boots without ZFS. So the kernel and every ZFS package are excluded in
`dnf.conf` and only move together, on purpose, with this procedure. Everything
else keeps updating normally (`sudo dnf update` is always safe).

**The cost:** RHEL stops shipping kernels for the old minor when the new one
comes out. Until OpenZFS publishes kmods for it (usually weeks), junkyard runs
a kernel without new security fixes. Lift the hold soon after it's possible.

**When:** OpenZFS publishes kmods for a newer RHEL minor, or a newer ZFS
version for the current one. `zfs-kmod-watch.timer` checks every Monday and
sends a "ZFS hold can be lifted" Pushover, every week until it's done. Steps 1
and 2 below are the same check by hand.

**Never** run `zpool upgrade` right after a lift. New feature flags stop the
older module from importing the pool, which rules out rolling back. Wait a few
weeks.

1. **junkyard:** Show which kernel the repo's newest kmod is built for (read-only):
   ```
   dnf -q --disableexcludes=main repoquery --repo zfs-kmod -l --latest-limit 1 kmod-zfs | grep -o '/lib/modules/[^/]*' | sort -u
   ```
2. **junkyard:** Show which kernel the installed kmod is built for:
   ```
   rpm -ql kmod-zfs | grep -o '/lib/modules/[^/]*' | sort -u
   ```
   If steps 1 and 2 match, and `dnf -q --disableexcludes=main check-update kmod-zfs` lists nothing, there's nothing to lift. Stop here.
3. **junkyard:** Preview the upgrade (`--assumeno` changes nothing):
   ```
   sudo dnf --disableexcludes=main --setopt=strict=False --assumeno upgrade 'kernel*' 'kmod-zfs*' zfs 'zfs-*' 'libzfs*' 'libzpool*' 'libnvpair*' 'libuutil*' python3-pyzfs
   ```
4. **junkyard:** Check the preview. The new `kernel-core` must be from the **same** minor as step 1 (both `el10_N`). If RHEL is already a minor further, **stop**: the newest kernel would have no ZFS module. That case needs a specific older kernel and isn't covered here.
5. **junkyard:** Note the new `kernel-core` version from the preview, plus `.x86_64` (for example `6.12.0-264.20.1.el10_3.x86_64`).
6. **desk:** Make a branch:
   ```
   cd ~/git/lab && git switch main && git pull && git switch -c zfs-lift-<minor>
   ```
7. **desk:** Set `junkyard_boot_kernel` in `ansible/playbooks/junkyard.yml` to the version from step 5:
   ```
   nvim ansible/playbooks/junkyard.yml
   ```
8. **desk:** Go to the Ansible directory:
   ```
   cd ~/git/lab/ansible
   ```
9. **desk:** Lift. It refuses if a pool is unhealthy, scrubbing or resilvering. It upgrades the held packages, checks the new kernel has a zfs module matching zfs userland, and sets it as the default:
   ```
   labup junkyard --tags zfs_upgrade
   ```
10. **junkyard:** Reboot:
    ```
    sudo systemctl reboot
    ```
11. **junkyard:** Check the kernel is the new one:
    ```
    uname -r
    ```
12. **junkyard:** Check the module and userland match:
    ```
    zfs version
    ```
13. **junkyard:** Check the pool imported and is healthy:
    ```
    zpool status
    ```
14. **desk:** Check the whole play is clean. Expect no changes:
    ```
    labup junkyard --check --diff
    ```
15. **desk:** Commit, push, open the PR, merge.

**If ZFS doesn't load after the reboot:** the boot disk is XFS, so the box
still boots and SSH works; only the pool isn't imported. The data is safe.
Roll back. The order matters: dnf won't remove the kernel that's running,
and the play refuses to pin a kernel without a zfs module, so the old kernel
is booted first by hand (step 1 is an exception to "no hand changes"; step 7
confirms the repo and the host agree again).

1. **junkyard:** Make the old kernel (the previous `junkyard_boot_kernel`) the default:
   ```
   sudo grubby --set-default /boot/vmlinuz-<old version>
   ```
2. **junkyard:** Reboot into it (no ZFS yet, that's expected):
   ```
   sudo systemctl reboot
   ```
3. **junkyard:** Find the lift's transaction ID:
   ```
   sudo dnf history list
   ```
4. **junkyard:** Undo it. The old kmod comes from OpenZFS's per-minor directory (replace `10.N` with the old minor, for example `10.2`):
   ```
   sudo dnf --disableexcludes=main --repofrompath=zfs-kmod-old,http://download.zfsonlinux.org/epel/10.N/kmod/x86_64/ --setopt=zfs-kmod-old.gpgcheck=1 --setopt=zfs-kmod-old.gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-openzfs-el-10 history undo <ID>
   ```
5. **junkyard:** Load the module and import the pool:
   ```
   sudo modprobe zfs && sudo zpool import -a
   ```
6. **desk:** Delete the lift branch without merging, then switch back to `main`:
   ```
   cd ~/git/lab && git switch main && git branch -D zfs-lift-<minor>
   ```
7. **desk:** Check the play agrees. Expect no changes:
   ```
   cd ~/git/lab/ansible && labup junkyard --check --diff
   ```

**Done when (junkyard):** `zfs version` shows matching versions and `zpool status` shows the pool ONLINE.

---

## 9. ZFS plan (data drives)

**Plan only.** Each part gets full numbered steps before it's done. LUKS2 on
the data drives: section 12. The pool: section 13.

### Decisions (2026-11-30)

- OpenZFS kABI-tracking kmod from the `zfs-kmod` repo, no DKMS, Secure Boot off. Kernel + ZFS hold (section 8).
- Pool `junk`: a mirror of the two 16 TB drives on onboard SATA, on their LUKS2 devices (`/dev/mapper/junk-a`, `/dev/mapper/junk-b`; section 12). Growing later: two more drives through section 12 (next names), then `zpool add junk mirror /dev/mapper/<name3> /dev/mapper/<name4>`. More SATA later: an ASM1166 card (AHCI, in-kernel driver). **Not** an LSI 9211-8i: RHEL dropped SAS2008 support.
- Encryption (revised 2026-12-01): **LUKS2 on every disk.** Explained for a reader, with a table of scenarios: [`docs/junkyard-encryption.md`](../junkyard-encryption.md).
  - Boot disk: LUKS2 from the installer (section 3). Unlocked at boot by **Clevis** with an `sss` policy at threshold 2: **Tang on nuc AND the TPM2** (PCR 7). The passphrase stays as the fallback keyslot (Vaultwarden, paper, and `vault_junkyard_luks_passphrase` in junkyard's vault (lab-private), which the bind task needs).
  - Tang on nuc: the Debian `tang` package (the `nbde_server` system role is RHEL-family only), socket-activated on **7500/tcp** (Caddy has 80), open to junkyard only. Keys in `/srv/tang` through a systemd drop-in, so nuc's Borg backs them up (it covers `/srv`, not `/var/lib/tang`).
  - Clevis on junkyard: `clevis luks bind` in a task (the `nbde_client` role isn't used: it's built around Tang-only bindings), skipped if `clevis luks list` already shows the binding. The binding is pinned to Tang's signing-key thumbprint, read on nuc in the same run. `clevis-dracut`, and `rd.neednet=1` plus a static `ip=` (`<junkyard-ip>`, no DHCP: the initramfs DHCP lease took 65 s) built into every initramfs (dracut `kernel_cmdline`). The running system keeps that network profile for the boot, so `ip=` carries the DNS server too. If junkyard's IP ever changes, change it in `nbde.yml` as well as on the UDM. junkyard's switch port is set to Edge (no 30 s spanning-tree wait at link-up; section 11, "Boot time"). The Tang URL uses nuc's IP, not its name. All in `nbde.yml` (section 11).
  - Data disks: LUKS2 on each, unlocked from `/etc/crypttab` with a keyfile on the encrypted root (`/etc/luks-keys/`, root-only). Each disk also gets a passphrase keyslot as the fallback. ZFS sits on the `/dev/mapper` devices. ZFS native encryption was considered and dropped: it leaves dataset and snapshot names and sizes readable, its encrypted send/receive has had bugs, and its one advantage (raw encrypted sends offsite) isn't used, since Borg is the backup.
  - What it protects: a box carried out of the house can't reach Tang, so nothing unlocks. A disk or a copy without this board's TPM won't unlock even with Tang's keys (they're in nuc's Borg backups). What it doesn't: someone on the LAN with the whole box (Secure Boot is off, so PCR 7 doesn't detect a changed boot chain), or someone who takes nuc and junkyard together.
  - When nuc is down at boot, junkyard waits at the passphrase prompt. Clevis keeps retrying, so it unlocks once Tang is back; or type the passphrase at the console.
  - Re-binding after a BIOS update, a CMOS reset or a TPM clear (PCR 7 changes): boot with the passphrase, then `clevis luks regen` (section 11d).
- Pool options: `ashift=12`, `autoexpand=on`; `compression=lz4`, `atime=off`, `xattr=sa` (SELinux labels live in xattrs), `acltype=posixacl`, `dnodesize=auto`, `normalization=formD` (macOS clients over SMB; only settable at creation), `canmount=off` on the pool root (data only in child datasets).
- The pool's datasets get SELinux file contexts with `semanage fcontext`. The pool root would otherwise be `default_t`. NFS exports work with RHEL's defaults (`nfs_export_all_rw` is on); Samba, when it comes, needs `samba_share_t`, or `public_content_rw_t` on a dataset both serve. Decided with the dataset list.
- Snapshots: sanoid, installed from a pinned upstream tag (not packaged in EPEL 10 or Fedora). Templates per dataset:

  | Template | Hourly | Daily | Weekly | Monthly | For |
  |---|---|---|---|---|---|
  | `desk-like` | 24 | 7 | 4 | 0 | storage, syncthing, games (same as desk's `/home` in Snapper) |
  | `backups` | 0 | 7 | 4 | 0 | Borg repos and HA's backup tarballs (they change once a night) |
  | none | | | | | media, bittorrent, tdarr, kiwix (see the dataset list) |

- Alerts: a Pushover app "Junkyard Dawg", `vault_pushover_token_junkyard` in junkyard's vault (lab-private), sent with `pushover -a junkyard`. Used by ZED, smartd, the boot check, the hold watcher and dnf-automatic failures.

### Dataset list (decided 2026-12-09)

A dataset is where a property changes: snapshots, which hosts it's exported
to, `recordsize`, the SELinux label. Every dataset draws on the whole pool (no
fixed sizes), so splitting costs no space. Moving files **between** datasets
is a copy and a delete, not a rename, so the boundaries are set before the
copy from landfill. Mountpoints are `/junk/<name>`.

| Dataset | Holds (from landfill) | Snapshots | Exported to |
|---|---|---|---|
| `junk/media` | `Storage/media/`: movies, TV, anime, YouTube, audiobooks, podcasts. `recordsize=1M` | none | techtop, deck (NFS) |
| `junk/bittorrent` | `Storage/qbittorrent/` | none | techtop (NFS) |
| `junk/games` | Emulation: ROMs, the front end's media, saves and save states (from Syncthing's `emulation` folder) | `desk-like` | desk (NFS) |
| `junk/tdarr` | Tdarr's `/temp` (today `media/tdarr_workshop`), **only if it stays on the NAS** | none | deck (NFS) |
| `junk/kiwix` | `Storage/kiwix/` | none | nuc (NFS) |
| `junk/storage` | `archive_work_through`, `os store`, `software store` | `desk-like` | nothing yet (macbook over Samba, later) |
| `junk/syncthing` | `universal/syncthing/` (minus `emulation`) | `desk-like` | nuc (NFS) |
| `junk/backups/<host>` | Each host's Borg repo, plus pi4's `certs/` and techtop's `audiobookshelf_metadata/` | `backups` | nothing: Borg over SSH |
| `junk/homeassistant` | HA's backup tarballs | `backups` | HA (NFS, from HAOS's network storage) |

Why:

- **media without snapshots:** Tdarr rewrites large files all the time, and
  snapshots would keep every pre-transcode original for weeks. Media can be
  fetched again. `recordsize=1M` suits large files read start to end.
- **bittorrent apart from media:** qBittorrent writes in small random pieces,
  so it keeps the default `recordsize`; snapshots would hold deleted partial
  files. The *arr containers mount `/downloads` and the media folders as
  separate bind mounts, so imports are already copies (no hardlinks across
  mounts): the split changes nothing for them. The paths each container sees
  stay the same.
- **games on its own:** only desk uses it (the emulation front end), so only
  desk gets the export. The saves need snapshots, which media doesn't have.
  ROMs and scraped images rarely change, so the snapshots stay small. The saves
  leave Syncthing: only desk ever used that folder.
- **homeassistant on the `backups` template:** it holds nightly tarballs, not
  live data.

### Drives: install and burn-in

Steps in section 10. Burn-in depth decided 2026-12-01: SMART long test, one
random-pattern `badblocks` write + read pass, SMART long test again (about 4
days, both drives at once).

### Ansible after the pool exists

- `crypttab` lines for both disks (the keyfile on root), so they unlock before `zfs-import-cache.service`.
- Datasets: `community.general.zfs`.
- Scrub: OpenZFS's `zfs-scrub-monthly@junk.timer`, with a drop-in moving it to the 1st of the month at 10:00, clear of 04:00 to 05:59.
- ZED: `zed.rc` template. `ZED_EMAIL_PROG` points at `/usr/local/bin/pushover` (`-a junkyard`), so the token stays in `/etc/pushover.conf`. `ZED_NOTIFY_VERBOSE=1`, so scrub results are reported too.
- smartd: `smartd.conf` with daily short tests and monthly long tests (about a day each on 16 TB, the two disks on different days, not during the scrub), plus an `-M exec` Pushover hook. smartd runs confined (`fsdaemon_t`), so expect SELinux denials for the hook: test it, then ship a small reviewed policy module.
- zfs-dracut releases the pool at the end of a shutdown (section 13d, in the play).
- The boot check (Phase 1: pinned kernel, `zfs` loads) also checks the pool imported.
- File sharing (decided 2026-12-08): **NFS v4.2** for the Linux hosts, not SMB. landfill stays on SMB, unchanged; clients mount both during the move, one folder at a time.
  - Why: NFS passes the real uid through, so ownership is Linux's own. Over SMB the server only sees an account, so every client mount has to fake the owner (`uid=1000,gid=1000` in `shares.yml`) and every file on landfill belongs to one Synology account. NFSv4 also has locking built into the protocol (leases, so a dead client's locks expire), not SMB's oplocks (which landfill has turned off) or NFSv3's separate `lockd`.
  - The weak spot: NFS believes the uid the client claims. So each dataset is exported only to the hosts that use it (by IP), with `all_squash,anonuid=1000,anongid=1000`: every write, root's included, lands as 1000:1000. The same "everything is 1000" rule as today, enforced by the server.
  - NFSv4 only: 2049/tcp, no rpcbind and no v3. Clients use `hard` mounts (they wait out a junkyard restart instead of erroring). `shares.yml` gets NFS lines next to the CIFS ones.
  - **Never a database on a share**, NFS or SMB: SQLite needs local locks and shared memory. App data stays in `/srv/containers` on each host, as today.
  - Plain on the LAN, no Kerberos or TLS, the same as SMB to landfill today. Revisit if junkyard ever serves anything beyond the LAN and WireGuard.
  - Per-host isolation from the NAS access plan (`docs/nas-access-plan.md` in lab-private) comes from the per-IP exports and from Borg over SSH (below), not from SMB accounts.
  - Before qBittorrent's downloads move to junkyard: Settings → Advanced → Disk IO type **POSIX-compliant** (by hand, in its web UI). qBittorrent 5's default memory-maps files, which does badly on any network share.
  - Samba on junkyard: only for the macbook, later, no rush.
  - The NAS-ownership rule in lab's CLAUDE.md gets rewritten when the first host moves.
  - The share health check (`files/shares/`, deployed by `shares.yml`) gets adapted, not dropped:
    - **Recovery** (force-unmount and remount) is mostly not needed: a `hard` mount stays in place through an outage and carries on when junkyard answers again. It stays as a rare fallback.
    - **Alerts** matter more: with `hard`, programs wait silently instead of erroring, so the Pushover "waiting on NAS" and "recovered" messages are how an outage gets noticed.
    - **The probe must never hang:** test 2049/tcp on junkyard first (as `nas_up` does with 445 today), and touch the mount only with `timeout -s KILL` (a process stuck on a hard mount ignores the plain `timeout` signal).
    - **Container restarts** after a replaced mount stay. An outage no longer replaces the mount, but automount's idle unmount can; decide `x-systemd.idle-timeout` for hosts whose containers use the share.
    - **Two servers during the move:** the scripts assume one `NAS_IP` and `NAS_PORT` and a fixed `MOUNTS` list. Each mount gets its own server and port, set in `/etc/shares-recovery.conf` (the access plan already moves `MOUNTS` there).
- firewalld: 2049/tcp only from the hosts with exports. 445/tcp for the macbook, when Samba comes.

### Borg: moving the repos from landfill (recommendation)

- Clients back up to a `borg` user on junkyard over SSH, not CIFS.
- Each host gets its own key, restricted with `command="borg serve --restrict-to-repository /junk/backups/<host>/borg",restrict`.
- junkyard snapshots the backup datasets (ZFS) where clients can't reach the snapshots. A compromised host can wreck its live repo but not yesterday's snapshot. That replaces Hyper Backup's protection.
- No append-only mode: pruning would then need every passphrase on junkyard.
- Migration, one host at a time (pi4 first):
  1. Copy the repo from landfill.
  2. Make `REPO` per host in `borg.yml`.
  3. One run with `BORG_RELOCATED_REPO_ACCESS_IS_OK=yes`. The script sets `no`, which blocks the first access after a move.
  4. Keep landfill's copy read-only for a few weeks.
- Versions: EPEL 10 has borgbackup 1.4.5; check what deck (CachyOS) has.
- Inventory: junkyard joins `borg_hosts` then (pushover, borg schedule, and an entry kept out of `shares_hosts`).

### Still open

- Slow unlock, 2026-12-09 (the 14c reboot): the boot disk unlocked by itself, but after about 2 min 20 s instead of the usual 5 s. Clevis's first request after link-up (Edge still set on the port) never reached Tang: nuc's journal shows only the successful one, 136 s later. Clevis's request has no timeout of its own, so one lost packet costs over 2 minutes. Not seen on the three boots before. If it happens again: on nuc, `sudo tcpdump -ni any port 7500` during the reboot shows whether the request reaches nuc at all (network vs nuc's firewall); then look at a timeout for Clevis in the initramfs.
- Tang-down boot test (section 11c): not run yet. Shows whether Clevis keeps retrying for minutes when nuc comes up after junkyard (after a power cut), or whether that means typing the passphrase at the console.
- kdump with the encrypted root: test with a deliberate crash (`echo c > /proc/sysrq-trigger`) once Clevis is bound; check a dump lands in `/var/crash` and the box reboots by itself.
- Backing up junkyard itself (plan, 2026-12-06): build the framework first, then move data from landfill to junkyard bit by bit. Once landfill is no longer used, pull both its drives, e-waste the failing one, put the other into junkyard, give it a full burn-in (section 10), and only then make it the offline backup. Until then, landfill still holds the data.
- Copying `Storage` (5.3 TB, about 15 h at gigabit).
- Moving Home Assistant's backups and the macbook Finder mounts.
- Syncthing data destination (see the NAS access plan in lab-private).
- `junk/tdarr`: Tdarr's `/temp` may move to local storage instead (lab to-do: look at how the flows use it first). Not created until that's settled.

---

## 10. Data drives: install and burn-in

**Destructive.** `badblocks -w` overwrites the whole drive. Only ever point
it at a `/dev/disk/by-id/ata-TOSHIBA_...` path, never at `/dev/sdX` (those
letters can change between boots) and never at the NVMe.

Run it inside the seller's return window. Total about 4 days: SMART long test
about 1 day, `badblocks` about 2 days (one write pass, one read pass, about
22 h each on 16 TB), SMART long test about 1 day. Both drives run at once.

Below, `<A>` and `<B>` are the two drives' full `/dev/disk/by-id/` paths from
step 12, and `<a>` and `<b>` their serial numbers.

### 10a. Install

1. **junkyard (hardware):** Use **SATA5 and SATA6**, the right-hand pair (SATA8 top left, SATA7 bottom left, SATA6 top right, SATA5 bottom right). All four come from the B760 chipset. SATA8 stops working if an M.2 **SATA** SSD goes in M2_2 (an NVMe drive there doesn't disable it), so SATA8 is used last. M2_1 (the boot drive) is wired to the CPU and shares nothing.
2. **junkyard:** Shut down:
   ```
   sudo systemctl poweroff
   ```
3. **junkyard:** Unplug the power cord.
4. **junkyard:** Mount both drives in the case's drive trays.
5. **junkyard:** Connect a SATA data cable from each drive to the ports from step 1.
6. **junkyard:** Connect a SATA power cable to each drive.
7. **junkyard:** Plug the power cord back in and boot into the BIOS.
8. **junkyard (BIOS):** Check that both drives are listed and the SATA mode is AHCI.
9. **junkyard (BIOS):** Save and exit.
10. **desk:** Log in:
    ```
    ssh junkyard
    ```
11. **junkyard:** Make a folder for the results:
    ```
    mkdir -p ~/burnin
    ```
12. **junkyard:** List the drives' by-id paths. Use the two lines without `-part`; they are `<A>` and `<B>`:
    ```
    ls -l /dev/disk/by-id/ | grep ata-TOSHIBA
    ```
13. **junkyard:** Check drive A's serial matches its label, and note it as `<a>`:
    ```
    sudo smartctl -i <A>
    ```
14. **junkyard:** Same for drive B (`<b>`):
    ```
    sudo smartctl -i <B>
    ```

**Done when:** both drives are listed with the serials printed on their labels.

### 10b. SMART baseline and first long test

1. **junkyard:** Save drive A's full SMART report:
   ```
   sudo smartctl -x <A> > ~/burnin/<a>-1-before.txt
   ```
2. **junkyard:** Same for drive B:
   ```
   sudo smartctl -x <B> > ~/burnin/<b>-1-before.txt
   ```
3. **junkyard:** Check drive A's starting counters. `Reallocated_Sector_Ct`, `Current_Pending_Sector` and `Offline_Uncorrectable` should be `0`. Note `Power_On_Hours` (refurbished drives often show tens of thousands):
   ```
   sudo smartctl -A <A>
   ```
4. **junkyard:** Same for drive B:
   ```
   sudo smartctl -A <B>
   ```
5. **junkyard:** Start drive A's long test. It runs inside the drive and prints how long it will take (about a day):
   ```
   sudo smartctl -t long <A>
   ```
6. **junkyard:** Start drive B's long test:
   ```
   sudo smartctl -t long <B>
   ```
7. **junkyard (after the time from step 5):** Check drive A's result. The top line must say `Completed without error`. If it says the test is still running, check again later:
   ```
   sudo smartctl -l selftest <A>
   ```
8. **junkyard:** Same for drive B:
   ```
   sudo smartctl -l selftest <B>
   ```

**Done when:** both long tests read `Completed without error`. Anything else: stop and contact the seller.

### 10c. badblocks (write + read pass)

tmux keeps the runs going if SSH drops. Reattach with `tmux attach -t burnin`.

1. **junkyard:** Start a tmux session:
   ```
   tmux new -s burnin
   ```
2. **junkyard (tmux, window 0):** Start drive A. `-b 4096` is required: with the default block size, a 16 TB drive has too many blocks for badblocks. `-t random` writes one random pattern and reads it back. Bad blocks are listed in the `-o` file:
   ```
   sudo badblocks -wsv -b 4096 -t random -o ~/burnin/<a>-badblocks.txt <A>
   ```
3. **junkyard (tmux):** Open a second window (Ctrl-b, then c).
4. **junkyard (tmux, window 1):** Start drive B:
   ```
   sudo badblocks -wsv -b 4096 -t random -o ~/burnin/<b>-badblocks.txt <B>
   ```
5. **junkyard (tmux):** Open a third window (Ctrl-b, then c).
6. **junkyard (tmux, window 2):** Watch the temperatures, refreshed every 10 minutes. Keep them under about 50 °C (the drive's operating limit is 55 °C). If they climb past that, improve the case airflow before continuing:
   ```
   sudo watch -n 600 "smartctl -A <A> | grep -i temperature; smartctl -A <B> | grep -i temperature"
   ```
7. **junkyard (tmux):** Detach (Ctrl-b, then d). Come back with `tmux attach -t burnin`.
8. **junkyard (about 2 days later):** Reattach and check that both windows end with `Pass completed, 0 bad blocks found. (0/0/0 errors)`:
   ```
   tmux attach -t burnin
   ```
9. **junkyard:** Check both bad-block lists are empty. No output means no bad blocks:
   ```
   cat ~/burnin/<a>-badblocks.txt ~/burnin/<b>-badblocks.txt
   ```

**Done when:** both passes report 0 bad blocks and 0 errors.

### 10d. Second long test and comparison

Skipped on purpose for the first two drives (2026-12): 10b and 10c were clean.

1. **junkyard:** Start drive A's second long test:
   ```
   sudo smartctl -t long <A>
   ```
2. **junkyard:** Start drive B's:
   ```
   sudo smartctl -t long <B>
   ```
3. **junkyard (about a day later):** Check drive A's result:
   ```
   sudo smartctl -l selftest <A>
   ```
4. **junkyard:** Check drive B's result:
   ```
   sudo smartctl -l selftest <B>
   ```
5. **junkyard:** Save drive A's final report:
   ```
   sudo smartctl -x <A> > ~/burnin/<a>-2-after.txt
   ```
6. **junkyard:** Save drive B's:
   ```
   sudo smartctl -x <B> > ~/burnin/<b>-2-after.txt
   ```
7. **junkyard:** Compare drive A's counters before and after:
   ```
   diff <(grep -E 'Reallocated|Pending|Offline_Uncorrectable|CRC' ~/burnin/<a>-1-before.txt) <(grep -E 'Reallocated|Pending|Offline_Uncorrectable|CRC' ~/burnin/<a>-2-after.txt)
   ```
8. **junkyard:** Same for drive B:
   ```
   diff <(grep -E 'Reallocated|Pending|Offline_Uncorrectable|CRC' ~/burnin/<b>-1-before.txt) <(grep -E 'Reallocated|Pending|Offline_Uncorrectable|CRC' ~/burnin/<b>-2-after.txt)
   ```

How to read it:

- `Reallocated_Sector_Ct`, `Current_Pending_Sector` or `Offline_Uncorrectable` went up: the drive is failing. Return it.
- Only `UDMA_CRC_Error_Count` went up: that's the cable or the connection, not the drive. Reseat or replace the SATA cable.
- No lines from `diff`: nothing changed. Good.

**Done when:** both second long tests read `Completed without error` and the
`diff`s show no growth in reallocated, pending or uncorrectable sectors. Then
the drives are ready for LUKS (section 12) and the pool.

---

## 11. Network-bound unlock (Tang + Clevis)

Why and what: section 9, "Encryption". Config: `ansible/playbooks/nbde.yml`
(play 1 on nuc: Tang; play 2 on junkyard: Clevis). Nothing here is by hand
except the tests and the re-bind.

| | |
|---|---|
| Tang | nuc, `tangd.socket` on 7500/tcp, only junkyard and localhost may connect (socket allow-list + ufw rule) |
| Tang keys | nuc `/srv/tang` (`_tang`, 0440), backed up by nuc's Borg with the rest of `/srv` |
| Binding | `/dev/nvme0n1p3`, its own LUKS keyslot, sss threshold 2: Tang AND TPM2 (PCR 7) |
| Fallback | The LUKS passphrase (keyslot 0): Vaultwarden, paper, `vault_junkyard_luks_passphrase` |
| Switch port | USW-16-PoE port 16, Port Mode **Edge** (set by hand in UniFi; STP stays on). See "Boot time" below |

### 11a. Deploy

1. **junkyard:** Note the boot time now, to compare after (the line starting `Startup finished`):
   ```
   systemd-analyze
   ```
2. **desk:** Go to the repo:
   ```
   cd ~/git/lab/ansible
   ```
3. **desk:** Dry run. On the first run, expect `changed` for the two drop-ins, `tang` and the ufw rule on nuc, and for the Clevis packages and `lab-clevis.conf` on junkyard. A few tasks fail and are shown as `ignored` (the package or Tang isn't there yet in a dry run): that's expected. Anything `failed` that isn't ignored is not:
   ```
   labup nbde --check --diff
   ```
4. **desk:** Apply it:
   ```
   labup nbde
   ```
   Expect `Generate the Tang keys` changed, `Bind the boot disk` changed, and `Show the binding` printing one line like `1: sss '{"t":2,"pins":{"tang":[{"url":"http://<nuc-ip>:7500"}],"tpm2":{...,"pcr_ids":"7"}}}'`. Then `The binding unlocks with Tang + TPM` and `The initramfs has Clevis and the network line` pass, and the recap shows `failed=0`.
5. **desk:** Run it again. Expect `changed=0` on both hosts:
   ```
   labup nbde
   ```

6. **desk:** Check that other hosts can't reach Tang. Expect a timeout or `Connection refused`, not JSON (only junkyard and localhost are allowed):
   ```
   curl -sS -m 5 http://<nuc-ip>:7500/adv
   ```

**Done when:** step 5 shows no changes and step 6 gets no answer.

### 11b. Test: normal reboot

7. **junkyard:** Reboot:
   ```
   sudo systemctl reboot
   ```
8. **junkyard (console):** Watch, don't type. Expect the passphrase prompt to appear and then go away by itself after a few seconds.
9. **desk:** Check it's up:
   ```
   ssh junkyard true
   ```
10. **junkyard:** Compare the boot time with step 1:
   ```
   systemd-analyze
   ```

**Done when:** step 8 needed no typing.

#### Boot time (2026-12-02)

The `initrd` figure from `systemd-analyze` includes waiting for the unlock:

| Setup | initrd |
|---|---|
| Passphrase typed by hand (before Clevis) | 34 s |
| Clevis, DHCP in the initramfs | 73 s |
| Clevis, static `ip=` | 41 s |
| Clevis, static `ip=`, switch port on Edge | 8.5 s |

- **DHCP:** the lease took 65 s, so `nbde.yml` sets a static `ip=`.
- **Switch port:** the link came up at 4 s, but Clevis only reached Tang at
  39 s. That is spanning tree (STP): on a normal ("Infrastructure") port, the
  switch listens and learns for about 30 s after every link-up before it
  forwards anything, so it can catch a loop if another switch is plugged in.
  An **Edge** port forwards at once, and still falls back to the full check
  if it ever sees another switch on it. With Edge, Clevis reached Tang
  1.5 s after link-up.
- The NIC driver brings the link up fresh on every boot, so the 30 s hit
  every boot.
- Only set Edge on a port with one end device. Never on a port to another
  switch or an access point.
- If junkyard moves to another switch port, set that port to Edge, or the
  boot goes back to about 40 s. To check: `journalctl -b -o short-monotonic | grep -E 'enp2s0: Link is Up|Unlocked'`
  shows both times; they should be a couple of seconds apart.

### 11c. Test: Tang down

**Not run yet** (listed under section 9, "Still open").

What happens when nuc is down while junkyard boots (after a power cut, nuc
may come up later than junkyard).

11. **nuc:** Stop Tang:
    ```
    sudo systemctl stop tangd.socket
    ```
12. **junkyard:** Reboot:
    ```
    sudo systemctl reboot
    ```
13. **junkyard (console):** Expect the passphrase prompt to stay. Wait two minutes, don't type.
14. **nuc:** Start Tang:
    ```
    sudo systemctl start tangd.socket
    ```
15. **junkyard (console):** Expect the prompt to go away by itself within about a minute: Clevis keeps retrying. If it's still there after three minutes, type the passphrase, and write down that Clevis doesn't retry here (then a nuc outage means a trip to the console).
16. **desk:** Check it's up:
    ```
    ssh junkyard true
    ```

**Done when:** you know which way step 15 went, and junkyard is up.

### 11d. Re-binding (BIOS update, CMOS reset, TPM clear)

A BIOS update or a TPM clear changes what the TPM measures (PCR 7), so the
TPM half of the binding stops working: the passphrase prompt stays up even
though Tang is fine. The data is safe; the passphrase still works.

1. **junkyard (console):** Type the LUKS passphrase.
2. **desk:** Log in:
   ```
   ssh junkyard
   ```
3. **junkyard:** Find the binding's slot (the number before `: sss`):
   ```
   sudo clevis luks list -d /dev/nvme0n1p3
   ```
4. **junkyard:** Re-seal it to the current PCR 7 (replace `1` with step 3's slot). If it can't unlock the old binding, it asks for the LUKS passphrase:
   ```
   sudo clevis luks regen -d /dev/nvme0n1p3 -s 1
   ```
5. **desk:** Run the play. It changes nothing, and its unlock test proves the new binding works:
   ```
   labup nbde
   ```
6. **junkyard:** Reboot and watch the console, as in 11b.

**Done when:** a reboot needs no typing again.

Other cases:

- **Tang moved (new host, IP or port):** the play refuses to bind over an
  sss binding that names a different URL. Remove the old one with
  `sudo clevis luks unbind -d /dev/nvme0n1p3 -s <slot>` (asks to confirm;
  the passphrase slot stays), then `labup nbde`.
- **nuc lost:** restore `/srv/tang` from nuc's Borg onto the new Tang host,
  on the same IP and port, then `labup nbde`. Until then, type the passphrase.
- **Rotating Tang's keys:** not planned. It means `tangd-rotate-keys` on nuc,
  `clevis luks regen` on junkyard, then deleting the old (hidden) keys.

---

## 12. Data drives: LUKS2

Why: section 9, "Encryption", and [`docs/junkyard-encryption.md`](../junkyard-encryption.md).
**Destructive** for anything on the two data drives. Use the `<A>` and `<B>`
paths from 10a step 12, never `/dev/sdX`, never the NVMe.

What it makes, per drive:

| | Drive A | Drive B |
|---|---|---|
| GPT partition (one, whole disk) | `junk-a` | `junk-b` |
| Path used below | `/dev/disk/by-partlabel/junk-a` | `/dev/disk/by-partlabel/junk-b` |
| Keyslot 0 | the data-disk passphrase | the same passphrase |
| Keyslot 1 | `/etc/luks-keys/junk.key` | the same keyfile |
| Opened as | `/dev/mapper/junk-a` | `/dev/mapper/junk-b` |

- **A partition, not the whole disk:** a GPT table tells any tool or OS that
  the disk is in use, and gives a name without the serial (`by-partlabel`).
- **One new passphrase for both data drives**, not the boot disk's. It's the
  fallback if the keyfile is lost (say, the boot disk dies): Vaultwarden and
  paper. It isn't in the Ansible vault: nothing automated needs it.
- **The keyfile** is 64 random bytes on the encrypted root, root-only. It only
  exists on junkyard; anyone who can read it already has the unlocked box.
- **No wipe pass:** `badblocks` already filled both drives with random data,
  so used and unused space look the same.
- **No header backups:** a damaged header loses one disk, and the mirror
  rebuilds it from the other.
- **`crypttab` uses the LUKS UUIDs** (public, like the other disk UUIDs),
  never `by-id` paths: those contain the serials.

Naming, for every data drive from now on:

- **Names go in arrival order:** `junk-a`, `junk-b`, `junk-c`, ... After
  `junk-z` comes `junk-aa`, the way the kernel goes from `sdz` to `sdaa`.
- **A name identifies the disk, not its role.** No mirror pair or port in
  it: `zpool status` already shows the pairs, and the partition name lives on
  the disk, so it follows the disk to another port or controller.
- **A name is never reused.** A replacement gets the next letter: replacing
  with both disks connected (`zpool replace`) would otherwise put two
  `junk-a` partitions on the system, and one `by-partlabel` link would point
  at the wrong disk.
- **Every name is on the drive's tray**, next to its serial, and recorded in
  lab-private `docs/junkyard-drives.md` (name, serial, port, date added).

Until `crypttab` exists (next, in Ansible), a reboot leaves both drives
locked. That's harmless: open them again with 12d.

### 12a. Passphrase

1. **Vaultwarden:** Generate a passphrase (6 words or more) and save it as a
   new item, "junkyard data disks (LUKS)".
2. **Paper:** Write it down, kept with the boot disk's.

### 12b. Partition and format

`<A>` and `<B>` are **full paths**, not serials:
`/dev/disk/by-id/ata-TOSHIBA_MG08ACA16TE_<serial>`. Steps 3 to 5 find them.
Don't use `/dev/sdX`: the kernel hands those letters out at each boot, in
whatever order it finds the drives.

1. **desk:** Log in:
   ```
   ssh junkyard
   ```
2. **junkyard:** Check no burn-in is still running. No output expected:
   ```
   pgrep -a badblocks
   ```
3. **junkyard:** List every disk with its serial. Expect two TOSHIBA drives of about 14.6T, each with no partitions under it and `FSTYPE` empty. Note which `sdX` has which serial (compare with lab-private `docs/junkyard-drives.md`):
   ```
   lsblk -o NAME,SIZE,MODEL,FSTYPE,PARTLABEL,SERIAL
   ```
4. **junkyard:** List the drives' by-id paths. Use the two lines without `-part`. Each ends in the serial, and its arrow (`-> ../../sdX`) must match step 3. The one with `junk-a`'s serial is `<A>`, the other `<B>`:
   ```
   ls -l /dev/disk/by-id/ | grep ata-TOSHIBA
   ```
5. **junkyard:** Check `<A>` once more, pasted in full. It must point at the `sdX` that step 3 showed with `junk-a`'s serial, never at anything `nvme`:
   ```
   ls -l <A>
   ```
6. **junkyard:** Partition drive A. This erases whatever is on `<A>`, and `-s` means nobody asks first:
   ```
   sudo parted -s <A> mklabel gpt mkpart junk-a 1MiB 100%
   ```

   | Part | What it does |
   |---|---|
   | `-s` | `--script`: parted asks no questions. A flag for parted, not part of the path. Steps 3 to 5 are the "are you sure?" |
   | `<A>` | The full by-id path from step 4 |
   | `mklabel gpt` | Writes a new, empty GPT partition table. The destructive part |
   | `mkpart junk-a` | Makes one partition. On GPT the word after `mkpart` is its name, which becomes `/dev/disk/by-partlabel/junk-a` |
   | `1MiB 100%` | From 1 MiB (aligned to the 4 KiB sectors) to the end of the disk |

7. **junkyard:** Same check for `<B>` (must point at the other `sdX`):
   ```
   ls -l <B>
   ```
8. **junkyard:** Partition drive B:
   ```
   sudo parted -s <B> mklabel gpt mkpart junk-b 1MiB 100%
   ```
9. **junkyard:** Check each drive now has one partition: `junk-a` under the `sdX` with `junk-a`'s serial, `junk-b` under the other:
   ```
   lsblk -o NAME,SIZE,PARTLABEL,SERIAL
   ```
10. **junkyard:** Format A's partition. Type `YES`, then paste the passphrase twice. `--sector-size 4096` encrypts in 4 KiB units, matching the drives' physical sectors and the pool's `ashift=12`; the rest are the defaults (AES-XTS, 512-bit key, argon2id). From here on, the `by-partlabel` paths are used: no serials, and they can only name the right partition:
    ```
    sudo cryptsetup luksFormat --type luks2 --sector-size 4096 --label junk-a /dev/disk/by-partlabel/junk-a
    ```
11. **junkyard:** Same for B:
    ```
    sudo cryptsetup luksFormat --type luks2 --sector-size 4096 --label junk-b /dev/disk/by-partlabel/junk-b
    ```
12. **junkyard:** Test the passphrase on A. No error means it's right:
    ```
    sudo cryptsetup open --test-passphrase /dev/disk/by-partlabel/junk-a
    ```
13. **junkyard:** Same for B:
    ```
    sudo cryptsetup open --test-passphrase /dev/disk/by-partlabel/junk-b
    ```

**Done when:** both partitions are LUKS2 and the passphrase opens both.

### 12c. Keyfile

1. **junkyard:** Make the folder, root-only:
   ```
   sudo install -d -m 0700 /etc/luks-keys
   ```
2. **junkyard:** Make the keyfile, root-only from the start:
   ```
   sudo sh -c 'umask 077 && head -c 64 /dev/urandom > /etc/luks-keys/junk.key'
   ```
3. **junkyard:** Check it: `-rw-------`, `root root`, `etc_t`, 64 bytes:
   ```
   sudo ls -lZ /etc/luks-keys
   ```
4. **junkyard:** Add the keyfile to A (asks for the passphrase):
   ```
   sudo cryptsetup luksAddKey /dev/disk/by-partlabel/junk-a /etc/luks-keys/junk.key
   ```
5. **junkyard:** Same for B:
   ```
   sudo cryptsetup luksAddKey /dev/disk/by-partlabel/junk-b /etc/luks-keys/junk.key
   ```
6. **junkyard:** Check A: `Label: junk-a`, keyslots `0` and `1`, and `sector: 4096 [bytes]` under `Data segments`. Note the `UUID:` line for `crypttab`:
   ```
   sudo cryptsetup luksDump /dev/disk/by-partlabel/junk-a
   ```
7. **junkyard:** Same for B (`Label: junk-b`):
   ```
   sudo cryptsetup luksDump /dev/disk/by-partlabel/junk-b
   ```

**Done when:** both drives show keyslots 0 and 1.

### 12d. Open with the keyfile

1. **junkyard:** Open A with the keyfile (no prompt):
   ```
   sudo cryptsetup open --key-file /etc/luks-keys/junk.key /dev/disk/by-partlabel/junk-a junk-a
   ```
2. **junkyard:** Same for B:
   ```
   sudo cryptsetup open --key-file /etc/luks-keys/junk.key /dev/disk/by-partlabel/junk-b junk-b
   ```
3. **junkyard:** Check: under each drive, a partition, and under that a `crypt` device, `junk-a` and `junk-b`:
   ```
   lsblk -o NAME,SIZE,TYPE,FSTYPE,PARTLABEL <A> <B>
   ```

**Done when:** `/dev/mapper/junk-a` and `/dev/mapper/junk-b` exist, opened
with the keyfile.

### 12e. Label and record

1. **junkyard:** Show each drive's name next to its serial:
   ```
   lsblk -o NAME,SERIAL,PARTLABEL <A> <B>
   ```
2. **junkyard (hardware):** Label each drive's tray with its name (`junk-a`, `junk-b`), next to the serial label.
3. **desk:** Record both drives in lab-private `docs/junkyard-drives.md`: name, serial, SATA port, date added.

**Done when:** both trays carry their names and the record is committed in
lab-private.

### 12f. crypttab and a reboot test

The play writes one `crypttab` line per drive (`junkyard_data_luks` in
`junkyard.yml`) and checks the keyfile is there and root-only. It never
creates the keyfile. The reboot proves the drives open by themselves, while
they're still empty.

1. **desk:** Go to the repo:
   ```
   cd ~/git/lab/ansible
   ```
2. **desk:** Dry run. Expect `changed` only for `Data drives in crypttab` (`junk-a` and `junk-b`):
   ```
   labup junkyard --check --diff
   ```
3. **desk:** Apply it:
   ```
   labup junkyard
   ```
4. **junkyard:** Check the file: the boot disk's line (`luks-...`) unchanged, plus `junk-a` and `junk-b`, each with `UUID=...`, `/etc/luks-keys/junk.key` and `luks`:
   ```
   sudo cat /etc/crypttab
   ```
5. **junkyard:** Build a test initramfs to the side. It doesn't touch `/boot`; it shows what the next real one will contain:
   ```
   sudo dracut /var/tmp/initramfs-test.img
   ```
6. **junkyard:** Check the keyfile isn't in it (the initramfs is unencrypted). No output expected:
   ```
   sudo lsinitrd /var/tmp/initramfs-test.img | grep luks-keys
   ```
7. **junkyard:** Check its `crypttab` has only the boot disk's line, no `junk-a` or `junk-b`:
   ```
   sudo lsinitrd -f etc/crypttab /var/tmp/initramfs-test.img
   ```
8. **junkyard:** Delete the test image:
   ```
   sudo rm /var/tmp/initramfs-test.img
   ```
9. **junkyard:** Reboot:
   ```
   sudo systemctl reboot
   ```
10. **junkyard (console):** Watch, don't type. The boot disk unlocks by itself as usual (section 11b), and nothing asks for the data drives.
11. **desk:** Log in:
    ```
    ssh junkyard
    ```
12. **junkyard:** Check both drives opened: a `crypt` device `junk-a` and `junk-b`, one under each partition:
    ```
    lsblk -o NAME,TYPE,PARTLABEL /dev/disk/by-partlabel/junk-a /dev/disk/by-partlabel/junk-b
    ```
13. **junkyard:** Check nothing failed. Expect `0 loaded units listed`:
    ```
    systemctl --failed
    ```

**Done when:** after the reboot both drives are open without any typing, and
the keyfile isn't in the initramfs. Next: the pool (section 13).

---

## 13. The pool

Why the options: section 9, "Decisions". Made on the two LUKS2 devices from
section 12, never on the raw drives: ZFS must only ever see
`/dev/mapper/junk-a` and `/dev/mapper/junk-b`.

| Option | Where | Why |
|---|---|---|
| `ashift=12` | pool | 4 KiB blocks, the drives' physical sector size. **Fixed for good** per vdev |
| `autoexpand=on` | pool | Grows when both drives of a mirror are replaced with bigger ones |
| `compression=lz4` | every dataset (inherited) | Cheap, skips data that doesn't compress |
| `atime=off` | inherited | No write on every read |
| `xattr=sa` | inherited | Extended attributes in the file's own metadata; SELinux labels are xattrs |
| `acltype=posixacl` | inherited | POSIX ACLs, for NFS and Samba |
| `dnodesize=auto` | inherited | Room for those attributes, used with `xattr=sa` |
| `normalization=formD` | inherited | Unicode names as macOS sends them over SMB. **Only settable at creation**; turns on `utf8only` too |
| `canmount=off` | pool root only | Nothing lives in the pool root, only in datasets under `/junk` |

The datasets themselves come later: their list is in section 9.

The pool records the hostid (`junkyard_hostid` in the play): a different one
on import means `zpool import -f`. Step 2 checks it.

### 13a. Create

1. **desk:** Log in:
   ```
   ssh junkyard
   ```
2. **junkyard:** Check the hostid is the play's (`73b8a4fa`):
   ```
   hostid
   ```
3. **junkyard:** Check both LUKS devices are open, one under each partition:
   ```
   lsblk -o NAME,TYPE,PARTLABEL /dev/disk/by-partlabel/junk-a /dev/disk/by-partlabel/junk-b
   ```
4. **junkyard:** Check there's no pool yet. Expect `no pools available`:
   ```
   zpool list
   ```
5. **junkyard:** Dry run. `-n` only prints the layout it would create: `junk`, then `mirror`, then `junk-a` and `junk-b` under it. Nothing is written:
   ```
   sudo zpool create -n -o ashift=12 -o autoexpand=on -O compression=lz4 -O atime=off -O xattr=sa -O acltype=posixacl -O dnodesize=auto -O normalization=formD -O canmount=off junk mirror /dev/mapper/junk-a /dev/mapper/junk-b
   ```
6. **junkyard:** Create it: the same command without `-n`. `-o` sets pool properties, `-O` the root dataset's, which every dataset inherits. If it complains that a device is in use or has a filesystem on it, **stop**: never add `-f` without checking why:
   ```
   sudo zpool create -o ashift=12 -o autoexpand=on -O compression=lz4 -O atime=off -O xattr=sa -O acltype=posixacl -O dnodesize=auto -O normalization=formD -O canmount=off junk mirror /dev/mapper/junk-a /dev/mapper/junk-b
   ```

**Done when:** step 6 printed nothing (no output means it worked).

### 13b. Check

1. **junkyard:** Pool health: `state: ONLINE`, and `junk`, `mirror-0`, `junk-a`, `junk-b` all `ONLINE` with `0 0 0` errors:
   ```
   zpool status junk
   ```
2. **junkyard:** Pool properties. Expect `ashift 12` and `autoexpand on`:
   ```
   zpool get ashift,autoexpand junk
   ```
3. **junkyard:** Root dataset properties. Expect the values from the table and `utf8only on`. `SOURCE` is `local` for the ones set in step 6; `normalization` and `utf8only` show `-` (fixed at creation), `mountpoint` shows `default`:
   ```
   zfs get compression,atime,xattr,acltype,dnodesize,normalization,utf8only,canmount,mountpoint junk
   ```
4. **junkyard:** Size and mount. Expect a bit under 14.6T available (ZFS holds a little back), and `MOUNTPOINT` `/junk` (not mounted itself: `canmount=off`):
   ```
   zfs list junk
   ```
5. **junkyard:** Check the pool is in the cache file that `zfs-import-cache.service` reads at boot:
   ```
   ls -l /etc/zfs/zpool.cache
   ```

**Done when:** all of the above match.

### 13c. Reboot test

1. **junkyard:** Reboot:
   ```
   sudo systemctl reboot
   ```
2. **junkyard (console):** Watch, don't type. The boot disk unlocks by itself as usual.
3. **desk:** Log in:
   ```
   ssh junkyard
   ```
4. **junkyard:** Check the pool came back by itself, `ONLINE` with both drives:
   ```
   zpool status junk
   ```
5. **junkyard:** Check the import ran after the drives opened. Expect the two `junk-a` and `junk-b` unlock lines (`systemd-cryptsetup`), then the import:
   ```
   journalctl -b -o short-monotonic -u 'systemd-cryptsetup@junk*' -u zfs-import-cache.service
   ```
6. **junkyard:** Check nothing failed. Expect `0 loaded units listed`:
   ```
   systemctl --failed
   ```

**Done when:** the pool is `ONLINE` after a reboot without any typing.

The first run of 13c (2026-12-08) imported fine, but the **shutdown** before
it hung: dracut kept trying to close `junk-a` and `junk-b` while ZFS still
held them, until the hardware watchdog reset the box after 10 minutes. 13d
fixes that (done the same day).

### 13d. Releasing the pool at shutdown (zfs-dracut)

What happens at the end of a shutdown, top to bottom: ZFS has to let go of
`junk-a` and `junk-b` before LUKS can close them. Nothing tells it to: a
normal shutdown never exports a pool, because an export also removes it from
`/etc/zfs/zpool.cache`, and the next boot wouldn't import it. So the close
fails with "Device or resource busy" and dracut retries until the watchdog
resets the box.

The fix is OpenZFS's own package, `zfs-dracut`. It adds one step to dracut's
last stage, after root is unmounted: `zpool export -aF`. The `-F` lets go of
the drives without writing anything: the disks and the cache file stay as they
are, so the next boot imports as usual.

The rest of the package is for ZFS on root and does nothing here, except that
it puts the two pool-import services into the initramfs. The drives are still
locked at that point, so a drop-in skips them there (`/etc/initrd-release`
only exists inside the initramfs); after the switch to the real root they run
as before. All of it is in `junkyard.yml` ("Releasing the pool at shutdown"),
pinned to the installed `zfs` version, and upgraded with it by a hold lift.

1. **junkyard:** Note the boot time now (the `initrd` figure; 8.5 s in section 11):
   ```
   systemd-analyze
   ```
2. **desk:** Go to the repo:
   ```
   cd ~/git/lab/ansible
   ```
3. **desk:** Dry run. Expect `changed` for `zfs-dracut, the same version as zfs`, `Drop-in folders for the import services` and `Skip the pool import inside the initramfs` (two each) and `Reload systemd after the drop-ins`, and nothing else:
   ```
   labup junkyard --check --diff
   ```
4. **desk:** Apply it. Expect `Rebuild every initramfs` changed, then `The initramfs releases the pool, has Clevis, and no keyfile` ok:
   ```
   labup junkyard
   ```
5. **desk:** Run it again. Expect `changed=0`:
   ```
   labup junkyard
   ```
6. **junkyard:** Reboot:
   ```
   sudo systemctl reboot
   ```
7. **junkyard (console):** Watch the shutdown. It should finish within seconds, with no repeating `Disassembling device-mapper devices` lines. Then the boot disk unlocks by itself as usual. If the lines repeat again, let the watchdog reset it, and don't reboot again until it's looked at.
8. **desk:** Log in:
   ```
   ssh junkyard
   ```
9. **junkyard:** Check the pool came back, `ONLINE` with both drives:
   ```
   zpool status junk
   ```
10. **junkyard:** Check the import. Expect it skipped inside the initramfs (`unmet condition check (ConditionPathExists=!/etc/initrd-release)`), if it shows there at all, and then `Starting` and `Finished` after the drives unlock:
    ```
    journalctl -b -o short-monotonic -u zfs-import-cache.service
    ```
11. **junkyard:** Compare the boot time with step 1. The `initrd` figure should be about the same:
    ```
    systemd-analyze
    ```
12. **junkyard:** Check nothing failed. Expect `0 loaded units listed`:
    ```
    systemctl --failed
    ```

**Done when:** a reboot takes seconds to shut down, the pool is `ONLINE`
afterwards, and the boot time hasn't grown.

Result (2026-12-08): the last shutdown step took a few seconds (journal stop
to the next kernel: 15 s, about 10 s of it firmware and GRUB; the hung one
was about 7 minutes). Both imports were skipped in the initramfs and the real
one finished at 18 s, after the unlocks. Boot time:

| | firmware | loader | kernel | initrd | userspace | total |
|---|---|---|---|---|---|---|
| Before zfs-dracut | 7.7 s | 2.5 s | 0.8 s | 7.0 s | 11.1 s | 29.2 s |
| After | 7.7 s | 2.5 s | 0.8 s | 7.9 s | 10.5 s | 29.4 s |

The initrd's extra 0.9 s is most likely the `zfs` module, which zfs-dracut
now loads there. Next
(section 9): the datasets (done: section 14), the
scrub timer, ZED and smartd alerts, and the boot check extended to the pool,
in the play.

---

## 14. Datasets

The datasets from section 9's list, made by the play (`junkyard.yml`,
"Datasets"). Not `junk/tdarr`: that waits until Tdarr's `/temp` is settled.
No data moves here and nothing is exported yet: this only makes the empty
datasets.

| Part | What the play does |
|---|---|
| Pool root | `setuid=off`, `devices=off`, inherited by every dataset: nothing on a data share should run as another user or act as a device |
| Datasets | `junk/<name>`, mounted at `/junk/<name>`; `recordsize=1M` on `media` only |
| Mounted check | Stops the play if a dataset isn't mounted, so the next tasks can't write into `/junk` on the root disk instead |
| SELinux | `/junk(/.*)?` labeled `public_content_rw_t`, the type for files that sharing services read and write. Left alone, `/junk` would be `etc_runtime_t` and each dataset `default_t` |
| Top folders | Owned by 1000:1000, mode 0755 (NFS squashes every write to 1000). `backups/<host>`: root, 0700, until Borg moves (the owner is decided then) |
| Relabel | `restorecon -R /junk`, only when the rule or a dataset is new |

Removing a dataset from the list never destroys it; that's only by hand.
Snapshots (sanoid) come later; each entry already names its template.

### 14a. Create

The play refuses to run from 04:00 to 05:59.

1. **desk:** Dry run:
   ```
   labup junkyard --check --diff
   ```
   Expect changes only in the new tasks: `Pool root properties`, `Datasets`
   (13 entries), `SELinux label for the pool's files`, and the top folders
   (shown as created: the datasets don't exist yet in a dry run, and
   nothing is written). `Every dataset is mounted` and `Apply the label`
   are skipped in a dry run. If anything else shows a change, **stop**.
2. **desk:** The real run:
   ```
   labup junkyard
   ```

### 14b. Check

1. **junkyard:** Every dataset. Expect `junk` with `MOUNTED no` (the pool
   root, `canmount=off`) and 13 datasets with `yes`; `RECSIZE 1M` on
   `junk/media` only, 128K elsewhere; `SETUID` and `DEVICES` `off` everywhere:
   ```
   zfs list -r -o name,mounted,mountpoint,recordsize,setuid,devices junk
   ```
2. **junkyard:** The top folders. Expect `public_content_rw_t` on every
   line; `richard richard` and `drwxr-xr-x` on the shared ones; `root root` and
   `drwx------` on the five under `backups/`:
   ```
   ls -ldZ /junk /junk/* /junk/backups/*
   ```
3. **junkyard:** A folder really is the dataset, not the root disk. Expect
   `junk/games` in the `Filesystem` column:
   ```
   df -h /junk/games
   ```
4. **junkyard:** Write a test file as yourself (no `sudo`):
   ```
   touch /junk/games/write-test
   ```
5. **junkyard:** Check its owner and label. Expect `richard richard` and
   `public_content_rw_t` (a new file takes the folder's label):
   ```
   ls -lZ /junk/games/write-test
   ```
6. **junkyard:** Remove it:
   ```
   rm /junk/games/write-test
   ```

### 14c. Reboot test

The datasets mount at boot from `zfs-mount.service`, after the import.

1. **junkyard:** Reboot:
   ```
   sudo systemctl reboot
   ```
2. **desk:** Log in once it's back:
   ```
   ssh junkyard
   ```
3. **junkyard:** Expect the same 13 datasets with `MOUNTED yes`:
   ```
   zfs list -r -o name,mounted junk
   ```
4. **junkyard:** Check nothing failed. Expect `0 loaded units listed`:
   ```
   systemctl --failed
   ```

**Done when:** all 13 datasets are mounted after a reboot, with the label and
owners from 14b.

**Done 2026-12-09:** all 13 mounted after the reboot, no failed units.
