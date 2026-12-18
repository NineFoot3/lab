# runbook-junkyard

## Purpose

Rebuilding junkyard's OS when it's gone or being replaced: a dead boot disk, new hardware,
or a clean reinstall. This runbook ends with a working box: RHEL installed, ZFS installed,
the boot disk unlocking by itself, SSH key-only, the alerts working, and no pool.
[runbook-data-disks](runbook-data-disks.md) starts from there.

The OS is fine and only the pool is in trouble? Then this isn't the runbook: see
runbook-data-disks or [upkeep](upkeep.md).

> [!IMPORTANT]
> The data drives stay unplugged the whole time, so nothing here can touch the pool.

How to read the steps, the placeholders, and where Ansible runs:
[README](README.md#reading-the-runbooks).

**If Tang (nuc) or the TPM can't answer, a boot waits for the LUKS passphrase at junkyard's
console** (monitor and keyboard). dnf-automatic never reboots.

## Contents

0. [Before you start](#0-before-you-start)
1. [BIOS settings](#1-bios-settings)
2. [RHEL install](#2-rhel-install)
3. [SSH: the new host key](#3-ssh-the-new-host-key)
4. [Check the disk layout](#4-check-the-disk-layout)
5. [OpenZFS install](#5-openzfs-install)
6. [Ansible: the OS roles](#6-ansible-the-os-roles)
7. [Boot-disk unlock (Tang + Clevis)](#7-boot-disk-unlock-tang--clevis)
8. [Verify (one reboot)](#8-verify-one-reboot)
9. [Commit junkyard's new values](#9-commit-junkyards-new-values)

---

## 0. Before you start

Have these at hand before anything is unplugged:

- junkyard's console: a monitor and a keyboard.
- A RHEL 10 DVD ISO on a USB stick (Red Hat Developer subscription).
- From Vaultwarden (or the paper copy):
  - the boot disk's LUKS passphrase. Reuse the old one: `nbde.yml` reads it from the vault
    (`vault_junkyard_luks_passphrase`) to bind Clevis, so a new passphrase also means a
    vault edit;
  - the RHSM organization ID and activation key.
- desk, with `lab` and `lab-private` cloned and the vault password file in place.
- nuc up: it runs Tang (section 7) and Vaultwarden.

**On junkyard (if the old install still boots):**

1. Unregister it, so the Red Hat console doesn't keep a stale system:
   ```sh
   sudo subscription-manager unregister
   ```
   Old install already dead? Remove it in the Red Hat console afterwards instead.

**On junkyard (hardware):**

2. Power off.
3. Unplug every data drive's SATA data cable (which ports: lab-private
   `docs/junkyard-drives.md`). Leave the boot disk (NVMe) in.

**Done when:** only the NVMe is connected.

## 1. BIOS settings

Also redo these after a BIOS update or a CMOS reset. On other hardware the menu names
differ: set the same thing under its own name.

**On junkyard (BIOS):**

1. RAM sticks in slots **A2 and B2** (the dual-channel pair).
2. **CPU Cooler Tuning = Boxed Cooler**: sane power limits for the stock cooler.
3. **Restore after AC Power Loss = Power On**: the NAS comes back by itself after an
   outage.
4. **Secure Boot = Disabled**. Why: [encryption](encryption.md).
5. Save and exit.

**Done when:** checked in section 8 (`mokutil --sb-state` says disabled).

## 2. RHEL install

**On junkyard (installer):**

The installer's choices, in the order it shows them.

1. **Language:** English (United States). Keyboard `us`.
2. **Time & Date:** America/Chicago, network time on.
3. **Software Selection:** **Minimal Install**, no add-ons.
4. **Network & Host Name:** turn the Ethernet **ON**. Host name `junkyard`, then
   **Apply**. The installer names the volume group after the host name, and the play
   expects `rhel_junkyard`.
5. **Connect to Red Hat:** Authentication **Activation Key**, with the organization ID and
   activation key from section 0. **Uncheck** "Connect to Red Hat Insights". Leave System
   Purpose empty. Click **Register**. (The play's registration task then has nothing to
   do.)
6. **Installation Destination:** select only the boot NVMe (today a Samsung 970 PRO).
   Storage Configuration **Custom**, then **Done**. (The "Encrypt my data" box isn't here:
   it's on the next page.)
7. **Manual Partitioning:** if an old install is listed, select any of its partitions,
   click **−**, check **Delete all file systems which are only used by Red Hat Enterprise
   Linux…**, and click **Delete It**. Without this there's no free space and step 9
   fails. Leave the `/boot/efi` partition that stays under **Unknown** (the new install
   reuses it), and the USB stick (`iso9660`).
8. **Manual Partitioning:** scheme **LVM**. Check **Encrypt my data**.
9. **Manual Partitioning:** click "Click here to create them automatically".
10. **Manual Partitioning:** select `/home`. **Desired Capacity** `50 GiB`, then **Update
    Settings**. (No `/home` made? Add it with `+`: mount point `/home`, `50 GiB`, XFS.)
11. **Manual Partitioning:** with `/home` still selected, click **Modify...** under Volume
    Group. **Don't skip this:** until it's done the Volume Group dropdown shows only
    about 4 MiB free. Check: name `rhel_junkyard`, **Encrypt** checked, LUKS version
    `luks2`. Set **Size policy** to **As large as possible** (otherwise the VG shrinks to
    fit the LVs and the free space stays outside LVM). Click **Save**. The dropdown now
    shows `rhel_junkyard (338.75 GiB free)`.
12. **Manual Partitioning:** check the list: `/boot/efi` about 600 MiB, `/boot` 2 GiB, `/`
    70 GiB, `swap` about 15.6 GiB, `/home` 50 GiB, all XFS except efi and swap. Click
    **Done**.
13. **Disk Encryption Passphrase:** the boot disk's LUKS passphrase from section 0. Click
    **Save Passphrase**, then **Accept Changes**.
14. **Root Account:** leave root **disabled**. Emergency mode still works through GRUB:
    [upkeep: Boot stops in emergency mode](upkeep.md#boot-stops-in-emergency-mode).
15. **User Creation:** `richard`, **Make this user administrator** checked, a password
    (for the console, Cockpit and `sudo`; SSH is key-only after the play).
16. **KDUMP:** it says "Kdump may require extra setup for encrypted devices" and blocks
    the install until it's opened. Open it, leave kdump **enabled**, click **Done**.
17. Click **Begin Installation**.
18. When it finishes, click **Reboot System**. Leave the USB stick in for now: pulling it
    before the reboot confuses the installer.

**Not tested:** with the data drives unplugged, step 6's disk list should show only the
NVMe and the USB stick. If a data drive shows up anyway, stop: it isn't unplugged.

**On junkyard (console):**

19. When the screen goes black, pull the USB stick. (The installer's boot menu comes up
    anyway? Pull the stick and press Ctrl-Alt-Del.)
20. Type the LUKS passphrase.

**Done when:** the boot carries on after the passphrase to a login prompt.

## 3. SSH: the new host key

The UDM's DHCP reservation and both DNS records (`junkyard`, `junkyard-pit`) stay the same:
same MAC, same address. junkyard's SSH host key is new on every reinstall, so every
machine that knew the old one has to forget it.

**On junkyard (console):**

1. Print the new host key's fingerprint:
   ```sh
   ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
   ```

**On desk:**

2. `ssh-keygen -R junkyard`
3. `ssh-keygen -R junkyard.<domain>`
4. `ssh-keygen -R <junkyard-ip>`
5. `ssh junkyard true`. Accept the host key only if its fingerprint matches step 1.
6. `ssh-copy-id junkyard`

**On macbook:**

7. `ssh-keygen -R junkyard`
8. `ssh-keygen -R junkyard.<domain>`
9. `ssh-keygen -R <junkyard-ip>`

**On phone:**

10. In the SSH app, delete junkyard's saved host key.

**Done when:** on desk, `ssh junkyard true` works without a password. The macbook and the
phone are tested in section 6, once the play has put their SSH public keys on junkyard.

Each Borg client also pins junkyard's SSH host key, for its backups. That's
runbook-data-disks (F6): `borg.yml` needs junkyard's Borg accounts, which come with the
pool.

## 4. Check the disk layout

The design: [OS and ZFS](design.md#os-and-zfs).

**On junkyard:**

1. `lsblk -f /dev/nvme0n1`. Expect `nvme0n1p1` vfat (about 600M), `nvme0n1p2` xfs (2G),
   and `nvme0n1p3` `crypto_LUKS` with the LVs inside it.
2. `sudo vgs rhel_junkyard`. Expect `VFree` about 339g.

**Done when:** both match. If the installer's sizes differ, fix them before section 5.

## 5. OpenZFS install

By hand, before Ansible. **No `dnf update` until section 6 is done:** until the play puts
the kernel hold in place, an update installs the newest kernel and makes it the default,
and the ZFS kmod may not be built for it.

**On junkyard:**

1. Install the OpenZFS repo package:
   ```sh
   sudo dnf install https://zfsonlinux.org/epel/zfs-release-3-0.el10.noarch.rpm
   ```
2. Check its signing key. Compare the fingerprint with the one on OpenZFS's own
   "RHEL-based distro" install page, not only with this file. Expect
   `7DC7 299D CF7C 7FD9 CD87  701B A599 FD5E 9DB8 4141` (OpenZFS <release@openzfs.org>):
   ```sh
   gpg --show-keys --with-fingerprint /etc/pki/rpm-gpg/RPM-GPG-KEY-openzfs-el-10
   ```
3. Turn off the DKMS repo: `sudo dnf config-manager --disable zfs`
4. Turn on the kABI-tracking kmod repo: `sudo dnf config-manager --enable zfs-kmod`
5. `sudo dnf install zfs`. If the installed kernel is from an older RHEL minor than the
   one the repo builds for, this pulls in a kernel from that minor too.
6. Which kernel the kmod is built for. The folder name after `/lib/modules/` is
   `<kmod-kernel>` below (like `6.12.0-264.22.1.el10_3.x86_64`):
   ```sh
   rpm -ql kmod-zfs | grep -m1 '^/lib/modules'
   ```
7. Install exactly that kernel, if `rpm -q kernel` doesn't list it yet. It becomes the
   default (the hold isn't in place yet):
   ```sh
   sudo dnf install kernel-<kmod-kernel>
   ```
8. Update everything except the kernel:
   ```sh
   sudo dnf update --exclude='kernel*'
   ```
9. `sudo systemctl reboot`

**On junkyard (console):**

10. Type the LUKS passphrase.

**On junkyard:**

11. `uname -r`. Expect `<kmod-kernel>`.
12. `sudo modprobe zfs`. Its messages go to the console and `journalctl -k`, not to your
    SSH terminal. `module verification failed ... tainting kernel` and `license 'CDDL'
    taints kernel` are expected: the module is unsigned and not GPL.
13. The boot disk's new LUKS UUID (the reinstall made a new one). The data drives are
    unplugged, so the only NVMe is the boot disk:
    ```sh
    sudo cryptsetup luksUUID /dev/nvme0n1p3
    ```
    It's `<luks-uuid>` below.
14. `ip -br link`: the wired NIC's name, the one that's `UP` (today `enp2s0`).

**On desk:**

15. In `~/git/lab`, `ansible/host_vars/junkyard.yml`: set `junkyard_boot_kernel` to
    `<kmod-kernel>`, if it differs.
16. Same file: set `nbde_luks_device` to `/dev/disk/by-uuid/<luks-uuid>`.
17. Same file: set `nbde_nic` to step 14's name, if it differs.

Don't commit yet: the plays read the working copy, and section 9 commits the file once
junkyard is up.

**Done when:** on junkyard, `zfs version` prints `zfs-2.x` and `zfs-kmod-2.x` with the same
version, and `host_vars/junkyard.yml` has step 13's UUID.

Why the kernel can differ from the old junkyard's: the hold kept the old one on its kernel,
but `dnf install zfs` takes the newest kmod the repo has on rebuild day. Months later,
that's likely built for a newer kernel.

## 6. Ansible: the OS roles

junkyard's play, without the roles that need the pool. Those run in runbook-data-disks.
`junkyard_filesystems` (the boot disk's `/home` and `/tmp` options and the LV sizes) does
run here.

The play checks a fresh key-only SSH login from desk three times: after authorized_keys,
after the sshd reload, and after the firewall change. A failed check stops the play.

> [!TIP]
> Reminder: run each play with `--check --diff` first. Read the diff, and check that the
> PLAY RECAP shows `failed=0`. Then run the same line without them.

**On desk:**

1. Open an SSH session to junkyard and leave it open until step 8: it's the way back in
   if SSH breaks (an sshd reload doesn't drop it).
   ```sh
   ssh junkyard
   ```
2. In a new terminal, the Pushover setup. junkyard's play refuses to run without it. The
   dry run shows `/usr/local/bin/pushover` and `/etc/pushover.conf` (its contents hidden):
   ```sh
   ansible-playbook playbooks/pushover.yml --limit junkyard
   ```
3. junkyard's play, skipping the roles that need the pool. The dry run: the EPEL and COPR
   package tasks fail and are ignored (the repos aren't there yet in a dry run), and the
   authorized_keys diff shows only three SSH public keys, with the comments `desk`,
   `macbook` and `phone`:
   ```sh
   ansible-playbook playbooks/junkyard.yml --skip-tags storage,borg,datasets,sanoid,nfs,samba,monitoring,offsite
   ```
4. etckeeper:
   ```sh
   ansible-playbook playbooks/etckeeper.yml --limit junkyard
   ```
5. The login motd. With no pool it shows no fill bar:
   ```sh
   ansible-playbook playbooks/motd.yml --limit junkyard
   ```

**On macbook:**

6. `ssh junkyard true`

**On phone:**

7. A new SSH login to junkyard in the SSH app.

**On desk:**

8. Close the session from step 1.

**Done when:** every run ends with `failed=0`, and steps 6 and 7 log in.

Already set up, with nothing behind it yet: the firewall opens 2049/tcp to the NFS clients
and 445/tcp to the macbook, but nothing listens there until runbook-data-disks.

## 7. Boot-disk unlock (Tang + Clevis)

At boot, the boot disk unlocks by itself when both nuc's Tang server and junkyard's TPM
answer. Otherwise it waits for the passphrase at the console. How and why:
[encryption](encryption.md).

| | |
|---|---|
| Tang | nuc, 7500/tcp, only junkyard may connect |
| Binding | the boot disk's LUKS partition, its own keyslot, sss threshold 2: Tang AND TPM2 (PCR 7) |
| Fallback | the LUKS passphrase (keyslot 0) |

The play finds the boot disk by `nbde_luks_device` and the NIC by `nbde_nic`, both set in
section 5. If it fails to find the disk, the UUID there is still the old one: go back to
section 5, step 13.

> [!TIP]
> Reminder: run each play with `--check --diff` first. Read the diff, and check that the
> PLAY RECAP shows `failed=0`. Then run the same line without them.

**On desk:**

1. The boot-disk unlock, with no `--limit`: it covers nuc's Tang side too. The dry run:
   changes on junkyard only (the Clevis packages, `lab-clevis.conf`, the curl timeout
   files); nuc unchanged, since Tang and its keys are already there. The real run: `Bind
   the boot disk` changed, and `Show the binding` printing one line with `sss`, `tang`,
   `tpm2` and `"pcr_ids":"7"`:
   ```sh
   ansible-playbook playbooks/nbde.yml
   ```
2. The same line once more. Expect `changed=0` on both hosts.
3. Check that other machines can't reach Tang. Expect a timeout or `Connection refused`,
   not JSON:
   ```sh
   curl -sS -m 5 http://<nuc-ip>:7500/adv
   ```

**Done when:** step 2 shows no changes and step 3 gets no answer.

New switch port or switch? Turn STP off on that port (or set it to Edge), or every unlock
waits about 40 s for the port.

## 8. Verify (one reboot)

One reboot tests both the play's boot-time pieces and the unlock.

**On desk:**

1. Password login is refused. Expect `Permission denied (publickey)`:
   ```sh
   ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password junkyard
   ```

**On junkyard:**

2. The effective sshd settings. Expect `passwordauthentication no`,
   `kbdinteractiveauthentication no`, `permitrootlogin no`, `allowusers richard` and
   `x11forwarding no`:
   ```sh
   sudo sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|allowusers|x11forwarding) '
   ```
   (`allowusers` shows `borg-*` too once runbook-data-disks has run.)
3. The firewall. Expect no `ssh` or `cockpit` under `services` (`dhcpv6-client` stays).
   The rich rules: 22 from the LAN and WireGuard subnets, 9090 and 9100 from nuc, 2049
   from each NFS client, 445 from the macbook's two addresses:
   ```sh
   sudo firewall-cmd --zone=public --list-all
   ```
4. `sudo grubby --default-kernel`. Expect `junkyard_boot_kernel`'s kernel.
5. `grep UPDATEDEFAULT /etc/sysconfig/kernel`. Expect `UPDATEDEFAULT=no`: a new kernel
   never becomes the default.
6. `dnf check-update`. The hold is active: nothing named `kernel*`, `kmod-zfs` or `zfs*`.
7. `hostid`. Expect `73b8a4fa`: the pool records it, and runbook-data-disks imports by it.
8. `mokutil --sb-state`. Expect `SecureBoot disabled`.
9. `dnf repolist`. Expect `epel`, `codeready-builder-for-rhel-10-x86_64-rpms`, the starship
   COPR and `zfs-kmod`, and no `zfs`.
10. `sudo subscription-manager status`. Expect it registered.
11. `rpm -q insights-client rhc`. Expect "not installed" for both.
12. `sudo systemctl reboot`

**On junkyard (console):**

13. Watch, don't type. Expect the passphrase prompt to go away by itself within seconds.

**On desk:**

14. `ssh junkyard`. Expect the motd at login: it's up.

**On junkyard:**

15. `uname -r`. Still the pinned kernel.
16. `findmnt -o SOURCE,SIZE,OPTIONS /home`. Expect `/dev/mapper/rhel_junkyard-home`, about
    50G, and `nodev,nosuid` among the options.
17. `findmnt -o SOURCE,OPTIONS /tmp`. Expect `tmpfs` with `nosuid,nodev,noexec`.
18. `sudo vgs rhel_junkyard`. Expect `VFree` about 339g.
19. `systemd-analyze`. A sanity check: about 45 s in all.
20. `systemctl list-timers dnf-automatic.timer zfs-kmod-watch.timer`. Expect both with a
    next run time.
21. Run the kmod watcher once. Expect `No new kmod-zfs` (or a Pushover, if OpenZFS has
    published a newer one):
    ```sh
    sudo systemctl start zfs-kmod-watch.service && journalctl -u zfs-kmod-watch.service -b -o cat --no-pager | grep kmod-zfs
    ```
22. A test alert:
    ```sh
    sudo systemctl start junkyard-alert@test.service
    ```
23. node-exporter answers locally:
    ```sh
    curl -s localhost:9100/metrics | head -3
    ```
24. etckeeper has its first commit:
    ```sh
    sudo git -C /etc log --oneline | tail -1
    ```

**On phone (Pushover):**

25. Expect two "Junkyard Dawg" alerts:
    - priority 1, "junkyard boot check failed", with only `Pool junk is not imported.` in
      it. Expected at every boot until runbook-data-disks;
    - "junkyard: test failed", from step 22.

**On desk:**

26. Cockpit: open `https://junkyard-pit.<domain>` and log in as `richard`.

**Done when:** every step matches, and the boot check's only problem is the pool.

Until runbook-data-disks, `junkyard-boot-check.service` also shows in `systemctl --failed`
(it exits 1 when the pool is missing). It sends its own alert, so nothing else alerts on
it.

Trouble with SSH or the boot: [upkeep: Trouble](upkeep.md#trouble).

## 9. Commit junkyard's new values

Section 5 changed `host_vars/junkyard.yml`: always the boot disk's LUKS UUID, maybe the
kernel and the NIC. So this runs on every rebuild. It's committed now, at the end, so
there's no git work in the middle of the rebuild.

**On desk:**

1. In `~/git/lab`, a branch for the rebuild:
   ```sh
   git switch -c junkyard-rebuild
   ```
2. Commit `ansible/host_vars/junkyard.yml`.
3. Push the branch. **Don't merge it yet:** runbook-data-disks adds its own `host_vars`
   changes to the same branch and merges it at the end (its F9). One branch and one merge
   per rebuild, and the push keeps the commit safe on Forgejo while the data drives' part
   may take days.

**Done when:** `git status` is clean on `junkyard-rebuild`, and the branch is on Forgejo.

## Next

**junkyard is done** when it boots unattended, SSH is key-only from desk, the macbook and
the phone, and the alerts work. Next, the data drives:
[runbook-data-disks](runbook-data-disks.md).
