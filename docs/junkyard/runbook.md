# junkyard runbook

Steps for building junkyard: what to type, and what to expect. Keeping it
running afterward: [upkeep.md](upkeep.md). Why things are the way they are:
[design.md](design.md). What happened along the way: [history.md](history.md).
Placeholders such as `<domain>`: [README.md](README.md).

Every step names the machine first. Run them in order, one at a time.

Ansible commands run on desk from the lab repo's `ansible/` folder
(`cd ~/git/lab/ansible`): `ansible.cfg` there uses relative paths. It also
asks for the sudo password on every run (`become_ask_pass`), so `-K` isn't
needed.

**If Tang (nuc) or the TPM can't answer, the boot waits for the LUKS
passphrase at junkyard's console** (monitor + keyboard). dnf-automatic never
reboots.

## Status

**Done**

- 1 to 5, the base system: 2026-12-01.
- 6, network-bound unlock: 2026-12-02. Its Tang-down test (6.3) hasn't been run.
- 7, burn-in: 2026-12 (7.4 skipped: 7.2 and 7.3 were clean).
- 8, LUKS2 on the data drives: 2026-12-08.
- 9, the pool: 2026-12-08.
- 10, datasets: 2026-12-09.
- 11, snapshots (sanoid): 2026-12-10 (11.1 to 11.3 on 12-09; 11.4, the
  day's 24 hourly snapshots, on 12-10).
- 12, NFS exports: 2026-12-10 (12.1 was only checked on 12-09; the real
  run was 12-10, before section 13).
- 13, NFS over TLS: 2026-12-10.
- 14, scrub and alerts: 2026-12-10.

**Next**

- 15, the Borg target: 15.1 to 15.3 done (pi4 moved 2026-12-11, its
  first nightly backup to junkyard 12-12). 15.4 (nuc, deck, desk,
  techtop) done 2026-12-13 to 12-14 (first nightly backups to junkyard
  12-14).
  15.5 (the accounts' homes out of the pool) done 2026-12-14; its step 9
  (the nightly runs' check: no denials) done 2026-12-15.
- 16, moving data from landfill: 16.1 (NFS mounts on the hosts), 16.2
  (the bulk copy, 12-11 to 12-13, 5.2 TiB, no errors) and 16.3 (catch-up
  and switch, under Docker) done 2026-12-13. 16.4: Audiobookshelf's
  metadata and the homeassistant rename done 2026-12-14; `emulation`
  (1.52 TB library copied in 4 h 52 min) done 2026-12-14; HA's backups
  (steps 1 to 9, and landfill's entry removed from HA) done 2026-12-14,
  step 10 (the 04:52 automatic backup on junkyard) done 2026-12-15.
- 17, the off-site copy of the Borg repos: done 2026-12-13 to 12-14 (first
  06:30 run 12-14).
  17.1 (Home Assistant's tarballs too) done 2026-12-14; the first 06:30
  run with them OK on 12-15.
- 18, the ZFS ARC limit: done 2026-12-14 (8 GiB, on trial until about
  12-21); step 7 done at the 12-14 evening reboot.
- 19, Samba for the macbook: done 2026-12-15 (tested over WireGuard).

Not written yet: each gets its steps when it's next.

- Later: [backing up junkyard itself](design.md#backing-up-junkyard-itself).

**Known gaps**

- **A rebuild stops at section 4.** The play refuses to run without the
  data-drive keyfile, which only exists after section 8. Not solved yet. On a
  rebuild where the data drives survive, the keyfile is gone with the old boot
  disk: open the drives with their passphrase and make a new one (8.3), before
  the play.
- No steps yet for adding a mirror pair or replacing a failed drive.

**Watch for**

- A slow unlock: twice now (2026-12-09 and 2026-12-14, [history](history.md#2026-12-14-slow-unlock-again)).
  Clevis's first request after link-up gets no answer and, with no timeout
  of its own, waits out TCP's retries (about 2 min) before trying again. On
  12-14 nuc logged no request at all. Since 6.5 (curl timeout) a lost
  request costs about 5 s, not 2 minutes. Why it's lost is still open: on
  nuc, `sudo tcpdump -ni any port 7500` during a reboot shows whether the
  first request arrives.

## Contents

1. [BIOS settings](#1-bios-settings)
2. [RHEL install](#2-rhel-install)
3. [OpenZFS install](#3-openzfs-install)
4. [Ansible run](#4-ansible-run)
5. [Verify](#5-verify)
6. [Network-bound unlock (Tang + Clevis)](#6-network-bound-unlock-tang--clevis)
7. [Data drives: install and burn-in](#7-data-drives-install-and-burn-in)
8. [Data drives: LUKS2](#8-data-drives-luks2)
9. [The pool](#9-the-pool)
10. [Datasets](#10-datasets)
11. [Snapshots](#11-snapshots)
12. [NFS exports](#12-nfs-exports)
13. [NFS over TLS](#13-nfs-over-tls)
14. [Scrub and alerts](#14-scrub-and-alerts)
15. [Borg target](#15-borg-target)
16. [Moving data from landfill](#16-moving-data-from-landfill) (16.4 partly written)
17. [Off-site copy](#17-off-site-copy)
18. [ZFS ARC limit](#18-zfs-arc-limit)

Keeping it running (upgrades, re-binding, trouble, the NFS CA): [upkeep.md](upkeep.md).

---

## 1. BIOS settings

Done by hand. Redo after a BIOS update or a CMOS reset.

1. **junkyard (BIOS):** Check the RAM sticks are in slots **A2 and B2** (the dual-channel pair).
2. **junkyard (BIOS):** Set **CPU Cooler Tuning = Boxed Cooler**. This keeps power limits sane for the stock cooler.
3. **junkyard (BIOS):** Set **Restore after AC Power Loss = Power On**, so the NAS comes back by itself after an outage.
4. **junkyard (BIOS):** Set **Secure Boot = Disabled**. The OpenZFS kmod is unsigned, and enrolling our own MOK key was decided against.
5. **junkyard (BIOS):** Save and exit.

If the CPU runs hot, check the stock cooler's seating first ([history](history.md)).

**Done when:**

- **junkyard:** `mokutil --sb-state` prints `SecureBoot disabled`.
- **junkyard:** The CPU package temperature stays well under 100 °C under load (`sensors` once `lm_sensors` is installed).

## 2. RHEL install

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
14. **Root Account:** leave root **disabled**. Emergency mode still works through the GRUB step in [upkeep 3.2](upkeep.md#32-boot-stops-in-emergency-mode).
15. **User Creation:** `richard`, **Make this user administrator** checked, a password (console, Cockpit and `sudo`; SSH is key-only after the play).
16. **KDUMP:** it shows "Kdump may require extra setup for encrypted devices" and blocks the install until opened. Open it, leave kdump **enabled**, click **Done**. (Whether a crash dump works with the encrypted root is untested: see Status.)
17. Click **Begin Installation**.
18. When it finishes, click **Reboot System**. Leave the USB stick in for now: pulling it before the reboot confuses the installer.
19. **junkyard:** When the screen goes black, pull the USB stick. (If the installer's boot menu comes up anyway, pull the stick and press Ctrl-Alt-Del.)
20. **junkyard (console):** At boot, type the LUKS passphrase.

### 2.1 After the first boot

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
10. **phone:** In the SSH app, delete the saved host key for junkyard. (The macbook and phone keys arrive with the play's authorized_keys in section 4; they're tested there.)

**Done when (desk):** `ssh junkyard true` works without asking for a password.

### 2.2 Check the disk layout

The layout and why: [design: Boot disk](design.md#boot-disk).

1. **junkyard:** The partitions. Expect `nvme0n1p1` (vfat, about 600M), `nvme0n1p2` (xfs, 2G) and `nvme0n1p3` (`crypto_LUKS`) with the LVs inside it:
   ```
   lsblk -f /dev/nvme0n1
   ```
2. **junkyard:** The free space. Expect `VFree` about 339g:
   ```
   sudo vgs rhel_junkyard
   ```

**Done when:** both match. If the installer's sizes differ, fix them before section 3.

## 3. OpenZFS install

By hand, before Ansible. Then run Ansible (section 4) **before** any
`dnf update`: until the hold is in place, an update installs the newest
kernel and makes it the default.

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
5. **junkyard:** Install ZFS. If the installed kernel is from an older RHEL minor than the one the repo builds for, this also pulls in a kernel from that minor. If it's the same minor, the installed kernel is kept and the kmod is linked into it:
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
8. **desk:** Set `junkyard_boot_kernel` in `ansible/host_vars/junkyard.yml` to that kernel (plus `.x86_64`), if it differs.
9. **junkyard:** Update everything except the kernel:
   ```
   sudo dnf update --exclude='kernel*'
   ```
10. **junkyard (BIOS):** Secure Boot off (section 1, step 4).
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

## 4. Ansible run

What it does: everything in the play's header comment. Pushover comes first:
the junkyard play refuses to run without `/usr/local/bin/pushover`.

**On a rebuild,** the play stops at the data-drive keyfile check (see
Status, "Known gaps").

The play checks a fresh key-only login from desk three times: after
authorized_keys, after the sshd reload, and after the firewall change. If a
check fails, the play stops.

1. **desk:** Open a terminal and SSH into junkyard. Leave this session open the whole time; it's the way back in if something goes wrong (an sshd reload doesn't drop it):
   ```
   ssh junkyard
   ```
2. **desk (new terminal):** Pushover dry run. Expect `/usr/local/bin/pushover` and `/etc/pushover.conf` (contents hidden by `no_log`):
   ```
   ansible-playbook playbooks/pushover.yml --limit junkyard --check --diff
   ```
3. **desk:** Apply it:
   ```
   ansible-playbook playbooks/pushover.yml --limit junkyard
   ```
4. **desk:** junkyard dry run. On the first run, the EPEL and COPR package tasks fail in check mode (the repos aren't there yet); those failures are ignored. Read the authorized_keys diff: only the three keys, with comments `desk`, `macbook` and `phone`:
   ```
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```
5. **desk:** Apply:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```
6. **macbook:** Check that a new SSH login still works:
   ```
   ssh junkyard true
   ```
7. **phone:** Open a new SSH login to junkyard in the SSH app.
8. **desk:** etckeeper dry run (EPEL has it now):
   ```
   ansible-playbook playbooks/etckeeper.yml --limit junkyard --check --diff
   ```
9. **desk:** Apply etckeeper:
    ```
    ansible-playbook playbooks/etckeeper.yml --limit junkyard
    ```
10. **desk:** motd dry run:
    ```
    ansible-playbook playbooks/motd.yml --limit junkyard --check --diff
    ```
11. **desk:** Apply the motd:
    ```
    ansible-playbook playbooks/motd.yml --limit junkyard
    ```
12. **desk:** Close the SSH session from step 1.

**Done when:** the play finishes with no failures. Then section 5.

## 5. Verify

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
5. **junkyard:** The default kernel is the pinned one (`junkyard_boot_kernel` in `ansible/host_vars/junkyard.yml`):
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

**Done when:** every step matches. If SSH or the boot goes wrong: [upkeep 3](upkeep.md#3-trouble).

## 6. Network-bound unlock (Tang + Clevis)

Why: [encryption.md](encryption.md) and [design: Encryption](design.md#encryption).
Config: `ansible/playbooks/nbde.yml`
(play 1 on nuc: Tang; play 2 on junkyard: Clevis). Nothing here is by hand
except the tests and the re-bind.

| | |
|---|---|
| Tang | nuc, `tangd.socket` on 7500/tcp, only junkyard and localhost may connect (socket allow-list + ufw rule) |
| Tang keys | nuc `/srv/tang` (`_tang`, 0440), backed up by nuc's Borg with the rest of `/srv` |
| Binding | `/dev/nvme0n1p3`, its own LUKS keyslot, sss threshold 2: Tang AND TPM2 (PCR 7) |
| Fallback | The LUKS passphrase (keyslot 0): Vaultwarden, paper, `vault_junkyard_luks_passphrase` |
| Switch port | USW Flex 2.5G 5 (desk switch) port 2, 2.5 GbE, since 2026-12-14. STP off, Non-STP Loop Protection on (set by hand in UniFi). Before: USW-16-PoE port 16 (1 GbE) on Edge. Why: [design: Boot time](design.md#boot-time) |

### 6.1 Deploy

1. **junkyard:** Note the boot time now, to compare after (the line starting `Startup finished`):
   ```
   systemd-analyze
   ```
2. **desk:** Dry run. On the first run, expect `changed` for the two drop-ins, `tang` and the ufw rule on nuc, and for the Clevis packages and `lab-clevis.conf` on junkyard. A few tasks fail and are shown as `ignored` (the package or Tang isn't there yet in a dry run): that's expected. Anything `failed` that isn't ignored is not:
   ```
   ansible-playbook playbooks/nbde.yml --check --diff
   ```
3. **desk:** Apply it:
   ```
   ansible-playbook playbooks/nbde.yml
   ```
   Expect `Generate the Tang keys` changed, `Bind the boot disk` changed, and `Show the binding` printing one line like `1: sss '{"t":2,"pins":{"tang":[{"url":"http://<nuc-ip>:7500"}],"tpm2":{...,"pcr_ids":"7"}}}'`. Then `The binding unlocks with Tang + TPM` and `The initramfs has Clevis and the network line` pass, and the recap shows `failed=0`.
4. **desk:** Run it again. Expect `changed=0` on both hosts:
   ```
   ansible-playbook playbooks/nbde.yml
   ```

5. **desk:** Check that other hosts can't reach Tang. Expect a timeout or `Connection refused`, not JSON (only junkyard and localhost are allowed):
   ```
   curl -sS -m 5 http://<nuc-ip>:7500/adv
   ```

**Done when:** step 4 shows no changes and step 5 gets no answer.

### 6.2 Test: normal reboot

1. **junkyard:** Reboot:
   ```
   sudo systemctl reboot
   ```
2. **junkyard (console):** Watch, don't type. Expect the passphrase prompt to appear and then go away by itself after a few seconds.
3. **desk:** Check it's up:
   ```
   ssh junkyard true
   ```
4. **junkyard:** Compare the boot time with 6.1 step 1:
   ```
   systemd-analyze
   ```

**Done when:** step 2 needed no typing.

### 6.3 Test: Tang down

**Done 2026-12-14:** Tang stayed down over 10 minutes with the prompt up;
under 5 s after `tangd.socket` started, Clevis unlocked by itself. Clevis
keeps retrying: a nuc that comes up after junkyard needs no trip to the
console.

What happens when nuc is down while junkyard boots (after a power cut, nuc
may come up later than junkyard).

1. **nuc:** Stop Tang:
   ```
   sudo systemctl stop tangd.socket
   ```
2. **junkyard:** Reboot:
   ```
   sudo systemctl reboot
   ```
3. **junkyard (console):** Expect the passphrase prompt to stay. Wait two minutes, don't type.
4. **nuc:** Start Tang:
   ```
   sudo systemctl start tangd.socket
   ```
5. **junkyard (console):** Expect the prompt to go away by itself within about a minute: Clevis keeps retrying. If it's still there after three minutes, type the passphrase, and write down that Clevis doesn't retry here (then a nuc outage means a trip to the console).
6. **desk:** Check it's up:
   ```
   ssh junkyard true
   ```
7. **junkyard:** When it unlocked. Expect `Unlocked` about as long after
   `Link is Up` as Tang was down (minutes, not the usual second):
   ```
   sudo journalctl -b -o short-monotonic | grep -E 'enp2s0: Link is Up|Unlocked'
   ```

**Done when:** you know which way step 5 went, and junkyard is up.

### 6.4 Test: kdump

**Done 2026-12-14:** passed. The crash kernel saved a 1.4 GB vmcore to
`/var/crash` and rebooted by itself, 19 s from crash to the next boot, with
no prompt and no request to Tang. How it opened the encrypted root isn't in
its log (no `systemd-cryptsetup` line). The passphrase prompt that came up
afterwards was the normal boot's (Clevis's stall, Status "Watch for"), not
the crash kernel's.

kdump keeps a second kernel loaded (256 MB reserved, `crashkernel=` from
the installer); on a crash it boots that kernel, which saves the memory of
the crashed one to `/var/crash` and reboots. `/var/crash` is on the
encrypted root, so the crash kernel has to unlock it. kdump-utils (1.0.61)
can, but only with the root's LUKS key handed over when kdump starts, and
on 2026-12-14 none was (`/sys/kernel/config/crash_dm_crypt_keys/count` is
0). Whether the crash kernel then asks for the passphrase, unlocks through
Clevis, or gives up is what this finds out. Have the console in front of
you; outside 04:00 to 06:59.

1. **junkyard:** kdump is armed. Expect `Kdump is operational`:
   ```
   sudo kdumpctl status
   ```
2. **junkyard:** Crash it. It asks to confirm; answer `y`. The SSH session
   dies:
   ```
   sudo kdumpctl test
   ```
3. **junkyard (console):** Watch, don't type for two minutes. One of:
   - the crash kernel saves the dump (lines about `makedumpfile`, `saving
     vmcore`) and reboots by itself, then the normal boot unlocks as usual;
   - a passphrase prompt: wait the two minutes (it may be Clevis's, and go
     away), then type the passphrase. Write down which;
   - it stops with nothing to do: power it off and on.
4. **desk:** Check it's up:
   ```
   ssh junkyard true
   ```
5. **junkyard:** The result kdump recorded. Expect `Kdump is operational`
   and the last test's result (`success` or `fail`):
   ```
   sudo kdumpctl status
   ```
6. **junkyard:** The dump. Expect one folder named by address and time,
   with `vmcore` and `vmcore-dmesg.txt`:
   ```
   sudo ls -la /var/crash/*/
   ```
7. **junkyard:** The crash kernel's own log, if a dump is there. Expect
   the `sysrq: Trigger a crash` line near the end:
   ```
   sudo sh -c 'tail -20 /var/crash/*/vmcore-dmesg.txt'
   ```

**Done when:** you know which way step 3 went. A test dump is only a test:
delete it after (`sudo sh -c 'rm -rf /var/crash/*'`). If it needed the
passphrase or failed, the fix comes next (likely `kdumpctl setup-crypttab`,
which hands the key over at boot; it edits `/etc/crypttab`, so it goes
through the play).

### 6.5 Clevis's curl timeout, and a test

**Done 2026-12-15:** with Tang's packets dropped, the prompt stayed; it
unlocked within seconds of the rule's removal. A plain reboot after that
unlocked as usual.

Added 2026-12-14 after the second slow unlock (Status, "Watch for"):
Clevis's curl now gives up after 5 s (`/etc/lab-clevis-curl/.curlrc`, read
through `CURL_HOME` set in a drop-in for `clevis-luks-askpass.service`, both
copied into the initramfs by `nbde.yml`). The test drops junkyard's packets
to Tang on nuc, so a request is lost the way it was at those boots (no
answer at all, unlike 6.3's stopped socket, which refuses at once). Keep a
terminal open on nuc and have junkyard's console in front of you.

1. **desk:** Dry run. Expect on junkyard: `lab-clevis.conf` (the
   `install_items` line), the curl folder, `.curlrc`, the drop-in folder and
   drop-in, and the systemd reload; nothing on nuc:
   ```
   ansible-playbook playbooks/nbde.yml --check --diff
   ```
2. **desk:** The real run. Expect `Rebuild every initramfs` changed and the
   initramfs check passing:
   ```
   ansible-playbook playbooks/nbde.yml
   ```
3. **nuc:** Drop junkyard's packets to Tang (not saved: gone at nuc's next
   reboot, and removed in step 7):
   ```
   sudo iptables -I INPUT -s <junkyard IP> -p tcp --dport 7500 -j DROP
   ```
4. **junkyard:** Reboot:
   ```
   sudo systemctl reboot
   ```
5. **junkyard (console):** Expect the passphrase prompt to stay. Wait one
   minute, don't type.
6. **nuc:** Note the time:
   ```
   date
   ```
7. **nuc:** Let the packets through again:
   ```
   sudo iptables -D INPUT -s <junkyard IP> -p tcp --dport 7500 -j DROP
   ```
8. **junkyard (console):** Expect the prompt to go away within about 5 s
   (before the fix: up to about 2 minutes).
9. **junkyard:** The tries while Tang was blocked, one about every 5 s
   (`Error communicating`), then `Unlocked` soon after step 6's time:
   ```
   sudo journalctl -b -o short-iso --no-pager | grep -E 'Error communicating|Unlocked'
   ```

**Done when:** step 8 took seconds, not minutes.

## 7. Data drives: install and burn-in

How deep and why: [design: Burn-in](design.md#burn-in).

**Destructive.** `badblocks -w` overwrites the whole drive. Only ever point
it at a `/dev/disk/by-id/ata-TOSHIBA_...` path, never at `/dev/sdX` (those
letters can change between boots) and never at the NVMe.

Run it inside the seller's return window. Total about 4 days: SMART long test
about 1 day, `badblocks` about 2 days (one write pass, one read pass, about
22 h each on 16 TB), SMART long test about 1 day. Both drives run at once.

Below, `<A>` and `<B>` are the two drives' full `/dev/disk/by-id/` paths from
7.1 step 12, and `<a>` and `<b>` their serial numbers.

### 7.1 Install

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

### 7.2 SMART baseline and first long test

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

### 7.3 badblocks (write + read pass)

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

### 7.4 Second long test and comparison

Skipped for `junk-a` and `junk-b`: 7.2 and 7.3 were clean.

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
the drives are ready for LUKS2 (section 8).

## 8. Data drives: LUKS2

Why and how it fits together: [encryption.md](encryption.md) and
[design: Encryption](design.md#encryption). **Destructive** for anything on
the two data drives. Use the `<A>` and `<B>` paths from 7.1 step 12, never
`/dev/sdX`, never the NVMe.

What it makes, per drive:

| | Drive A | Drive B |
|---|---|---|
| GPT partition (one, whole disk) | `junk-a` | `junk-b` |
| Path used below | `/dev/disk/by-partlabel/junk-a` | `/dev/disk/by-partlabel/junk-b` |
| Keyslot 0 | the data-disk passphrase | the same passphrase |
| Keyslot 1 | `/etc/luks-keys/junk.key` | the same keyfile |
| Opened as | `/dev/mapper/junk-a` | `/dev/mapper/junk-b` |

Drive names follow [design: Drive names](design.md#drive-names): arrival
order, never reused, on the tray, and recorded in lab-private
`docs/junkyard-drives.md`.

Until 8.6, a reboot leaves both drives locked. That's harmless: open them
again with 8.4.

### 8.1 Passphrase

1. **Vaultwarden:** Generate a passphrase (6 words or more) and save it as a
   new item, "junkyard data disks (LUKS)".
2. **Paper:** Write it down, kept with the boot disk's.

### 8.2 Partition and format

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

### 8.3 Keyfile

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

### 8.4 Open with the keyfile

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

### 8.5 Label and record

1. **junkyard:** Show each drive's name next to its serial:
   ```
   lsblk -o NAME,SERIAL,PARTLABEL <A> <B>
   ```
2. **junkyard (hardware):** Label each drive's tray with its name (`junk-a`, `junk-b`), next to the serial label.
3. **desk:** Record both drives in lab-private `docs/junkyard-drives.md`: name, serial, SATA port, date added.

**Done when:** both trays carry their names and the record is committed in
lab-private.

### 8.6 crypttab and a reboot test

The play writes one `crypttab` line per drive (`junkyard_data_luks` in
`host_vars/junkyard.yml`; role `junkyard_storage`) and checks the keyfile is there and root-only. It never
creates the keyfile. The reboot proves the drives open by themselves, while
they're still empty.

1. **desk:** Dry run. Expect `changed` only for `Data drives in crypttab` (`junk-a` and `junk-b`):
   ```
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```
2. **desk:** Apply it:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```
3. **junkyard:** Check the file: the boot disk's line (`luks-...`) unchanged, plus `junk-a` and `junk-b`, each with `UUID=...`, `/etc/luks-keys/junk.key` and `luks`:
   ```
   sudo cat /etc/crypttab
   ```
4. **junkyard:** Build a test initramfs to the side. It doesn't touch `/boot`; it shows what the next real one will contain:
   ```
   sudo dracut /var/tmp/initramfs-test.img
   ```
5. **junkyard:** Check the keyfile isn't in it (the initramfs is unencrypted). No output expected:
   ```
   sudo lsinitrd /var/tmp/initramfs-test.img | grep luks-keys
   ```
6. **junkyard:** Check its `crypttab` has only the boot disk's line, no `junk-a` or `junk-b`:
   ```
   sudo lsinitrd -f etc/crypttab /var/tmp/initramfs-test.img
   ```
7. **junkyard:** Delete the test image:
   ```
   sudo rm /var/tmp/initramfs-test.img
   ```
8. **junkyard:** Reboot:
   ```
   sudo systemctl reboot
   ```
9. **junkyard (console):** Watch, don't type. The boot disk unlocks by itself as usual (6.2), and nothing asks for the data drives.
10. **desk:** Log in:
    ```
    ssh junkyard
    ```
11. **junkyard:** Check both drives opened: a `crypt` device `junk-a` and `junk-b`, one under each partition:
    ```
    lsblk -o NAME,TYPE,PARTLABEL /dev/disk/by-partlabel/junk-a /dev/disk/by-partlabel/junk-b
    ```
12. **junkyard:** Check nothing failed. Expect `0 loaded units listed`:
    ```
    systemctl --failed
    ```

**Done when:** after the reboot both drives are open without any typing, and
the keyfile isn't in the initramfs.

## 9. The pool

Made by hand on the two LUKS2 devices from section 8, never on the raw
drives: ZFS must only ever see `/dev/mapper/junk-a` and `/dev/mapper/junk-b`.
The options and why: [design: Pool](design.md#pool).

The pool records the hostid (`junkyard_hostid` in the play): a different one
on import means `zpool import -f`. 9.1 step 2 checks it.

### 9.1 Create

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

### 9.2 Check

1. **junkyard:** Pool health: `state: ONLINE`, and `junk`, `mirror-0`, `junk-a`, `junk-b` all `ONLINE` with `0 0 0` errors:
   ```
   zpool status junk
   ```
2. **junkyard:** Pool properties. Expect `ashift 12` and `autoexpand on`:
   ```
   zpool get ashift,autoexpand junk
   ```
3. **junkyard:** Root dataset properties. Expect the values from [design: Pool](design.md#pool) and `utf8only on`. `SOURCE` is `local` for the ones set in step 6; `normalization` and `utf8only` show `-` (fixed at creation), `mountpoint` shows `default`:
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

### 9.3 Release at shutdown, and a reboot test

ZFS has to let go of the drives before LUKS can close them at shutdown, or
the shutdown hangs until the watchdog resets the box. The play installs
`zfs-dracut` for that. Why: [design: Pool](design.md#pool).

1. **junkyard:** Note the boot time now (the `initrd` figure):
   ```
   systemd-analyze
   ```
2. **desk:** Dry run. If this part isn't in place yet, expect `changed` for `zfs-dracut, the same version as zfs`, `Drop-in folders for the import services` and `Skip the pool import inside the initramfs` (two each) and `Reload systemd after the drop-ins`, and nothing else:
   ```
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```
3. **desk:** Apply it. Expect `Rebuild every initramfs` changed (if step 2 showed changes), then `The initramfs releases the pool, has Clevis, and no keyfile` ok:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```
4. **desk:** Run it again. Expect `changed=0`:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```
5. **junkyard:** Reboot:
   ```
   sudo systemctl reboot
   ```
6. **junkyard (console):** Watch the shutdown. It should finish within seconds, with no repeating `Disassembling device-mapper devices` lines. Then the boot disk unlocks by itself as usual. If the lines repeat again, let the watchdog reset it, and don't reboot again until it's looked at.
7. **desk:** Log in:
   ```
   ssh junkyard
   ```
8. **junkyard:** Check the pool came back, `ONLINE` with both drives:
   ```
   zpool status junk
   ```
9. **junkyard:** Check the order: the two `junk-a` and `junk-b` unlock lines (`systemd-cryptsetup`), then the import. Inside the initramfs the import shows as skipped (`ConditionPathExists=!/etc/initrd-release`), if it shows there at all:
    ```
    journalctl -b -o short-monotonic -u 'systemd-cryptsetup@junk*' -u zfs-import-cache.service
    ```
10. **junkyard:** Compare the boot time with step 1. The `initrd` figure should be about the same:
    ```
    systemd-analyze
    ```
11. **junkyard:** Check nothing failed. Expect `0 loaded units listed`:
    ```
    systemctl --failed
    ```

**Done when:** a reboot takes seconds to shut down, the pool is `ONLINE`
afterwards, and the boot time hasn't grown.

## 10. Datasets

Made by the play (role `junkyard_datasets`) from the list in
[design: Datasets](design.md#datasets), which also says what the play sets
on each. `junk/tdarr` isn't in it yet. This only makes empty datasets: no
data moves and nothing is exported.

### 10.1 Create

The play refuses to run from 04:00 to 05:59.

1. **desk:** Dry run:
   ```
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```
   On the first run, expect changes only in the dataset tasks: `Pool root
   properties`, `Datasets` (13 entries), `SELinux label for the pool's
   files`, and the top folders (shown as created: the datasets don't exist
   yet in a dry run, and nothing is written). `Every dataset is mounted` and `Apply the label`
   are skipped in a dry run. If anything else shows a change, **stop**.
2. **desk:** The real run:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```

### 10.2 Check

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
   `junk/emulation` in the `Filesystem` column:
   ```
   df -h /junk/emulation
   ```
4. **junkyard:** Write a test file as yourself (no `sudo`):
   ```
   touch /junk/emulation/write-test
   ```
5. **junkyard:** Check its owner and label. Expect `richard richard` and
   `public_content_rw_t` (a new file takes the folder's label):
   ```
   ls -lZ /junk/emulation/write-test
   ```
6. **junkyard:** Remove it:
   ```
   rm /junk/emulation/write-test
   ```

### 10.3 Reboot test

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
owners from 10.2.

## 11. Snapshots

sanoid takes and prunes the snapshots, installed and configured by the play
(role `junkyard_sanoid`). Which dataset gets which template,
and why: [design: Snapshots](design.md#snapshots). In short: `standard`
(24 hourly, 7 daily, 4 weekly) on emulation (then games), storage and syncthing; `backups`
(7 daily, 4 weekly) on the six under `backups/` (the five Borg repos and
homeassistant, which was `junk/homeassistant` until 2026-12-14); none on
the rest.

### 11.1 Deploy

The play refuses to run from 04:00 to 05:59.

1. **desk:** Dry run:
   ```
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```
   Expect changes only in the sanoid tasks: `sanoid's Perl modules` (two
   packages), `sanoid source, pinned to one commit`, `sanoid config folder`,
   `sanoid.conf` (shown in full in the diff: nine datasets, two templates),
   `sanoid units`, and `sanoid timer enabled and started` (an ignored error:
   the units don't exist yet in a dry run). `sanoid and its built-in
   defaults` is skipped in a dry run. If anything else shows a change,
   **stop**.
2. **desk:** The real run:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```

### 11.2 First snapshots

1. **junkyard:** The timer is scheduled. Expect a `NEXT` time within 15
   minutes:
   ```
   systemctl list-timers sanoid.timer
   ```
2. **junkyard:** Run it now instead of waiting:
   ```
   sudo systemctl start sanoid.service
   ```
3. **junkyard:** What it did. Expect `taking snapshot` lines for the nine
   datasets and no errors:
   ```
   journalctl -u sanoid.service -b --no-pager
   ```
4. **junkyard:** The snapshots. Expect `_hourly`, `_daily` and `_weekly` on
   games (now emulation), storage and syncthing; `_daily` and `_weekly` on homeassistant
   (then `junk/homeassistant`) and each `backups/<host>`; none on media, bittorrent, kiwix or `backups`
   itself. `USED` is `0B`: nothing has changed since they were taken. Names
   are in UTC, `CREATION` in local time:
   ```
   zfs list -t snapshot -o name,used,creation -r junk
   ```
5. **junkyard:** Count them. Expect `21` (3 x 3 + 6 x 2):
   ```
   zfs list -H -t snapshot -o name -r junk | wc -l
   ```

### 11.3 Practice a restore

A file comes back by copying it out of the dataset's hidden, read-only
`.zfs/snapshot/` folder. This uses a snapshot made by hand, which sanoid
never prunes.

1. **junkyard:** Make a test file (no `sudo`):
   ```
   echo practice > /junk/storage/restore-test
   ```
2. **junkyard:** Snapshot the dataset by hand:
   ```
   sudo zfs snapshot junk/storage@restore-test
   ```
3. **junkyard:** Delete the file:
   ```
   rm /junk/storage/restore-test
   ```
4. **junkyard:** Look inside the snapshot. Expect `restore-test`:
   ```
   ls /junk/storage/.zfs/snapshot/restore-test/
   ```
5. **junkyard:** Copy it back:
   ```
   cp /junk/storage/.zfs/snapshot/restore-test/restore-test /junk/storage/
   ```
6. **junkyard:** Check it. Expect `practice`:
   ```
   cat /junk/storage/restore-test
   ```
7. **junkyard:** Destroy the hand-made snapshot:
   ```
   sudo zfs destroy junk/storage@restore-test
   ```
8. **junkyard:** Remove the test file:
   ```
   rm /junk/storage/restore-test
   ```

### 11.4 A day later: pruning

1. **junkyard:** Count the hourly snapshots on one dataset. Expect `24`:
   sanoid took a 25th and deleted the oldest:
   ```
   zfs list -H -t snapshot -o name junk/storage | grep -c _hourly
   ```
2. **junkyard:** Check nothing failed. Expect `0 loaded units listed`:
   ```
   systemctl --failed
   ```

**Done when:** the first run made 21 snapshots, the practice file came back,
and a day later each `standard` dataset holds 24 hourly snapshots with no
failure alert.

## 12. NFS exports

The server side only: junkyard starts offering the datasets. No host mounts
anything until section 16 moves its data. The play (role
`junkyard_nfs`) installs `nfs-utils`, turns NFSv3 off, writes the exports from
each dataset's `nfs:` list, and opens 2049/tcp to those hosts only. Why it's
built this way, and what it does and doesn't protect against:
[design: File sharing](design.md#file-sharing).

| Dataset | Exported to |
|---|---|
| `junk/media` | techtop, deck |
| `junk/bittorrent` | techtop |
| `junk/emulation` | desk |
| `junk/kiwix` | nuc |
| `junk/syncthing` | nuc |
| `junk/backups/homeassistant` | HA |

### 12.1 Deploy

The play refuses to run from 04:00 to 05:59.

1. **desk:** Dry run:
   ```
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```
   Expect changes only in the NFS tasks: `NFS server package`, `nfs.conf
   drop-in folder`, `NFS server settings (v4 only)`, `rpcbind and statd
   masked` (ignored errors: not installed yet in a dry run), `Exports` (the
   whole file in the diff: six datasets), `NFS server enabled and started`
   (an ignored error), `Firewall, NFS from its clients only` (five hosts),
   and the two handlers (`Restart nfs-server`, `Re-export`). `SELinux lets
   nfsd export files read-write` shows no change: it's already on. If
   anything else shows a change, **stop**.
2. **desk:** The real run:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```

### 12.2 Check on junkyard

1. **junkyard:** The exports. Expect six lines, one per dataset in the
   table, each with its hosts' addresses and `all_squash`:
   ```
   sudo exportfs -v
   ```
2. **junkyard:** The NFS versions on offer. Expect `-3 +4 +4.1 +4.2`:
   ```
   sudo cat /proc/fs/nfsd/versions
   ```
3. **junkyard:** The v3 helpers are off. Expect `masked` three times:
   ```
   systemctl is-enabled rpc-statd.service rpcbind.service rpcbind.socket
   ```
4. **junkyard:** Listening on 2049 and not on 111. Expect a line with `:2049`
   and none with `:111`:
   ```
   sudo ss -tlnp | grep -E ':(2049|111) '
   ```
5. **junkyard:** The firewall. Expect five `port="2049"` rules, one per
   client address:
   ```
   sudo firewall-cmd --list-rich-rules
   ```

### 12.3 Test from desk

desk is on `junk/emulation`'s list and not on `junk/media`'s. desk already has
`nfs-utils` (the client tools).

1. **desk:** Make a temporary mount point:
   ```
   sudo mkdir /mnt/junk-test
   ```
2. **desk:** Mount `junk/emulation`:
   ```
   sudo mount -t nfs4 <junkyard-ip>:/junk/emulation /mnt/junk-test
   ```
3. **desk:** Check the mount. Expect `nfs4` and `vers=4.2`, `sec=sys` in the
   options:
   ```
   findmnt /mnt/junk-test
   ```
4. **desk:** Write a file as yourself:
   ```
   touch /mnt/junk-test/nfs-test
   ```
5. **desk:** Write a file as root:
   ```
   sudo touch /mnt/junk-test/nfs-root-test
   ```
6. **junkyard:** Both belong to 1000, root's too (`all_squash`). Expect
   `1000 1000` on both lines:
   ```
   ls -ln /junk/emulation/
   ```
7. **desk:** Remove the test files:
   ```
   rm /mnt/junk-test/nfs-test /mnt/junk-test/nfs-root-test
   ```
8. **desk:** Unmount:
   ```
   sudo umount /mnt/junk-test
   ```
9. **desk:** Try a dataset desk isn't on the list for. Expect `access denied
   by server` (and no mount):
   ```
   sudo mount -t nfs4 <junkyard-ip>:/junk/media /mnt/junk-test
   ```
10. **desk:** Remove the mount point:
    ```
    sudo rmdir /mnt/junk-test
    ```

**Done when:** 12.2 matches, desk could write to `junk/emulation` with every file
landing as 1000, and `junk/media` refused desk.

## 13. NFS over TLS

Every NFS client except HA proves who it is with a certificate, and junkyard
proves itself to them; the traffic is encrypted. Two plays:

- `nfs-tls.yml` makes the CA on desk (`~/.local/share/lab-ca/nfs/`), a key
  on each host (it never leaves the host), a certificate for each signed on
  desk, the `tlshd` config, and a weekly expiry alert. junkyard is the
  server end; desk, deck, nuc and techtop the client end.
- `junkyard.yml` (role `junkyard_nfs`) adds `xprtsec=mtls` to every export except HA's.

Why it's built this way: [design: File sharing](design.md#file-sharing).
Clients mount junkyard by name (`junkyard.<domain>`), not by address: that
name is what each client checks junkyard's certificate against.

### 13.1 Before the play

1. **deck:** `tlshd` from the AUR. When paru shows the PKGBUILD, check its
   source is `github.com/oracle/ktls-utils`:
   ```
   paru -S ktls-utils
   ```
2. **desk:** The Ansible collection that makes and signs certificates
   (`community.crypto`, pinned in `requirements.yml`):
   ```
   ansible-galaxy collection install -r requirements.yml
   ```

### 13.2 Deploy

The plays refuse to run from 04:00 to 05:59.

1. **desk:** Dry run:
   ```
   ansible-playbook playbooks/nfs-tls.yml --check --diff
   ```
   Expect, in the CA play: `CA folder` and `CA private key` changed, the
   request and certificate skipped (no key yet in a dry run). On each of the
   five hosts: `ktls-utils and openssl` (not on deck), `tlshd folder`,
   `Host private key`, `tlshd config` (two files), `tlshd enabled and
   started` (an ignored error where it isn't installed yet), and the expiry
   tasks. Signing and copying certificates are skipped in this first dry
   run. If it stops at `Refuse to continue without tlshd on deck`, go back
   to 13.1 step 1.
2. **desk:** The real run:
   ```
   ansible-playbook playbooks/nfs-tls.yml
   ```
3. **desk:** Run it again. Expect no changes (`changed=0` for every host):
   ```
   ansible-playbook playbooks/nfs-tls.yml
   ```
4. **desk:** Dry run of junkyard's exports. Expect a change only in
   `Exports`, adding `,xprtsec=mtls` to every client except HA's address,
   plus the `Re-export` handler:
   ```
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```
5. **desk:** The real run:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```

### 13.3 Check

1. **desk:** The CA. Expect `subject=CN=lab NFS CA` and an end date about
   ten years out:
   ```
   openssl x509 -in ~/.local/share/lab-ca/nfs/ca.crt -noout -subject -enddate
   ```
2. **desk:** Its key is yours only. Expect `-rw-------` on `ca.key`:
   ```
   ls -l ~/.local/share/lab-ca/nfs/
   ```
3. **junkyard:** Its certificate was signed by the CA. Expect `OK`:
   ```
   openssl verify -CAfile /etc/pki/tls/certs/lab-nfs-ca.crt /etc/pki/tls/certs/lab-nfs.crt
   ```
4. **junkyard:** Its names and purpose. Expect `junkyard.<domain>`,
   `junkyard` and its address, and `TLS Web Server Authentication`:
   ```
   openssl x509 -in /etc/pki/tls/certs/lab-nfs.crt -noout -ext subjectAltName,extendedKeyUsage
   ```
5. **junkyard:** The exports. Expect `xprtsec=mtls` on every client except
   HA's:
   ```
   sudo exportfs -v
   ```
6. **desk:** `tlshd` runs on every host. Expect `active` five times:
   ```
   systemctl is-active tlshd; for h in junkyard deck nuc techtop; do ssh $h systemctl is-active tlshd; done
   ```
7. **desk:** The expiry timer is scheduled. Expect a `NEXT` on a Monday:
   ```
   systemctl list-timers nfs-tls-expiry.timer
   ```

### 13.4 Test from desk

1. **desk:** Make a temporary mount point:
   ```
   sudo mkdir /mnt/junk-test
   ```
2. **desk:** Mount `junk/emulation` over TLS with desk's certificate:
   ```
   sudo mount -t nfs4 -o xprtsec=mtls junkyard.<domain>:/junk/emulation /mnt/junk-test
   ```
3. **desk:** Check the mount. Expect `xprtsec=mtls` in the options:
   ```
   findmnt /mnt/junk-test
   ```
4. **desk:** Write a test file:
   ```
   touch /mnt/junk-test/tls-test
   ```
5. **junkyard:** Expect `tls-test` owned by `1000 1000`:
   ```
   ls -ln /junk/emulation/
   ```
6. **desk:** Remove it:
   ```
   rm /mnt/junk-test/tls-test
   ```
7. **desk:** Unmount:
   ```
   sudo umount /mnt/junk-test
   ```
8. **desk:** Mount without TLS, as a machine with only desk's address would.
   Expect it to **fail** with `mount.nfs4: Operation not permitted`. If it
   mounts, **stop**, unmount, and check 13.3 step 5:
   ```
   sudo mount -t nfs4 junkyard.<domain>:/junk/emulation /mnt/junk-test
   ```
9. **desk:** Mount with TLS but no client certificate (`xprtsec=tls`: the
   client checks junkyard, but doesn't prove itself). Expect the same
   `Operation not permitted`:
   ```
   sudo mount -t nfs4 -o xprtsec=tls junkyard.<domain>:/junk/emulation /mnt/junk-test
   ```
10. **desk:** Remove the mount point:
    ```
    sudo rmdir /mnt/junk-test
    ```
11. **junkyard:** `tlshd` has no errors. Expect only `Started`/`Stopped`
    lines and `Built from ktls-utils ...`, with no handshake lines. The
    play sets `loglevel=0`, so successful and refused handshakes aren't
    logged at all, and step 8's plain mount never reaches `tlshd` (nfsd
    refuses it first). To watch handshakes while debugging, set `loglevel`
    higher in `/etc/tlshd.conf` by hand and restart `tlshd`; the next
    `ansible-playbook playbooks/nfs-tls.yml` puts it back.
    ```
    journalctl -u tlshd -b --no-pager
    ```
12. **junkyard:** No SELinux denials for `tlshd`. Expect `<no matches>`:
    ```
    sudo ausearch -m avc -ts today -c tlshd
    ```

**Done when:** desk mounts and writes with `xprtsec=mtls`, both mounts
without a client certificate are refused, and `tlshd` runs on all five hosts
with no denials.

## 14. Scrub and alerts

junkyard starts telling you when the pool or a drive goes wrong, through
Pushover ("Junkyard Dawg"). The play's role `junkyard_monitoring` sets up:

- **Scrub:** OpenZFS's `zfs-scrub-monthly@junk.timer`, the 1st of the month
  at 00:00 (plus up to an hour). ZFS reads and checks every stored block and
  repairs bad ones from the other drive.
- **ZED** (ZFS Event Daemon, already running): its `zed.rc` now sends its
  notices through `junkyard-zed-notify` to Pushover.
- **smartd** (already running): `smartd.conf` names the drives by port,
  schedules self-tests, and runs `junkyard-smartd-notify` on a problem. smartd
  is confined by SELinux and may not use the network, so that script leaves
  the alert in `/var/lib/smartmontools/alerts/`, and a systemd path unit
  sends it.
- **Hourly health check** (`junkyard-health.timer`): sanoid's snapshots are
  recent, the drives' temperature notice, each Borg repo written recently
  (section 15), and the pool's fill (a notice at 70%, priority 1 at 80%).
- **Boot check:** now also checks `junk` is imported and `ONLINE`.
- **Watching the watchers:** if ZED, smartd, the sender or the health check
  fails, `junkyard-alert@` says so.

| Event | From | Priority |
|---|---|---|
| A drive faulted, degraded or removed; a read or checksum error | ZED | 1 |
| A scrub found problems | ZED | 1 |
| A scrub finished clean | ZED | -1 (quiet) |
| A resilver finished on a healthy pool | ZED | 0 |
| SMART health failing, pending, reallocated or uncorrectable sectors up, a self-test failed | smartd | 1 |
| A drive at 50 °C or more | smartd | 1 |
| A drive at 45 °C or more | health check | 0 |
| The pool 70% full / 80% full | health check | 0 / 1 |
| Snapshots late / missing | health check | 0 / 1 |
| The pool isn't imported or `ONLINE` at boot | boot check | 1 |

Self-tests: short every Sunday at 02:00; long (about a day each on 16 TB)
on the 15th for the drive on port 5 and the 16th for port 6, at 03:00. Why
all of it: [design: Alerts and checks](design.md#alerts-and-checks).

### 14.1 Deploy

The play refuses to run from 04:00 to 05:59.

1. **desk:** Dry run:
   ```
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```
   Expect changes in `junkyard_monitoring` (the scrub timer, the scripts,
   the drop-ins, `zed.rc`, the spool folders, `smartd` options and
   `smartd.conf`, the units), `Boot check script` and `Alert and watcher
   units` (the boot check's pool test), and the `Restart ZED` and `Restart
   smartd` handlers. `Watchers enabled and started` may show an ignored
   error for the units that don't exist yet. If it stops at `Refuse to
   continue with a missing drive path`, a drive's port differs from
   `junkyard_smart_data_drives` in `host_vars/junkyard.yml`.
2. **desk:** The real run:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```
3. **desk:** Run it again. Expect `changed=0`:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```

### 14.2 Check

1. **junkyard:** The watchers run. Expect `active` three times:
   ```
   systemctl is-active zfs-zed smartd junkyard-smart-alert.path
   ```
2. **junkyard:** The timers. Expect the scrub's `NEXT` on the 1st of next
   month and the health check's within the hour:
   ```
   systemctl list-timers zfs-scrub-monthly@junk.timer junkyard-health.timer
   ```
3. **junkyard:** smartd's test schedule. It prints a long report: first how
   it opened each drive (with model and serial), then the next tests, then
   totals for the next 90 days. Expect, in the `Next scheduled self tests`
   part, both data drives with a type `S` test on Sundays at 02:xx and a
   type `L` test at 03:xx, port 5 on the 15th and port 6 on the 16th. The
   minutes aren't 00: smartd checks every 30 minutes, and a test starts at
   the first check inside its hour. In `Totals`, expect the NVMe drive with
   0 of every type:
   ```
   sudo smartd -q showtests
   ```
4. **junkyard:** The spool has smartd's SELinux type. Expect
   `fsdaemon_var_lib_t`:
   ```
   sudo ls -Zd /var/lib/smartmontools/alerts
   ```

### 14.3 Test every alert path

Each step should end with a Pushover from Junkyard Dawg. A quiet one
(priority -1) makes no sound: look in the app.

1. **junkyard:** A scrub. The pool is nearly empty, so it takes seconds;
   `-w` waits for it. Expect a quiet Pushover, `ZFS scrub_finish event for
   junk`, with `scrub repaired 0B ... with 0 errors`:
   ```
   sudo zpool scrub -w junk
   ```
2. **junkyard:** A device fault, on a throwaway pool made of two files, so
   `junk` is never touched. Make the files:
   ```
   sudo truncate -s 256M /var/tmp/zedtest-a /var/tmp/zedtest-b
   ```
3. **junkyard:** Make the pool (`cachefile=none`: never imported at boot;
   `-m none`: nothing mounted):
   ```
   sudo zpool create -o cachefile=none -m none zedtest mirror /var/tmp/zedtest-a /var/tmp/zedtest-b
   ```
4. **junkyard:** Fault one side (`-f` marks it `FAULTED`, as a dying drive
   would be). Expect a priority 1 Pushover within seconds, `ZFS device fault
   for pool zedtest`:
   ```
   sudo zpool offline -f zedtest /var/tmp/zedtest-a
   ```
5. **junkyard:** Remove the test pool:
   ```
   sudo zpool destroy zedtest
   ```
6. **junkyard:** Remove its files:
   ```
   sudo rm /var/tmp/zedtest-a /var/tmp/zedtest-b
   ```
7. **desk:** smartd's path, and the temperature notice, with two temporary
   settings: smartd sends a test alert per drive when it starts, and the
   notice limit drops to 25 °C. Expect `smartd.conf` and the health script
   changed, then `Restart smartd`:
   ```
   ansible-playbook playbooks/junkyard.yml --tags monitoring -e junkyard_smart_test=true -e junkyard_temp_notice=25
   ```
   Expect three priority 0 Pushovers, `SMART EmailTest on` `junk-a`,
   `junk-b` and `the boot SSD`. They prove the whole chain: smartd, its
   hook inside SELinux, the spool, the sender.
8. **junkyard:** The spool emptied. Expect no output:
   ```
   sudo ls /var/lib/smartmontools/alerts
   ```
9. **junkyard:** The health check, with the 25 °C limit. Expect two priority
   0 Pushovers, `junk-a at <n> °C` and `junk-b at <n> °C` (none for a drive
   that's asleep):
   ```
   sudo systemctl start junkyard-health.service
   ```
10. **desk:** Back to the real settings. Expect `smartd.conf` and the health
    script changed again, `Restart smartd`, and no test alerts:
    ```
    ansible-playbook playbooks/junkyard.yml --tags monitoring
    ```
11. **junkyard:** The boot check, run by hand (it also runs at every boot).
    Expect `status=0/SUCCESS` and no Pushover:
    ```
    sudo systemctl start junkyard-boot-check.service && systemctl status junkyard-boot-check.service --no-pager
    ```
12. **junkyard:** No SELinux denials for smartd's domain. Expect
    `<no matches>`:
    ```
    sudo ausearch -m avc -ts today -se fsdaemon_t
    ```
13. **junkyard:** Nothing failed. Expect `0 loaded units listed`:
    ```
    systemctl --failed
    ```

The two temperature notices from step 9 are cleared by the next hourly run
(the drives are under 42 °C). If a step's Pushover never comes, check
`journalctl -u zfs-zed -b` (ZED), `journalctl -u smartd -u
junkyard-smart-alert -b` (smartd), or `journalctl -u junkyard-health -b`.

**Done when:** every step's Pushover arrived at the right priority, the
spool is empty, no denials, and `changed=0` on a normal run.

## 15. Borg target

The hosts' Borg repos move from landfill to junkyard, history and all, and
the hosts back up to junkyard over SSH instead of to landfill over CIFS.

- **One account per host** on junkyard, `borg-<host>` (fixed uid/gid 850 to
  854, `junkyard_borg_users` in `host_vars/junkyard.yml`). It owns only
  `/junk/backups/<host>` (mode 0700), so even a mistake in a key's
  restriction can't reach another host's repo.
- **One key per host,** made on the host by `borg.yml` (root's
  `/root/.ssh/borg-junkyard`; the private half never leaves it). Its public
  half goes into a root-owned file on junkyard,
  `/etc/ssh/lab-borg-keys/borg-<host>`, with
  `command="borg serve --restrict-to-repository /junk/backups/<host>/borg",restrict`:
  that key can run nothing else. sshd reads only that file for these
  accounts (`10-lab-borg.conf`).
- **junkyard's host key** goes into the host's own known_hosts file for
  Borg, read over Ansible's connection (no `ssh-keyscan`).
- **A refquota on each `backups/<host>`** (pi4 25G, nuc 50G, deck 150G,
  techtop 200G, desk 500G), so one runaway host can't fill the pool.
  Today's repos are 0.2 to 48 GB.
- **Snapshots** of each `backups/<host>` (template `backups`, since section
  11): a host that wrecks its live repo can't touch yesterday's snapshot.
- **The hourly health check** alerts (priority 1) if a repo on junkyard
  hasn't been written for 36 hours (deck: 8 days). A host whose timer
  stopped sends nothing itself.
- The backup scripts, schedule, prune rules and alerts don't change. Only
  where the repo is.

pi4 goes first, alone (15.3). The other four follow once pi4's nightly
backup has worked and section 16's bulk copy, which reads from landfill's
disks too, has finished (15.4). Each host's copy and switch happen in one sitting:
a backup to landfill between the copy and the switch would leave two
different repos with the same ID. landfill's copies stay as they are, as
the fallback, until landfill is emptied (section 16). Why all of it:
[design: Borg](design.md#borg).

### 15.1 Deploy junkyard's side

The play refuses to run from 04:00 to 05:59.

1. **desk:** Dry run:
   ```
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```
   Expect changes:
   - `sshd hardening drop-in` (`AllowUsers richard borg-*`);
   - `Datasets` (the refquotas) and `Owner and mode of each dataset's top
     folder` (the five `backups/<host>`);
   - in `junkyard_borg`: the two packages, the groups, the accounts, the
     keys folder and `10-lab-borg.conf`;
   - `Health check script` (the Borg check);
   - the `Reload sshd` handler.
2. **desk:** The real run:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```
3. **desk:** Run it again. Expect `changed=0`:
   ```
   ansible-playbook playbooks/junkyard.yml
   ```

### 15.2 Check

1. **junkyard:** pi4's account. Expect uid and gid 851, home
   `/` (until 2026-12-14 it was `/junk/backups/pi4`: 15.5),
   shell `/bin/bash`:
   ```
   getent passwd borg-pi4
   ```
2. **junkyard:** Its folder. Expect owner `borg-pi4`, mode `drwx------`:
   ```
   sudo ls -ld /junk/backups/pi4
   ```
3. **junkyard:** The refquotas. Expect 25G, 50G, 150G, 200G and 500G, and
   `none` on `junk/backups` itself:
   ```
   zfs get -r -o name,value refquota junk/backups
   ```
4. **junkyard:** sshd's settings for a Borg account. Expect
   `/etc/ssh/lab-borg-keys/%u`, `permittty no` and `disableforwarding yes`:
   ```
   sudo sshd -T -C user=borg-pi4,host=x,addr=192.0.2.1 | grep -iE '^(authorizedkeysfile|permittty|disableforwarding)'
   ```
5. **junkyard:** The same for richard, unchanged. Expect
   `.ssh/authorized_keys`, `permittty yes` and `disableforwarding no`:
   ```
   sudo sshd -T -C user=richard,host=x,addr=192.0.2.1 | grep -iE '^(authorizedkeysfile|permittty|disableforwarding)'
   ```

### 15.3 Move pi4

Do all of 15.3 in one sitting, outside 04:00 to 05:59, and not Thursday
07:00 to 09:30 (the weekly checks). `<NAS account>` is the Synology account
the hosts mount the shares with; `<landfill IP>` and `<junkyard IP>` are in
lab-private (`private_ips`).

1. **pi4:** Borg isn't running. Expect `inactive` twice:
   ```
   systemctl is-active borg-backup.service borg-check.service
   ```
2. **junkyard:** Mount landfill's `backups` share, read-only, on `/mnt`.
   It asks for the NAS account's password:
   ```
   sudo mount -t cifs -o ro,vers=3,username=<NAS account> //<landfill IP>/backups /mnt
   ```
3. **junkyard:** pi4's repo is there. Expect `config`, `data`, `hints.<n>`,
   `index.<n>`, `integrity.<n>`, `nonce` and `README`, with the last
   backup's date on `integrity.<n>`:
   ```
   ls -l /mnt/pi4/borg
   ```
4. **junkyard:** Copy it. `-rt` copies the files and their times only: not
   landfill's owners, modes or SELinux labels, which are fixed next:
   ```
   sudo rsync -rt --info=progress2 /mnt/pi4/borg /junk/backups/pi4/
   ```
5. **junkyard:** Give it to pi4's account:
   ```
   sudo chown -R borg-pi4:borg-pi4 /junk/backups/pi4/borg
   ```
6. **junkyard:** Only that account may read it:
   ```
   sudo chmod -R go-rwx /junk/backups/pi4/borg
   ```
7. **junkyard:** The SELinux label. New files take the folder's label, so
   expect no output:
   ```
   sudo restorecon -R -v /junk/backups/pi4
   ```
8. **junkyard:** The copy matches. Expect no output:
   ```
   sudo diff -rq /mnt/pi4/borg /junk/backups/pi4/borg
   ```
9. **desk:** Dry run of the switch:
   ```
   ansible-playbook playbooks/borg.yml --limit pi4 --check --diff
   ```
   Expect changes: root's `.ssh` folder (if new), `SSH key for junkyard`,
   `Trust junkyard's host key`, both scripts (`LAB_BORG_REPO`,
   `LAB_BORG_RELOCATED_OK`) and both wrappers (the junkyard repo in place
   of the mount check). `This host's key on junkyard` is skipped: in a dry
   run the key doesn't exist yet.
10. **desk:** The real run:
    ```
    ansible-playbook playbooks/borg.yml --limit pi4
    ```
11. **desk:** Run it again. Expect `changed=0`:
    ```
    ansible-playbook playbooks/borg.yml --limit pi4
    ```
12. **pi4:** The first backup to junkyard, by hand. `LAB_BORG_RELOCATED_OK=yes`
    lets Borg accept the repo's new place once, and remember it. It stops
    and restarts pi4's labeled containers, like the nightly run. Expect
    `0` at the end:
    ```
    sudo LAB_BORG_RELOCATED_OK=yes /usr/local/bin/borg-backup.sh; echo $?
    ```
13. **pi4:** The log. Expect a warning that the repo was previously at
    `/mnt/backups/borg`, the archive's stats, and `Backup complete`:
    ```
    journalctl -t borg-backup --since -15min --no-pager
    ```
14. **junkyard:** The repo was written. Expect an `integrity.<n>` with a
    higher `<n>` than step 3's, dated now:
    ```
    sudo ls -l /junk/backups/pi4/borg
    ```
15. **pi4:** Reading it back works: decrypts and lists the last three
    archives, newest dated today:
    ```
    sudo bash -c 'BORG_KEY_FILE=/root/.config/borg/keys/pi4-borg.key BORG_PASSCOMMAND="cat /root/.borg-passphrase" BORG_RSH="ssh -i /root/.ssh/borg-junkyard -o IdentitiesOnly=yes -o UserKnownHostsFile=/root/.ssh/borg-junkyard.known_hosts" borg list --last 3 ssh://borg-pi4@<junkyard IP>/junk/backups/pi4/borg'
    ```
16. **pi4:** The key reaches nothing else. Expect an error that the path
    isn't allowed (`PathNotAllowed`), not a repo:
    ```
    sudo bash -c 'BORG_RSH="ssh -i /root/.ssh/borg-junkyard -o IdentitiesOnly=yes -o UserKnownHostsFile=/root/.ssh/borg-junkyard.known_hosts" borg info ssh://borg-pi4@<junkyard IP>/junk/backups/techtop/borg'
    ```
17. **pi4:** And it can't run a command. Expect no file list; the forced
    `borg serve` ends at once (input is empty):
    ```
    sudo ssh -i /root/.ssh/borg-junkyard -o IdentitiesOnly=yes -o UserKnownHostsFile=/root/.ssh/borg-junkyard.known_hosts borg-pi4@<junkyard IP> ls / </dev/null
    ```
18. **junkyard:** Unmount landfill:
    ```
    sudo umount /mnt
    ```

The next morning:

19. **pi4:** The 04:00 backup ran on its own. Expect `Backup complete`, and
    no relocation warning this time:
    ```
    journalctl -t borg-backup --since today --no-pager
    ```
20. **junkyard:** Last night's snapshot exists (sanoid's daily). Expect a
    `junk/backups/pi4@autosnap_<date>_daily`:
    ```
    zfs list -H -t snapshot -o name junk/backups/pi4
    ```

No Pushover from either night means it worked: Borg alerts only on
problems, and junkyard's health check only on a repo left unwritten for 36
hours. On the next Thursday, `journalctl -t borg-check --since today` on
pi4 should end in `borg check completed successfully`.

### 15.4 Move the rest

After 15.3's next-morning steps, and after section 16's bulk copy from
landfill has finished (both copies would read from landfill's disks at
once). nuc, deck, desk and techtop move together, in one sitting, with
15.3's time limits. Copying all four is about 80 GB. deck must be docked,
as always for Borg.

landfill's `Storage` share can still be on `/mnt` for section 16's copy,
so landfill's `backups` share goes on its own mount point here,
`/run/landfill` (gone at the next reboot). `<NAS account>`, `<landfill IP>`
and `<junkyard IP>` are as in 15.3.

1. **junkyard:** The mount point:
   ```
   sudo mkdir -p /run/landfill
   ```
2. **junkyard:** Mount landfill's `backups` share, read-only. It asks for
   the NAS account's password:
   ```
   sudo mount -t cifs -o ro,vers=3,username=<NAS account> //<landfill IP>/backups /run/landfill
   ```

Steps 3 to 9 once for each of nuc, deck, desk and techtop, with the
host's name in place of `<host>`. desk's repo is the big one (about 50 GB):
its copy and its check take roughly 15 minutes each.

3. **`<host>`:** Borg isn't running. Expect `inactive` twice:
   ```
   systemctl is-active borg-backup.service borg-check.service
   ```
4. **junkyard:** The host's repo is there. Expect `config`, `data`,
   `hints.<n>`, `index.<n>`, `integrity.<n>`, `nonce` and `README`, with the
   last backup's date on `integrity.<n>`. Note the `<n>` (step 15 checks it
   went up):
   ```
   ls -l /run/landfill/<host>/borg
   ```
5. **junkyard:** Copy it. `-rt` copies the files and their times only, not
   landfill's owners, modes or SELinux labels, which are fixed next:
   ```
   sudo rsync -rt --info=progress2 /run/landfill/<host>/borg /junk/backups/<host>/
   ```
6. **junkyard:** Give it to the host's account:
   ```
   sudo chown -R borg-<host>:borg-<host> /junk/backups/<host>/borg
   ```
7. **junkyard:** Only that account may read it:
   ```
   sudo chmod -R go-rwx /junk/backups/<host>/borg
   ```
8. **junkyard:** The SELinux label. New files take the folder's label, so
   expect no output:
   ```
   sudo restorecon -R -v /junk/backups/<host>
   ```
9. **junkyard:** The copy matches. Expect no output:
   ```
   sudo diff -rq /run/landfill/<host>/borg /junk/backups/<host>/borg
   ```

Then the switch, for all four at once:

10. **desk:** Dry run. Expect, for each host, the changes listed in 15.3
    step 9:
    ```
    ansible-playbook playbooks/borg.yml --limit nuc,deck,desk,techtop --check --diff
    ```
11. **desk:** The real run:
    ```
    ansible-playbook playbooks/borg.yml --limit nuc,deck,desk,techtop
    ```
12. **desk:** Run it again. Expect `changed=0`:
    ```
    ansible-playbook playbooks/borg.yml --limit nuc,deck,desk,techtop
    ```

Steps 13 to 18 once for each host, `<host>` as before.

13. **`<host>`:** The first backup to junkyard, by hand.
    `LAB_BORG_RELOCATED_OK=yes` lets Borg accept the repo's new place once,
    and remember it. It stops and restarts the host's labeled containers
    that are running, like the nightly run. Expect `0` at the end:
    ```
    sudo LAB_BORG_RELOCATED_OK=yes /usr/local/bin/borg-backup.sh; echo $?
    ```
    On deck (fish has `$status`, not `$?`):
    ```
    sudo LAB_BORG_RELOCATED_OK=yes /usr/local/bin/borg-backup.sh; echo $status
    ```
14. **`<host>`:** The log (`sudo`: on nuc and techtop your account can't
    read the system journal). Expect a warning that the repo was previously at
    `/mnt/backups/borg`, the archive's stats, and `Backup complete`:
    ```
    sudo journalctl -t borg-backup --since -15min --no-pager
    ```
15. **junkyard:** The repo was written. Expect an `integrity.<n>` with a
    higher `<n>` than step 4's, dated now:
    ```
    sudo ls -l /junk/backups/<host>/borg
    ```
16. **`<host>`:** Reading it back works: decrypts and lists the last three
    archives, newest dated today:
    ```
    sudo bash -c 'BORG_KEY_FILE=/root/.config/borg/keys/<host>-borg.key BORG_PASSCOMMAND="cat /root/.borg-passphrase" BORG_RSH="ssh -i /root/.ssh/borg-junkyard -o IdentitiesOnly=yes -o UserKnownHostsFile=/root/.ssh/borg-junkyard.known_hosts" borg list --last 3 ssh://borg-<host>@<junkyard IP>/junk/backups/<host>/borg'
    ```
17. **`<host>`:** The key reaches nothing else: here, pi4's repo. Expect an
    error that the path isn't allowed (`PathNotAllowed`), not a repo:
    ```
    sudo bash -c 'BORG_RSH="ssh -i /root/.ssh/borg-junkyard -o IdentitiesOnly=yes -o UserKnownHostsFile=/root/.ssh/borg-junkyard.known_hosts" borg info ssh://borg-<host>@<junkyard IP>/junk/backups/pi4/borg'
    ```
18. **`<host>`:** And it can't run a command. Expect no file list; the
    forced `borg serve` ends at once (input is empty):
    ```
    sudo ssh -i /root/.ssh/borg-junkyard -o IdentitiesOnly=yes -o UserKnownHostsFile=/root/.ssh/borg-junkyard.known_hosts borg-<host>@<junkyard IP> ls / </dev/null
    ```
19. **junkyard:** Unmount landfill's `backups` share:
    ```
    sudo umount /run/landfill
    ```

The next morning, for each host:

20. **`<host>`:** The nightly backup ran on its own. Expect `Backup
    complete`, and no relocation warning this time:
    ```
    sudo journalctl -t borg-backup --since today --no-pager
    ```
21. **junkyard:** Last night's snapshot exists (sanoid's daily). Expect a
    `junk/backups/<host>@autosnap_<date>_daily`:
    ```
    zfs list -H -t snapshot -o name junk/backups/<host>
    ```

**Done when:** every host's nightly backup and Thursday check run against
junkyard without an alert, and each `backups/<host>` has its daily
snapshots. landfill's `backups` share is no longer written to; it's
removed with the rest of landfill (section 16).

### 15.5 The accounts' homes out of the pool

Added 2026-12-14. Each Borg login logged two SELinux denials: sshd
resolves the account's home at login, and the home was the repo folder in
the pool, whose label (`public_content_rw_t`) sshd may not search. The
accounts' home becomes `/`, as for RHEL's own system accounts: `borg serve`
never writes to its home (checked: nothing but `borg` in pi4's folder after
three nights), and the repos stay where they are (design.md, "Borg"). The
same run installs `setools-console` (`sesearch`, `seinfo`), used here to
check the reason.

Outside 04:00 to 05:59 (the play refuses then).

1. **desk:** Dry run. Expect `setools-console` installed (under base) and
   the five accounts changed (their home), nothing else:
   ```
   ansible-playbook playbooks/junkyard.yml --tags base,borg --check --diff
   ```
2. **desk:** The real run:
   ```
   ansible-playbook playbooks/junkyard.yml --tags base,borg
   ```
3. **junkyard:** The reason, in the policy: sshd's session domain may not
   search the pool's label. Expect no output:
   ```
   sesearch -A -s sshd_session_t -t public_content_rw_t -c dir -p search
   ```
4. **junkyard:** pi4's account. Expect home `/`:
   ```
   getent passwd borg-pi4
   ```
5. **junkyard:** The repo folders are untouched. Expect all five
   `/junk/backups/<host>/borg`. (`sh -c`: the `*` must be expanded by root;
   your own shell can't look inside the 0700 folders, so it would pass the
   `*` through unexpanded and `ls` would find nothing.)
   ```
   sudo sh -c 'ls -d /junk/backups/*/borg'
   ```
6. **pi4:** A backup by hand, the smallest repo (it stops and restarts
   pi4's labeled containers, as the nightly run does). Expect `0`:
   ```
   sudo /usr/local/bin/borg-backup.sh; echo $?
   ```
7. **pi4:** The log. Expect the archive's stats and `Backup complete`:
   ```
   sudo journalctl -t borg-backup --since -15min --no-pager
   ```
8. **junkyard:** No denials from that login. Within 10 minutes of step 6
   (`recent` looks back 10 minutes). Expect no output:
   ```
   sudo ausearch -m avc -ts recent | grep 'comm="sshd-session"'
   ```
9. **The next morning, junkyard:** The nightly backups logged no
   denials. Expect no output:
   ```
   sudo ausearch -m avc -ts today | grep 'comm="sshd-session"'
   ```

## 16. Moving data from landfill

landfill's data moves to junkyard one folder at a time. During the move,
the hosts mount both NASes: landfill's CIFS shares where they are now,
junkyard's NFS exports at `/mnt/junk/<dataset>`. A container moves when
its bind mounts change from `/mnt/storage/...` to `/mnt/junk/...` in its
host playbook. Why: [design: Moving data from landfill](design.md#moving-data-from-landfill).

| From landfill | To | Used by | Moves |
|---|---|---|---|
| `Storage/kiwix/` | `junk/kiwix` | nuc (kiwix-server) | 16.3 |
| `Storage/qbittorrent/` | `junk/bittorrent` | techtop (qBittorrent, the *arr) | 16.3, with media |
| `Storage/media/` (not `tdarr_workshop/`) | `junk/media` | techtop (Plex, the *arr, Tautulli, Audiobookshelf, Pinchflat), deck (Tdarr) | 16.3, after Tdarr's current job |
| `Storage/archive_work_through`, `os store`, `software store` | `junk/storage` | desk (macbook over Samba, later) | 16.3 |
| techtop's `audiobookshelf_metadata/` | techtop's `/srv/containers/audiobookshelf/metadata` | techtop (Audiobookshelf) | 16.4 |
| `emulation`, HA's backups | see the dataset list | | 16.4, not written yet |

### 16.1 Deploy the NFS mounts

`shares.yml` adds an fstab line for each dataset whose `nfs:` list names
the host (`host_vars/junkyard.yml`), mounted at `/mnt/junk/<dataset>`:
`vers=4.2`, `hard`, `xprtsec=mtls` (section 13's certificates), by name
(`junkyard.<domain>`), automounted, never unmounted when idle. Its health
check now knows two servers: each mount is checked only while its own
server answers, each server that stops answering alerts once ("waiting on
junkyard"), and only containers that are running get restarted after a
recovery (a container stopped for the move stays stopped).

| Host | Gets |
|---|---|
| techtop | `/mnt/junk/media`, `/mnt/junk/bittorrent` |
| deck | `/mnt/junk/media`; `/mnt/junk/emulation` from 16.4 |
| desk | `/mnt/junk/emulation` (`games` until 16.4), `media`, `storage`, `syncthing`; `bittorrent` and `kiwix` read-only |
| nuc | `/mnt/junk/kiwix`, `/mnt/junk/syncthing` |
| pi4 | nothing new; the new scripts only |

desk is new on five exports (decided 2026-12-12; design.md, "Datasets"),
so junkyard's exports change first. Read-only is set on junkyard, per
host (`nfs_ro:` in `host_vars/junkyard.yml`): desk can look in
bittorrent and kiwix but not change them. To fix something there by hand,
log in to junkyard: `richard` there is uid 1000, which owns every file in
the shared datasets, so no `sudo` is needed.

Nothing uses the new mounts until a container's bind mounts change, so
this can go out ahead of the move. One host at a time, outside 04:00 to
05:59 (the play refuses then, and while Borg runs). desk first: it's
here, and no container uses its mounts. deck must be docked.

1. **desk:** Dry run of junkyard's exports. Expect one change, the
   exports file: desk added to media, bittorrent, kiwix, storage and
   syncthing, with `ro` on bittorrent and kiwix:
   ```
   ansible-playbook playbooks/junkyard.yml --tags nfs --check --diff
   ```
2. **desk:** The real run (it re-exports; mounted clients carry on):
   ```
   ansible-playbook playbooks/junkyard.yml --tags nfs
   ```
3. **junkyard:** The exports. Expect desk's address on those five, with
   `ro` on bittorrent and kiwix and `rw` everywhere else:
   ```
   sudo exportfs -v
   ```
4. **desk:** Dry run of the mounts:
   ```
   ansible-playbook playbooks/shares.yml --limit desk --check --diff
   ```
   Expect changes: `fstab nfs4 lines` (six `/mnt/junk/...` lines),
   `shares-recovery.conf` (`SERVER_ADDR`, `SERVER_PORT`, `MOUNTS`,
   `MOUNT_SERVER` in place of `NAS_IP`), `shares-common.sh`, both scripts.
   `Start the NFS automounts` is skipped: its unit only exists after the
   real run's daemon-reload.
5. **desk:** The real run:
   ```
   ansible-playbook playbooks/shares.yml --limit desk
   ```
6. **desk:** Run it again. Expect `changed=0`:
   ```
   ansible-playbook playbooks/shares.yml --limit desk
   ```
7. **desk:** The fstab lines. Expect one per dataset, each like
   `junkyard.<domain>:/junk/emulation /mnt/junk/emulation nfs4 vers=4.2,hard,xprtsec=mtls,...`:
   ```
   grep /mnt/junk /etc/fstab
   ```
8. **desk:** Use a mount, which mounts it. Expect the dataset's folders
   (`emulation`, then `games`, is empty until 16.4; `media` has 16.2's copy):
   ```
   ls -la /mnt/junk/emulation /mnt/junk/media
   ```
9. **desk:** It's NFS 4.2 over TLS. Expect `nfs4`, `vers=4.2`, `hard` and
   `xprtsec=mtls` in the options of both:
   ```
   findmnt -t nfs4
   ```
10. **desk:** A write lands as 1000:1000 (`all_squash`), even from root.
    Expect `1000 1000` on the file:
    ```
    sudo touch /mnt/junk/emulation/.write-test && ls -ln /mnt/junk/emulation/.write-test
    ```
11. **desk:** Remove it:
    ```
    sudo rm /mnt/junk/emulation/.write-test
    ```
12. **desk:** kiwix is read-only from desk. Expect `Read-only file
    system`:
    ```
    touch /mnt/junk/kiwix/.write-test
    ```
13. **desk:** After a minute, the health check is happy. Expect `up`:
    ```
    cat /var/lib/shares-recovery/state
    ```
14. **desk:** And it logged no problems. Expect no `unreachable`,
    `recovering` or `FAILED` lines:
    ```
    journalctl -u check-shares-health --since -5min --no-pager
    ```

Then the others, one at a time: nuc, techtop, deck, pi4. For each, steps 4
to 6 with `--limit <host>`, then on that host steps 7 to 11, 13 and 14,
with one of its own datasets in place of `emulation` and `media` (pi4: only
steps 13 and 14). Don't leave `.write-test` files behind: `media` is what
Plex scans.

**Done when:** every host's health check state is `up` with the new
scripts, and each host's `findmnt -t nfs4` shows `xprtsec=mtls` on its
`/mnt/junk` mounts.

### 16.2 Bulk copy (done 2026-12-11 to 12-13)

The first, long copy, made while landfill's data was still in use. The
writers were stopped first (techtop: qBittorrent, Sonarr, Radarr,
Prowlarr, Tautulli, Audiobookshelf, Pinchflat; nuc: kiwix-server); Plex
kept reading landfill. About 5.4 TB at 50 to 67 MB/s: a day and more.
Kept here for the record, and because 16.3 repeats it.

1. **junkyard:** Mount landfill's `Storage` share, read-only:
   ```
   sudo mount -t cifs -o ro,vers=3,username=<NAS account> //<landfill IP>/Storage /mnt
   ```
2. **junkyard:** A tmux session, so the copy survives the SSH session:
   ```
   tmux new -s copy
   ```
3. **junkyard (in tmux):** The copy, logged. `--chown` and `--chmod` give
   every file the owner and modes NFS writes would; `-rt` copies no
   owners, modes or SELinux labels from landfill, so new files take
   `/junk`'s label. `tdarr_workshop/` is Tdarr's scratch space and doesn't
   move:
   ```
   sudo bash -c 'cd /mnt; o="-rt --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --stats"; rsync $o kiwix/ /junk/kiwix/; rsync $o qbittorrent/ /junk/bittorrent/; rsync $o "archive_work_through" "os store" "software store" /junk/storage/; rsync $o --exclude=/tdarr_workshop/ media/ /junk/media/' 2>&1 | tee ~/landfill-copy.log
   ```
4. **junkyard:** When the prompt is back, no errors. Expect no output:
   ```
   grep -n 'rsync error' ~/landfill-copy.log
   ```

**Not with `systemd-run`:** a copy started that way runs as SELinux's
`rsync_t`, which may not read CIFS files (`cifs_t`), and fails with code
23, "Permission denied". The boolean `rsync_use_cifs` would allow it; it's
left off, since a copy from a login shell (`unconfined_t`) works and
nothing else on junkyard needs it.

### 16.3 Catch-up and switch

Under Docker (decided 2026-12-13): the move to Podman comes later, when
each host is rebuilt, so the data doesn't wait for it. The playbooks
already point at junkyard (`nuc.yml`, `kiwix.yml`, `techtop.yml`,
`deck.yml`); running one is that host's switch. Each host needs 16.1 done
first, and landfill's `Storage` share on junkyard's `/mnt` (16.2 step 1).

For each folder: its writers stay stopped (since 16.2), a catch-up pass
copies what changed since 16.2 and deletes what was deleted, then the
playbook moves its containers. `--delete` makes junkyard match landfill,
so every pass gets a dry run first. Run the copies in tmux (16.2 step 2,
or `tmux attach -t copy`).

Three sittings, in any order:

- **kiwix** (nuc): any time.
- **media and bittorrent together** (techtop, deck): qBittorrent, Sonarr
  and Radarr mount both, so one run of `techtop.yml` moves both. Only after
  Tdarr's current job has finished.
- **storage**: no containers, any time.

Two things stay on landfill after 16.3: Audiobookshelf's metadata
(`/mnt/backups/audiobookshelf_metadata`, a host folder: 16.4) and Tdarr's
`/temp` (`media/tdarr_workshop`: waits for the decision on Tdarr's cache).

#### kiwix

1. **junkyard:** landfill is mounted. Expect `/mnt is a mountpoint`:
   ```
   mountpoint /mnt
   ```
2. **junkyard (in tmux):** Dry run. kiwix-server has been stopped since
   16.2, so expect no output, which means junkyard already matches
   (`--itemize-changes` prints one line per file it would copy or
   delete, nothing otherwise):
   ```
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --dry-run --itemize-changes /mnt/kiwix/ /junk/kiwix/
   ```
3. **junkyard (in tmux):** The catch-up:
   ```
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --stats /mnt/kiwix/ /junk/kiwix/
   ```
4. **desk:** Dry run of nuc. Expect `kiwix-server` changed (its `/data`
   mount, and started), and nothing else:
   ```
   ansible-playbook playbooks/nuc.yml --check --diff
   ```
5. **desk:** The real run:
   ```
   ansible-playbook playbooks/nuc.yml
   ```
6. **desk:** Dry run of the ZIM updater. Expect one change, its unit's
   `KIWIX_ZIM_DIR`:
   ```
   ansible-playbook playbooks/kiwix.yml --check --diff
   ```
7. **desk:** The real run:
   ```
   ansible-playbook playbooks/kiwix.yml
   ```
8. **nuc:** kiwix-server reads junkyard. Expect `/mnt/junk/kiwix/zim`:
   ```
   docker inspect -f '{{range .Mounts}}{{.Source}} {{end}}' kiwix-server
   ```
9. **Browser:** Kiwix's page lists the ZIMs, and one opens.

#### media and bittorrent

1. **Tdarr's web UI:** its current job has finished. Pause the nodes, so no
   new job starts.
2. **techtop:** Stop Plex, the last thing reading media on landfill:
   ```
   docker stop plex
   ```
3. **junkyard:** landfill is mounted. Expect `/mnt is a mountpoint`:
   ```
   mountpoint /mnt
   ```
4. **junkyard (in tmux):** Dry run of bittorrent. Expect little: its
   writers have been stopped since 16.2:
   ```
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --dry-run --itemize-changes /mnt/qbittorrent/ /junk/bittorrent/
   ```
5. **junkyard (in tmux):** The catch-up:
   ```
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --stats /mnt/qbittorrent/ /junk/bittorrent/
   ```
6. **junkyard (in tmux):** Dry run of media. Expect Tdarr's finished
   transcodes (a new file, `deleting` its original) and little else:
   ```
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --exclude=/tdarr_workshop/ --dry-run --itemize-changes /mnt/media/ /junk/media/
   ```
7. **junkyard (in tmux):** The catch-up:
   ```
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --exclude=/tdarr_workshop/ --stats /mnt/media/ /junk/media/
   ```
8. **desk:** Dry run of techtop. Expect the `/mnt/junk` mounts on
   qbittorrent, plex, sonarr, radarr, audiobookshelf and pinchflat, and the
   stopped containers started:
   ```
   ansible-playbook playbooks/techtop.yml --check --diff
   ```
9. **desk:** The real run:
   ```
   ansible-playbook playbooks/techtop.yml
   ```
10. **qBittorrent's web UI:** Settings → Advanced → Disk IO type:
    **POSIX-compliant**, then Save. Its default memory-maps files, which
    does badly on a network share.
11. **techtop:** Restart qBittorrent, so the setting takes effect:
    ```
    docker restart qbittorrent
    ```
12. **desk:** Dry run of deck. Expect `tdarr` changed (its media mounts;
    `/temp` stays):
    ```
    ansible-playbook playbooks/deck.yml --check --diff
    ```
13. **desk:** The real run:
    ```
    ansible-playbook playbooks/deck.yml
    ```
14. **techtop:** Plex reads junkyard. Expect only `/mnt/junk/media/...`
    paths:
    ```
    docker inspect -f '{{range .Mounts}}{{.Source}} {{end}}' plex
    ```
15. **Browser:** a movie plays in Plex; Sonarr's and Radarr's System →
    Status show no health errors; qBittorrent's torrents resume.
16. **Tdarr's web UI:** Unpause the nodes.

#### storage

1. **junkyard (in tmux):** Dry run of the three folders. No trailing `/`
   on a source: the folder itself is copied into `/junk/storage/`, and
   `--delete` only acts inside it. The quotes keep a name with a space as
   one argument (a `\ ` escape does the same):
   ```
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --dry-run --itemize-changes /mnt/archive_work_through /junk/storage/
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --dry-run --itemize-changes "/mnt/os store" /junk/storage/
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --dry-run --itemize-changes "/mnt/software store" /junk/storage/
   ```
2. **junkyard (in tmux):** The catch-up of the three:
   ```
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --stats /mnt/archive_work_through /junk/storage/
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --stats "/mnt/os store" /junk/storage/
   sudo rsync -rt --delete --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --stats "/mnt/software store" /junk/storage/
   ```

When kiwix, media, bittorrent and storage are all done:

- **junkyard:** Unmount landfill: `sudo umount /mnt`.

Once a folder has switched, its copy on landfill stays as it is, unused,
until landfill is retired.

### 16.4 The rest

What's left on landfill after 16.3, decided 2026-12-14:

| What | Where it goes |
|---|---|
| techtop's `audiobookshelf_metadata/` | techtop's own disk, below |
| deck's `tdarr flows/` (hand exports) | git: `docs/tdarr/` in this repo; nothing to run |
| pi4's `certs/` (an old mkcert key and cert for Vaultwarden on pi4, unused) | nowhere: stays on landfill and is wiped with it |
| Syncthing | nothing: `junk/syncthing` stays empty |
| Emulation: junkyard's `media/games` (the ROM library, from 16.2), desk's play set, scraped art and old Syncthing saves | one dataset, `junk/emulation` (renamed from `games`), below |
| Home Assistant's backups (HA's own tarballs, landfill's `backups/homeassistant`) | `junk/backups/homeassistant` (renamed 2026-12-14), over NFS; below |

#### Audiobookshelf's metadata

Audiobookshelf's `/metadata` (covers, cache, logs, its own backups;
under 1 MB) was on landfill by mistake: it belongs with the container's data
on techtop, where Borg backs up `/srv`. Outside 04:00 to 05:59.

1. **techtop:** Stop Audiobookshelf, so nothing writes while it's copied:
   ```
   docker stop audiobookshelf
   ```
2. **techtop:** Copy the folder to techtop's disk:
   ```
   sudo rsync -rt --exclude=.DS_Store /mnt/backups/audiobookshelf_metadata/ /srv/containers/audiobookshelf/metadata/
   ```
3. **techtop:** Compare. Expect only `Only in /mnt/backups/...: .DS_Store`
   lines (the Mac's folder files, left out on purpose), nothing else:
   ```
   sudo diff -rq /mnt/backups/audiobookshelf_metadata /srv/containers/audiobookshelf/metadata
   ```
4. **desk:** Dry run. Expect `audiobookshelf` changed (its `/metadata`
   mount; it's recreated and started), nothing else:
   ```
   ansible-playbook playbooks/techtop.yml --check --diff
   ```
5. **desk:** The real run:
   ```
   ansible-playbook playbooks/techtop.yml
   ```
6. **techtop:** The new mount. Expect
   `/srv/containers/audiobookshelf/metadata->/metadata` and no
   `/mnt/backups`:
   ```
   docker inspect -f '{{range .Mounts}}{{.Source}}->{{.Destination}} {{end}}' audiobookshelf
   ```
7. **techtop:** It started cleanly. Expect no errors in its log:
   ```
   docker logs --since 5m audiobookshelf
   ```
8. **techtop:** It writes to the new place. Expect today's log file:
   ```
   sudo ls -l /srv/containers/audiobookshelf/metadata/logs/daily
   ```
9. **Browser:** Audiobookshelf's library shows its covers, and a book
   plays.

landfill's copy stays as it is, unused, until landfill is wiped.

#### Emulation

Decided 2026-12-14: everything emulation in one dataset, `junk/emulation`
(the empty `junk/games`, renamed), exported to desk and deck (design.md,
"Datasets"). desk keeps playing from its own disk; junkyard holds the copy.

| Into `/junk/emulation/` | From | Files |
|---|---|---|
| `library/` | junkyard's `/junk/media/games`, xbox included (1.4 TB), then removed from media | 3,615 |
| `media/` | desk's `/mnt/data2/emulation_media` (scraped art) | 1,508 |
| `desk_roms/` | desk's `/mnt/data2/emulation_roms` (its play set, its own layout: nothing merged into `library/`) | 340 |
| `desk_syncthing_saves/` | desk's `/mnt/data/syncthing/emulation` (RetroArch, PCSX2, Dolphin saves and settings; Syncthing's `.stfolder` and `.stignore` stay behind) | 34,490 |

Outside 04:00 to 05:59. Open a terminal on junkyard (in tmux) and one on
desk before step 1: steps 1 to 10 go back and forth once and should run
without a pause.

**The rename.** desk has `/mnt/junk/games` mounted; it's stopped first (a
renamed dataset under a live mount gives "stale file handle" errors), with
desk's share health check, which would otherwise remount it within a minute.
`shares.yml` starts the check again.

1. **desk:** Stop the health check and the games mount:
   ```
   sudo systemctl stop check-shares-health.timer mnt-junk-games.automount mnt-junk-games.mount
   ```
2. **junkyard:** games is empty. Expect no output:
   ```
   ls -A /junk/games
   ```
3. **junkyard:** Rename it (snapshots and settings come along; the
   mountpoint follows the name):
   ```
   sudo zfs rename junk/games junk/emulation
   ```
4. **desk:** Dry run of junkyard's side. Expect sanoid's config
   (`[junk/games]` becomes `[junk/emulation]`) and the exports file
   (`/junk/games` gone, `/junk/emulation` for desk and deck):
   ```
   ansible-playbook playbooks/junkyard.yml --tags datasets,sanoid,nfs --check --diff
   ```
5. **desk:** The real run:
   ```
   ansible-playbook playbooks/junkyard.yml --tags datasets,sanoid,nfs
   ```
6. **desk:** Dry run of desk's mounts. Expect the fstab line for
   `/mnt/junk/games` removed and one for `/mnt/junk/emulation` added, and
   `shares-recovery.conf`'s `MOUNTS` and `MOUNT_SERVER` with emulation:
   ```
   ansible-playbook playbooks/shares.yml --limit desk --check --diff
   ```
7. **desk:** The real run (it starts the health check again):
   ```
   ansible-playbook playbooks/shares.yml --limit desk
   ```
8. **desk:** Dry run of deck's mounts (deck docked). Expect one fstab line
   added, `/mnt/junk/emulation`, and the conf with it:
   ```
   ansible-playbook playbooks/shares.yml --limit deck --check --diff
   ```
9. **desk:** The real run:
   ```
   ansible-playbook playbooks/shares.yml --limit deck
   ```
10. **desk:** The new mount. Expect an empty listing, no error:
    ```
    ls -la /mnt/junk/emulation
    ```

**desk's three folders.** The destinations are new and nothing is deleted,
so no dry runs; each copy is checked with `diff` after. NFS writes every
file as uid 1000 on junkyard, so no `sudo`.

11. **desk:** The saves. Expect `Number of regular files transferred:
    34,490`:
    ```
    rsync -rt --exclude=/.stfolder --exclude=/.stignore --stats /mnt/data/syncthing/emulation/ /mnt/junk/emulation/desk_syncthing_saves/
    ```
12. **desk:** Compare. Expect only `Only in /mnt/data/syncthing/emulation:
    .stfolder` and `... .stignore`:
    ```
    diff -rq /mnt/data/syncthing/emulation /mnt/junk/emulation/desk_syncthing_saves
    ```
13. **desk:** The scraped art. Expect `Number of regular files transferred:
    1,508`:
    ```
    rsync -rt --stats /mnt/data2/emulation_media/ /mnt/junk/emulation/media/
    ```
14. **desk:** Compare. Expect no output:
    ```
    diff -rq /mnt/data2/emulation_media /mnt/junk/emulation/media
    ```
15. **desk:** The play set (46 GB). Expect `Number of regular files
    transferred: 340`:
    ```
    rsync -rt --stats /mnt/data2/emulation_roms/ /mnt/junk/emulation/desk_roms/
    ```
16. **desk:** Compare. Expect no output:
    ```
    diff -rq /mnt/data2/emulation_roms /mnt/junk/emulation/desk_roms
    ```

**The library,** on junkyard itself: disk to disk, much faster than over
the network. Two datasets are two filesystems, so this is a copy, then
removing the original; media has no snapshots, so the removal is final,
and only comes after the check.

17. **junkyard (in tmux):** The copy (about 1.4 TB; an hour or more):
    ```
    sudo rsync -rt --chown=1000:1000 --chmod=D0755,F0644 --exclude=.DS_Store --info=progress2 /junk/media/games/ /junk/emulation/library/
    ```
18. **junkyard:** Check it matches. Expect no output (rsync compares size
    and time of every file and would list any that differ or are missing):
    ```
    sudo rsync -rt --exclude=.DS_Store --dry-run --itemize-changes /junk/media/games/ /junk/emulation/library/
    ```
19. **junkyard:** Count both. Expect the same number twice (3,615, or a few
    fewer if some were `.DS_Store`):
    ```
    sudo find /junk/media/games -type f ! -name .DS_Store | wc -l; sudo find /junk/emulation/library -type f | wc -l
    ```
20. **junkyard:** Remove the original from media (final: media has no
    snapshots; the copy in emulation has):
    ```
    sudo rm -rf /junk/media/games
    ```
21. **junkyard:** The export and sanoid. Expect `/junk/emulation` for desk
    and deck in the first, and an `OK` line from the second:
    ```
    sudo exportfs -v
    ```
    ```
    sudo /usr/local/sbin/sanoid --monitor-snapshots
    ```
22. **deck:** deck's mount. Expect `desk_roms`, `desk_syncthing_saves`,
    `library` and `media`:
    ```
    ls /mnt/junk/emulation
    ```

desk's own copies (`data2`, `/mnt/data/syncthing/emulation`) stay where
they are: desk plays from `data2`, and the old Syncthing folder can go
whenever you decide.

#### Home Assistant's dataset under `backups/`

Decided 2026-12-14: `junk/homeassistant` becomes `junk/backups/homeassistant`,
so every backup lives under `backups/` (design.md, "Datasets"). It's empty
and HA doesn't use it yet, so a rename is all it takes. The rename comes
**before** the play: run the other way round, the play would make a second,
empty dataset. Do steps 2 to 5 in one go: until the play has run, sanoid's
config still names the old dataset, and the hourly health check would
report its snapshots missing. Keeping a terminal open on each of junkyard
and desk helps.

1. **junkyard:** It's empty. Expect no output:
   ```
   ls -A /junk/homeassistant
   ```
2. **junkyard:** Rename it. Its snapshots and settings come along; its
   mountpoint follows the name:
   ```
   sudo zfs rename junk/homeassistant junk/backups/homeassistant
   ```
3. **junkyard:** Check. Expect `junk/backups/homeassistant` mounted at
   `/junk/backups/homeassistant`, and no `junk/homeassistant`:
   ```
   zfs list -o name,mountpoint -r junk
   ```
4. **desk:** Dry run. Expect two changes: sanoid's config
   (`[junk/homeassistant]` becomes `[junk/backups/homeassistant]`) and the
   exports file (`/junk/homeassistant` becomes `/junk/backups/homeassistant`):
   ```
   ansible-playbook playbooks/junkyard.yml --tags datasets,sanoid,nfs --check --diff
   ```
5. **desk:** The real run:
   ```
   ansible-playbook playbooks/junkyard.yml --tags datasets,sanoid,nfs
   ```
6. **junkyard:** The export. Expect `/junk/backups/homeassistant` with HA's
   address, and no `/junk/homeassistant`:
   ```
   sudo exportfs -v
   ```
7. **junkyard:** sanoid is happy with the new name. Expect a line starting
   `OK`:
   ```
   sudo /usr/local/sbin/sanoid --monitor-snapshots
   ```

#### Home Assistant's backups

HA writes its backups (tarballs, made by HA itself; HA isn't a Borg client)
to landfill's `backups/homeassistant` over CIFS, set in HA under Settings,
System, Storage, "Additional storage". They move to
`junk/backups/homeassistant` over NFS. HA mounts by IP and without TLS
(HAOS can't do TLS), so its export is the one without `xprtsec=mtls`. HA's
writes land as 1000:1000 (`all_squash`), like every other client's.

The old tarballs (9, about 381 MB on 2026-12-14) are copied first, so HA
lists them under the new location as soon as it's added. landfill keeps its
copies until it's wiped. HA's automatic backup runs around 05:00: do this
outside 04:00 to 05:59.

1. **junkyard:** Mount landfill's `backups` share, read-only. It asks for
   the NAS account's password:
   ```
   sudo mount -t cifs -o ro,vers=3,username=<NAS account> //<landfill IP>/backups /mnt
   ```
2. **junkyard:** Copy the tarballs, owned like HA's own writes will be:
   ```
   sudo rsync -rt --chown=1000:1000 --chmod=D0755,F0644 --info=progress2 /mnt/homeassistant/ /junk/backups/homeassistant/
   ```
3. **junkyard:** Check. Expect no output:
   ```
   sudo diff -rq /mnt/homeassistant /junk/backups/homeassistant
   ```
4. **junkyard:** Unmount landfill:
   ```
   sudo umount /mnt
   ```
5. **HA:** Settings, System, Storage, "Add storage": name `junkyard`, usage
   **Backup**, type **Network File System (NFS)**, server `<junkyard IP>`,
   remote share path `/junk/backups/homeassistant`. Save. An error here
   means the mount failed: check the address and the path before going on.
6. **HA:** Settings, System, Backups: the copied backups show up, with
   `junkyard` as their location.
7. **HA:** Backups, the settings for automatic backups, locations: tick
   `junkyard`, untick landfill. Leave the rest (schedule, how many to keep,
   the encryption key) as it is.
8. **HA:** "Backup now" (a manual backup), to `junkyard`.
9. **junkyard:** The new tarball is there, owned 1000:1000, dated now:
   ```
   ls -la /junk/backups/homeassistant
   ```
10. **HA:** The next morning: the automatic backup is listed on `junkyard`.

Remove landfill's storage entry in HA once it's off the locations: left in,
HA reports a failed mount when landfill goes away. (Done 2026-12-14, right
after step 9.)

## 17. Off-site copy

Every Borg repo in `/junk/backups` is copied to the off-site box daily at
06:30, after the last client backup (05:20). It replaces landfill's
weekly DSM task (disabled 2026-12-13, its key removed from the box the
same day). Role `junkyard_offsite`; the box's account, address and host
key are `private_offsite_*` in lab-private; design.md, "Backing up junkyard
itself".

The layout on the box is the same as landfill's (`<host>/borg`), and
15.4 kept the file times, so the first run only sends what Borg wrote since
landfill's last copy (2026-12-10) and deletes what it compacted away.

1. **desk:** Dry run. Expect under `junkyard_offsite`: the key, the
   known_hosts file, the stamp folder, the script, both units and the timer
   (an error ignored in check mode: the unit doesn't exist yet), and the
   last task showing `(made on the real run)`. Under `junkyard_monitoring`:
   `junkyard-health` (check 5) and `junkyard-health.service` (its
   Description). Nothing else:
   ```
   ansible-playbook playbooks/junkyard.yml --tags offsite,monitoring --check --diff
   ```
2. **desk:** The real run. The last task, `The key to add on the off-site
   box`, prints the public key (`ssh-ed25519 AAAA...`): copy it.
   ```
   ansible-playbook playbooks/junkyard.yml --tags offsite,monitoring
   ```
3. **junkyard:** Add the key to the box's sub-account. Not through the web
   console: its key list is the main account's, and the sub-account reads
   only `.ssh/authorized_keys` in its own home. The box's
   `install-ssh-key` logs in once with the sub-account's password (reset it
   in the console if it's lost) and adds the key without removing others.
   `<account>` and `<box>` are `private_offsite_user` and
   `private_offsite_host` in lab-private. Expect `Key No. 1 (ssh-ed25519
   junkyard offsite) was installed in RFC4716 format`, then the same `in
   OpenSSH format` (the box's port 22 reads the first, port 23 the second):
   ```
   sudo sh -c 'ssh -p 23 -o UserKnownHostsFile=/root/.ssh/offsite.known_hosts -o StrictHostKeyChecking=yes -o PubkeyAuthentication=no <account>@<box> install-ssh-key < /root/.ssh/offsite.pub'
   ```
   A retired machine's key (landfill's, removed 2026-12-13) is taken out by
   hand: the box's shell can't edit files, so `get` the sub-account's
   `.ssh/authorized_keys` with sftp from the main account, delete that
   machine's line in nvim, and `put` it back. Removing a key in the web
   console doesn't remove it from the box.
4. **junkyard:** Dry run of the copy. It uses the same key and pinned host
   key as the timer, so this is also the login test. Expect, for each of
   the five hosts, `--- <host> ---`, a few `<f+++++++++ <host>/borg/...`
   lines (segments written since 12-10), maybe some `*deleting` lines
   (segments Borg compacted), the stats, and no `ERROR`:
   ```
   sudo /usr/local/libexec/junkyard-offsite --dry-run --itemize-changes
   ```
   - `Permission denied (publickey,password)`: the key isn't in the
     sub-account's `authorized_keys` (step 3). A key added in the web
     console gives exactly this (found 2026-12-13).
   - `Host key verification failed`: the box answered with a key other
     than the pinned one. Stop: compare its fingerprint with the one in
     lab-private's comment before changing anything.
5. **junkyard:** The real copy, run by its unit as the timer will
   (SELinux confines a unit's rsync differently from one run by hand).
   It returns when the copy is done:
   ```
   sudo systemctl start junkyard-offsite.service
   ```
6. **junkyard:** Its output. Expect each host's stats and `off-site copy
   OK` at the end:
   ```
   sudo journalctl -u junkyard-offsite -b --no-pager
   ```
7. **junkyard:** No SELinux denials for the copy's own `rsync` and `ssh`.
   Expect no output. (Not `ausearch -c ssh`: that also lists
   `sshd-session` denials from incoming Borg logins, a separate known issue,
   design.md "Borg target".)
   ```
   sudo ausearch -m avc -ts today | grep -E 'comm="(ssh|rsync)"'
   ```
8. **junkyard:** The run took the unit's path, not a hand run's. Expect
   `Started` and `Finished` (or `Deactivated successfully`) lines with
   step 5's time:
   ```
   sudo journalctl -u junkyard-offsite -b --no-pager -g 'Started|Finished|Deactivated'
   ```
9. **junkyard:** The stamp the health check reads. Expect a file with
   step 5's time:
   ```
   ls -l /var/lib/junkyard-offsite/last-ok
   ```
10. **junkyard:** The timer. Expect `NEXT` at 06:30:
    ```
    systemctl list-timers junkyard-offsite.timer
    ```
11. **junkyard (the next morning):** The 06:30 run. Expect `off-site copy
    OK`:
    ```
    sudo journalctl -u junkyard-offsite --since today --no-pager
    ```

A failed run alerts through `junkyard-alert@` (the journal has why: a
locked repo, rsync's exit code). If runs stop happening at all, the hourly
health check alerts once the last success is 36 hours old.

### 17.1 Home Assistant's backups too

Added 2026-12-14, after 16.4's "Home Assistant's backups" (done the same
evening, all 9 tarballs on the box): the same run
also sends HA's tarballs from `/junk/backups/homeassistant` to
`homeassistant/` on the box, beside `borg-mirror/`, not in it. Each
tarball's `backup.json` must say it's encrypted, or none are sent and the
run fails (design.md, "Off-site copy of the Borg repos"). About 120 MB a
day. Outside 06:30 (the timer's run) and 04:00 to 05:59.

1. **desk:** Dry run. Expect one change, the script
   (`/usr/local/libexec/junkyard-offsite`): the new comment lines at the
   top and the new `# Home Assistant` part before the end. (The diff shows
   the box's account and host: it's your terminal, not a file.)
   ```
   ansible-playbook playbooks/junkyard.yml --tags offsite --check --diff
   ```
2. **desk:** The real run:
   ```
   ansible-playbook playbooks/junkyard.yml --tags offsite
   ```
3. **junkyard:** Dry run of the copy. Expect the five hosts as before, then
   `--- homeassistant ---` with one `<f+++++++++` line per tarball (the
   folder is new on the box), and no `ERROR`:
   ```
   sudo /usr/local/libexec/junkyard-offsite --dry-run --itemize-changes
   ```
4. **junkyard:** The real copy, by its unit:
   ```
   sudo systemctl start junkyard-offsite.service
   ```
5. **junkyard:** Expect the `homeassistant` stats and `off-site copy OK`:
   ```
   sudo journalctl -u junkyard-offsite --since '-15min' --no-pager
   ```
6. **junkyard:** The box has them. Expect the tarballs, same names and
   sizes as on junkyard:
   ```
   sudo sftp -P 23 -i /root/.ssh/offsite -o UserKnownHostsFile=/root/.ssh/offsite.known_hosts <box account>@<box host> <<< 'ls -l homeassistant'
   ```

## 18. ZFS ARC limit

The ARC (ZFS's read cache in RAM) is capped at 8 GiB, on trial, instead of
ZFS's default of half of RAM (design.md, "ARC"). The play writes the module
option, rebuilds the initramfs (zfs loads there), and sets the live value,
so no reboot is needed. Outside 04:00 to 05:59.

1. **desk:** Dry run. Expect `ZFS ARC limit (module option)` and `Set the
   live ARC limit` changed, `Rebuild every initramfs` changed, nothing else:
   ```
   ansible-playbook playbooks/junkyard.yml --tags storage --check --diff
   ```
2. **desk:** The real run. The initramfs rebuild takes a minute:
   ```
   ansible-playbook playbooks/junkyard.yml --tags storage
   ```
3. **junkyard:** The live limit. Expect `8589934592` (8 GiB in bytes):
   ```
   cat /sys/module/zfs/parameters/zfs_arc_max
   ```
4. **junkyard:** The ARC's own view. Expect `c_max` at `8589934592`, and
   `size` at or below it (it shrinks within seconds):
   ```
   awk '/^(c_max|size) / {print $1, $3}' /proc/spl/kstat/zfs/arcstats
   ```
5. **junkyard:** The boot kernel's initramfs has the file. Expect
   `etc/modprobe.d/zfs.conf`:
   ```
   sudo lsinitrd /boot/initramfs-$(uname -r).img | grep modprobe.d/zfs
   ```
6. **junkyard:** The trial's starting point. The counters run from boot, so
   a week from now these are subtracted from the new values (design.md,
   "ARC"). Save the output where you'll find it:
   ```
   date '+%F %R'; awk '/^(hits|misses|mru_ghost_hits|mfu_ghost_hits) / {print $1, $3}' /proc/spl/kstat/zfs/arcstats
   ```
7. **junkyard (the next reboot):** The limit holds after a boot. Expect
   `8589934592` again (a reboot also resets the counters: then step 6 isn't
   needed, the new values are the trial's own):
   ```
   cat /sys/module/zfs/parameters/zfs_arc_max
   ```

## 19. Samba for the macbook

The macbook gets the datasets over SMB: macOS's NFS client can't do the
exports' TLS (section 13), and SMB is macOS's own file-sharing protocol
(design.md, "File sharing"). Read-write: emulation, storage, syncthing.
Read-only: media, bittorrent, kiwix (`smb:` in `host_vars/junkyard.yml`).
Only the macbook's two addresses reach port 445: at home and over
WireGuard (`macbook`, `macbook_wg` in lab-private's `private_ips`). Every
write lands as richard (1000:1000), as over NFS. Outside 04:00 to 05:59.

### 19.1 Deploy

1. **desk:** Dry run. Expect `Samba`, `SELinux lets smbd write the
   datasets' label`, `smb.conf` (the whole file, six shares),
   `nmb stopped and disabled` and `smb enabled and started` (both may fail
   in check mode, ignored), the two 445 rules, and the `Samba account
   missing` message:
   ```
   ansible-playbook playbooks/junkyard.yml --tags samba,firewall --check --diff
   ```
2. **desk:** The real run (the same list, without the failures):
   ```
   ansible-playbook playbooks/junkyard.yml --tags samba,firewall
   ```
3. **junkyard:** richard's Samba password. It's Samba's own, not the login
   password: make a new one and save it in Vaultwarden.
   ```
   sudo smbpasswd -a richard
   ```
4. **junkyard:** smbd listens on 445 and nothing on 139. Expect only
   `:445` lines:
   ```
   sudo ss -tlnp | grep smbd
   ```
5. **junkyard:** The firewall lets only the macbook's two addresses in on
   445. Expect two rules:
   ```
   sudo firewall-cmd --list-rich-rules | grep 'port="445"'
   ```

### 19.2 Test from the macbook

On WireGuard or at home; the name and steps are the same.

1. **macbook:** Finder, Go → Connect to Server (⌘K):
   `smb://junkyard.<domain>/storage`. Name `richard`, the password from
   19.1 step 3, **Remember this password in my keychain** checked.
2. **macbook:** The connection is SMB 3.1.1, signed and encrypted. Expect
   `SMB_VERSION SMB_3.1.1`, `SMB_CURR_ENCRYPT_ALGORITHM AES-128-GCM`,
   `ENCRYPTION_REQUIRED TRUE`, `SIGNING_ON TRUE` and `OS_X_SERVER TRUE`
   (vfs_fruit answering). The `SMB_NEGOTIATE` lines are what the macbook
   offers, SMB1 included; junkyard picks 3.1.1 and refuses the rest:
   ```
   smbutil statshares -m /Volumes/storage
   ```
3. **macbook:** A test write:
   ```
   touch /Volumes/storage/smb-test
   ```
4. **junkyard:** It landed as 1000:1000. Expect `1000 1000`:
   ```
   ls -ln /junk/storage/smb-test
   ```
5. **junkyard:** Remove it:
   ```
   rm /junk/storage/smb-test
   ```
6. **junkyard:** No SELinux denials. Expect no output:
   ```
   sudo ausearch -m avc -ts recent | grep smbd
   ```
7. **macbook:** Finder, ⌘K: `smb://junkyard.<domain>/media`.
8. **macbook:** Read-only. Expect `Read-only file system` or `Permission
   denied`:
   ```
   touch /Volumes/media/smb-test
   ```
9. **macbook:** The other four (emulation, syncthing, bittorrent, kiwix)
   connect the same way with ⌘K. Each opens without asking for the
   password again.

### 19.3 Mounting at login

Not part of this play: the macbook isn't managed by Ansible. The dotfiles
repo's `host-macbook` package has `~/.local/bin/junkyard-mount` and the
LaunchAgent `local.junkyard-mount` (at login, then every minute): when
junkyard answers on 445 it mounts any of the six shares that isn't mounted,
by the short name `junkyard`, with the password from the login keychain;
otherwise it does nothing. Tested 2026-12-15 over WireGuard: off and on
again, the shares came back by themselves.

The keychain keeps a password per server name, so `junkyard` needs its own
entry, apart from one saved for the full name: the first mount by the short
name asks once (tick "Remember this password in my keychain"). A share
mounted by hand under the full name shows as a second server in Finder's
sidebar; the script leaves it alone (it counts as mounted), so eject it
once and the script mounts it by the short name.
