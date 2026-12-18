# junkyard upkeep

Keeping junkyard running once it's built: what to type, and what to expect.
Building or rebuilding it: [runbook-junkyard](runbook-junkyard.md), then
[runbook-data-disks](runbook-data-disks.md). Why things are the way they are:
[design.md](design.md). How to read the steps, the placeholders, and where Ansible runs:
[README](README.md#reading-the-runbooks).

## Contents

- [Lifting the kernel hold](#lifting-the-kernel-hold)
- [Re-binding Clevis](#re-binding-clevis)
- [Trouble](#trouble): [Locked out of SSH](#locked-out-of-ssh),
  [Boot stops in emergency mode](#boot-stops-in-emergency-mode)
- [Replacing the NFS CA](#replacing-the-nfs-ca)
- [Drive work](#drive-work): [Install a new drive](#install-a-new-drive),
  [Burn in a new drive](#burn-in-a-new-drive), [Prepare a new drive](#prepare-a-new-drive),
  [Replace a failed drive](#replace-a-failed-drive), [Add a mirror pair](#add-a-mirror-pair)
- [Drills](#drills): [Reboot](#reboot), [Tang down](#tang-down),
  [Tang's packets lost](#tangs-packets-lost), [kdump](#kdump),
  [Restore a file from a snapshot](#restore-a-file-from-a-snapshot),
  [NFS: who gets in](#nfs-who-gets-in), [Every alert path](#every-alert-path)

---

## Lifting the kernel hold

Why the hold exists: [design: OS and ZFS](design.md#os-and-zfs).

**When:** OpenZFS publishes kmods for a newer RHEL minor, or a newer ZFS
version for the current one. `zfs-kmod-watch.timer` checks every Monday and
sends a "ZFS hold can be lifted" Pushover, every week until it's done. Steps 1
and 2 below are the same check by hand.

**Never** run `zpool upgrade` right after a lift. New feature flags stop the
older module from importing the pool, which rules out rolling back. Wait a few
weeks.

**On junkyard:**

1. Show which kernel the repo's newest kmod is built for (read-only):
   ```sh
   dnf -q --disableexcludes=main repoquery --repo zfs-kmod -l --latest-limit 1 kmod-zfs | grep -o '/lib/modules/[^/]*' | sort -u
   ```
2. Show which kernel the installed kmod is built for:
   ```sh
   rpm -ql kmod-zfs | grep -o '/lib/modules/[^/]*' | sort -u
   ```
   If steps 1 and 2 match, and `dnf -q --disableexcludes=main check-update kmod-zfs`
   lists nothing, there's nothing to lift. Stop here.
3. Preview the upgrade (`--assumeno` changes nothing):
   ```sh
   sudo dnf --disableexcludes=main --setopt=strict=False --assumeno upgrade 'kernel*' 'kmod-zfs*' zfs 'zfs-*' 'libzfs*' 'libzpool*' 'libnvpair*' 'libuutil*' python3-pyzfs
   ```
4. Check the preview. The new `kernel-core` must be from the **same** minor as step 1
   (both `el10_N`). If RHEL is already a minor further, **stop**: the newest kernel would
   have no ZFS module. That case needs a specific older kernel and isn't covered here.
5. Note the new `kernel-core` version from the preview, plus `.x86_64` (for example
   `6.12.0-264.20.1.el10_3.x86_64`).

**On desk:**

6. Make a branch:
   ```sh
   git switch main && git pull && git switch -c zfs-lift-<minor>
   ```
7. Set `junkyard_boot_kernel` in `ansible/host_vars/junkyard.yml` to the version from
   step 5: `nvim ansible/host_vars/junkyard.yml`
8. Lift. It refuses if a pool is unhealthy, scrubbing or resilvering. It upgrades the held
   packages, checks the new kernel has a zfs module matching zfs userland, and sets it as
   the default:
   ```sh
   ansible-playbook playbooks/junkyard.yml --tags zfs_upgrade
   ```

**On junkyard:**

9. Reboot: `sudo systemctl reboot`
10. Check the kernel is the new one: `uname -r`
11. Check the module and userland match: `zfs version`
12. Check the pool imported and is healthy: `zpool status`

**On desk:**

13. Check the whole play is clean. Expect no changes:
    ```sh
    ansible-playbook playbooks/junkyard.yml --check --diff
    ```
14. Commit, push, open the PR, merge.

**If ZFS doesn't load after the reboot:** the boot disk is XFS, so the box
still boots and SSH works; only the pool isn't imported. The data is safe.
Roll back. The order matters: dnf won't remove the kernel that's running,
and the play refuses to pin a kernel without a zfs module, so the old kernel
is booted first by hand (step 1 is an exception to "no hand changes"; step 7
confirms the repo and the host agree again).

**On junkyard:**

1. Make the old kernel (the previous `junkyard_boot_kernel`) the default:
   ```sh
   sudo grubby --set-default /boot/vmlinuz-<old version>
   ```
2. Reboot into it (no ZFS yet, that's expected): `sudo systemctl reboot`
3. Find the lift's transaction ID: `sudo dnf history list`
4. Undo it. The old kmod comes from OpenZFS's per-minor directory (replace `10.N` with the
   old minor, for example `10.2`):
   ```sh
   sudo dnf --disableexcludes=main --repofrompath=zfs-kmod-old,http://download.zfsonlinux.org/epel/10.N/kmod/x86_64/ --setopt=zfs-kmod-old.gpgcheck=1 --setopt=zfs-kmod-old.gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-openzfs-el-10 history undo <ID>
   ```
5. Load the module and import the pool: `sudo modprobe zfs && sudo zpool import -a`

**On desk:**

6. Delete the lift branch without merging, then switch back to `main`:
   ```sh
   git switch main && git branch -D zfs-lift-<minor>
   ```
7. Check the play agrees. Expect no changes:
   ```sh
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```

**Done when (junkyard):** `zfs version` shows matching versions and `zpool status` shows the
pool ONLINE.

## Re-binding Clevis

A BIOS update or a TPM clear changes what the TPM measures (PCR 7), so the
TPM half of the binding stops working: the passphrase prompt stays up even
though Tang is fine. The data is safe; the passphrase still works.

**On junkyard (console):**

1. Type the LUKS passphrase.

**On desk:**

2. Log in: `ssh junkyard`

**On junkyard:**

3. Find the binding's slot (the number before `: sss`):
   ```sh
   sudo clevis luks list -d /dev/nvme0n1p3
   ```
4. Re-seal it to the current PCR 7 (replace `1` with step 3's slot). If it can't unlock the
   old binding, it asks for the LUKS passphrase:
   ```sh
   sudo clevis luks regen -d /dev/nvme0n1p3 -s 1
   ```

**On desk:**

5. Run the play. It changes nothing, and its unlock test proves the new binding works:
   ```sh
   ansible-playbook playbooks/nbde.yml
   ```

**On junkyard:**

6. Reboot and watch the console, as in [Drills: Reboot](#reboot).

**Done when:** a reboot needs no typing again.

Other cases:

- **Tang moved (new host, IP or port):** the play refuses to bind over an
  sss binding that names a different URL. Remove the old one with
  `sudo clevis luks unbind -d /dev/nvme0n1p3 -s <slot>` (asks to confirm;
  the passphrase slot stays), then `ansible-playbook playbooks/nbde.yml`.
- **nuc lost:** restore `/srv/tang` from nuc's Borg onto the new Tang host,
  on the same IP and port, then `ansible-playbook playbooks/nbde.yml`. Until then, type the passphrase.
- **Rotating Tang's keys:** not planned. It means `tangd-rotate-keys` on nuc,
  `clevis luks regen` on junkyard, then deleting the old (hidden) keys.

## Trouble

### Locked out of SSH

The play checks login three times and stops before the next risky step, so
this should not happen. If it does:

**On junkyard (console: monitor + keyboard):**

1. Log in as `richard` with the password. Console login doesn't use sshd. Without a
   monitor: Cockpit (`https://junkyard-pit.<domain>`, password login, **Terminal** page)
   works too, as long as Cockpit's own firewall rule and nuc's Caddy are fine. Cockpit
   needs `/home` mounted (without it, it gives a 500 error); use the console then.
2. Open SSH in the firewall until the next reload (runtime only; the saved config is
   unchanged): `sudo firewall-cmd --add-service=ssh`
3. Move the hardening drop-in aside:
   ```sh
   sudo mv /etc/ssh/sshd_config.d/00-lab-hardening.conf /root/
   ```
4. Reload sshd: `sudo systemctl reload sshd`

**On desk:**

5. Fix the cause in the repo (usually `private_ssh_authorized_keys` in lab-private, or
   `junkyard_fw_rich_rules`).
6. Run `ansible-playbook playbooks/junkyard.yml --check --diff`, then
   `ansible-playbook playbooks/junkyard.yml`. That puts the drop-in back the managed way.

**On junkyard (console):**

7. Drop the runtime firewall opening: `sudo firewall-cmd --reload`

Steps 2 to 4 are an emergency exception to "no hand edits". Steps 6 and 7 undo them.

**Done when (desk):** `ssh junkyard true` works, and `ansible-playbook playbooks/junkyard.yml --check` shows no changes.

### Boot stops in emergency mode

Usually a mount from fstab failed. The root account is disabled, which
blocks the normal emergency login, so the GRUB step below allows it.

**On junkyard (console):**

1. At the GRUB menu, select the default entry and press `e`.
2. At the end of the line starting with `linux`, add a space and then:
   `systemd.setenv=SYSTEMD_SULOGIN_FORCE=1`
3. Boot with Ctrl-x. Type the LUKS passphrase if asked. At the emergency prompt, press
   Enter for a root shell.
4. List what failed: `systemctl --failed`
5. Check fstab. Expect `0 parse errors, 0 errors`; anything else names the bad line:
   `findmnt --verify`
6. Read the log of the failed unit from step 4 (replace the name):
   ```sh
   journalctl -b -u home.mount --no-pager | tail -20
   ```

The fix depends on what step 4 to 6 show. A wrong fstab line comes from the
play: fix it in the repo. To boot meanwhile, put `#` in front of the bad line
(`nano /etc/fstab`) and reboot (`systemctl reboot`); the next `ansible-playbook playbooks/junkyard.yml`
puts the line back. That's an emergency exception to "no hand edits".

The GRUB change in step 2 lasts for one boot only.

**Done when (desk):** `ssh junkyard` works, and `ansible-playbook playbooks/junkyard.yml --check`
shows no changes.

## Replacing the NFS CA

When the weekly alert says the CA has under 180 days left, or if its key
(`~/.local/share/lab-ca/nfs/ca.key` on desk) may have leaked. The play
notices certificates signed by another CA and re-signs them all; mounts
already open keep their connection, new ones use the new certificates.

**On desk:**

1. Move the old CA aside:
   ```sh
   mv ~/.local/share/lab-ca/nfs ~/.local/share/lab-ca/nfs.old-$(date +%F)
   ```
2. Dry run. Expect the CA play to make a new key, and every host's
   `CA certificate on the host` and `Host certificate` to change:
   ```sh
   ansible-playbook playbooks/nfs-tls.yml --check --diff
   ```
3. The real run:
   ```sh
   ansible-playbook playbooks/nfs-tls.yml
   ```
4. Test a mount as in [Drills: NFS: who gets in](#nfs-who-gets-in), steps 1 to 8.
5. If the old key may have leaked, delete it now; otherwise once
   the new CA has worked for a while:
   ```sh
   rm -r ~/.local/share/lab-ca/nfs.old-*
   ```

If a certificate doesn't change in step 2, force every host to re-sign:
`ansible-playbook playbooks/nfs-tls.yml -e nfs_tls_force_renew=true`.

## Drive work

On a running pool. A new pool, or a rebuild around the existing one:
[runbook-data-disks](runbook-data-disks.md).

Below, `<by-id-X>` is a new drive's full `/dev/disk/by-id/` path, `<serial-X>` its serial,
and `junk-<X>` the name it gets. With a second new drive: `<by-id-Y>`, `<serial-Y>`,
`junk-<Y>`. Every drive's name, serial and port is in lab-private `docs/junkyard-drives.md`,
and on its tray.

Never point a command at `/dev/sd…`: the kernel hands those letters out at each boot, in
whatever order it finds the drives. And never at anything `nvme`.

**Ports:** SATA7 is the only free one on the board. SATA8 is never used: it stops working
when an M.2 SATA SSD goes in M2_2 (`docs/junkyard-drives.md`). Past SATA7: an ASM1166 card
([design: Hardware](design.md#hardware)). Fitting the card isn't written yet.

**Not tested:** apart from the burn-in, none of the drive work has been done on junkyard.
Read each Expect before going on.

### Install a new drive

The pool is offline while junkyard is off: NFS clients wait, and catch up when it's back.
Outside 04:00 to 06:59 (backups, then the off-site copy).

**On junkyard:**

1. `sudo systemctl poweroff`

**On junkyard (hardware):**

2. Unplug the power cord.
3. The drive into a free tray.
4. A SATA data cable to a free port (Ports, above).
5. A SATA power cable.
6. Power cord in, then boot into the BIOS.

Two drives: steps 3 to 5 for each.

**On junkyard (BIOS):**

7. The new drive is listed, SATA mode AHCI. Save and exit.

**On junkyard:**

8. The by-id paths. The new drive is the line without `-part` whose serial isn't in
   `docs/junkyard-drives.md`: that's `<by-id-X>`:
   ```sh
   ls -l /dev/disk/by-id/ | grep ata-
   ```
9. `sudo smartctl -i <by-id-X>`. The serial matches the drive's label.
10. Nothing on it. Expect no partitions and `FSTYPE` empty (a pool drive shows a `junk-…`
    partition with `crypto_LUKS`):
    ```sh
    lsblk -o NAME,SIZE,FSTYPE,PARTLABEL,SERIAL <by-id-X>
    ```

Two drives: steps 9 and 10 for `<by-id-Y>` too.

**Done when:** each new drive is listed with the serial on its label, and has nothing on it.

### Burn in a new drive

About 4 days: a SMART long test
(about a day on 16 TB), `badblocks` (a write pass and a read pass, about 22 hours each on
16 TB), a second long test. Do it inside the seller's return window. Two drives run at
once; with one drive, skip the steps for `<by-id-Y>`.

- **A new drive:** steps 1 to 19, the SMART baseline, a long test and badblocks. The
  second long test and the comparison (steps 20 to 27) are optional.
- **A refurbished drive:** every step.

Either way, the drive record gets its power-on hours (step 4) and lifetime max temperature
(step 6), in the Hours and Max temp columns.

> [!CAUTION]
> `badblocks -w` **overwrites the whole drive**. Only ever give it a `<by-id-X>` path that
> [Install a new drive](#install-a-new-drive) (or runbook-data-disks B1) checked. Never
> `/dev/sd…`, never a pool drive, never the NVMe.

**On junkyard:**

1. `mkdir -p ~/burnin`
2. `<by-id-X>`'s full SMART report, before:
   ```sh
   sudo smartctl -x <by-id-X> > ~/burnin/<serial-X>-1-before.txt
   ```
3. Same for `<by-id-Y>`:
   ```sh
   sudo smartctl -x <by-id-Y> > ~/burnin/<serial-Y>-1-before.txt
   ```
4. `sudo smartctl -A <by-id-X>`. Expect `Reallocated_Sector_Ct`, `Current_Pending_Sector`
   and `Offline_Uncorrectable` at `0`. Note `Power_On_Hours` (refurbished drives often
   show tens of thousands).
5. `sudo smartctl -A <by-id-Y>`, the same.
6. The lifetime temperatures. Note the max from the `Lifetime Min/Max Temperature` line:
   `sudo smartctl -l scttempsts <by-id-X>`
7. The same for `<by-id-Y>`: `sudo smartctl -l scttempsts <by-id-Y>`
8. `sudo smartctl -t long <by-id-X>`. It runs inside the drive, and prints how long it
   takes (about a day).
9. `sudo smartctl -t long <by-id-Y>`

**On junkyard, after the time step 8 printed:**

10. `sudo smartctl -l selftest <by-id-X>`. Expect `Completed without error` on the top
   line. Still running: check again later. Anything else: stop, the drive goes back.
11. `sudo smartctl -l selftest <by-id-Y>`, the same.
12. `tmux new -s burnin`. tmux keeps the runs going if SSH drops.
13. In window 0, `<by-id-X>`'s write and read pass. `-b 4096` is required: with the
    default block size, a 16 TB drive has too many blocks for badblocks (over about
    17.5 TB, use `-b 8192`). `-t random` writes one random pattern and reads it back. Bad
    blocks go in the `-o` file:
    ```sh
    sudo badblocks -wsv -b 4096 -t random -o ~/burnin/<serial-X>-badblocks.txt <by-id-X>
    ```
14. A second window (Ctrl-b, then c), then `<by-id-Y>`'s:
    ```sh
    sudo badblocks -wsv -b 4096 -t random -o ~/burnin/<serial-Y>-badblocks.txt <by-id-Y>
    ```
15. A third window (Ctrl-b, then c), then the temperatures every 10 minutes. Keep them
    under about 50 °C (the drives' limit is 55 °C); if they climb past that, improve the
    case's airflow before going on. One drive: leave out the part from `;`:
    ```sh
    sudo watch -n 600 "smartctl -A <by-id-X> | grep -i temperature; smartctl -A <by-id-Y> | grep -i temperature"
    ```
16. Detach: Ctrl-b, then d.

**On junkyard, about 2 days later:**

17. `tmux attach -t burnin`. Expect each badblocks window to end with `Pass completed, 0
    bad blocks found. (0/0/0 errors)`.
18. `tmux kill-session -t burnin`
19. `cat ~/burnin/*-badblocks.txt`. Expect no output: no bad blocks.
20. `sudo smartctl -t long <by-id-X>`, the second long test.
21. `sudo smartctl -t long <by-id-Y>`

**On junkyard, about a day later:**

22. `sudo smartctl -l selftest <by-id-X>`. Expect `Completed without error` on the top line.
23. `sudo smartctl -l selftest <by-id-Y>`, the same.
24. `<by-id-X>`'s report, after:
    ```sh
    sudo smartctl -x <by-id-X> > ~/burnin/<serial-X>-2-after.txt
    ```
25. Same for `<by-id-Y>`:
    ```sh
    sudo smartctl -x <by-id-Y> > ~/burnin/<serial-Y>-2-after.txt
    ```
26. `<by-id-X>`'s counters, before against after:
    ```sh
    diff <(grep -E 'Reallocated|Pending|Offline_Uncorrectable|CRC' ~/burnin/<serial-X>-1-before.txt) <(grep -E 'Reallocated|Pending|Offline_Uncorrectable|CRC' ~/burnin/<serial-X>-2-after.txt)
    ```
27. Same for `<by-id-Y>`:
    ```sh
    diff <(grep -E 'Reallocated|Pending|Offline_Uncorrectable|CRC' ~/burnin/<serial-Y>-1-before.txt) <(grep -E 'Reallocated|Pending|Offline_Uncorrectable|CRC' ~/burnin/<serial-Y>-2-after.txt)
    ```

Reading steps 26 and 27:

- No output: nothing changed. Good.
- `Reallocated_Sector_Ct`, `Current_Pending_Sector` or `Offline_Uncorrectable` went up:
  the drive is failing. Return it.
- Only `UDMA_CRC_Error_Count` went up: the cable or the connection, not the drive. Reseat
  or replace the SATA cable.

**Done when:** every long test reads `Completed without error`, badblocks found 0 bad
blocks, and the counters didn't grow. Then back to where you came from: runbook-data-disks
B3, [Replace a failed drive](#replace-a-failed-drive) or
[Add a mirror pair](#add-a-mirror-pair).

### Prepare a new drive

One burned-in drive becomes `junk-<X>`: partitioned, LUKS2, the LUKS keyfile added, open,
labeled and recorded. With two drives, do the whole section once for each (the second time
with `<by-id-Y>` and `junk-<Y>`). The `host_vars` edit comes after, in the section that
sent you here.

The name: the next unused letter, never reused ([design: Pool](design.md#pool)).
`docs/junkyard-drives.md` lists every name ever used, removed drives too. Put the letter in
`junk-<X>`, lowercase as in the real names (`junk-c`).

**On junkyard:**

1. No burn-in still running. Expect no output: `pgrep -a badblocks`
2. Every disk with its serial. Expect the new drive with no partitions and `FSTYPE` empty,
   and note its `sd…`. The pool's drives show `junk-…` partitions: never those.
   ```sh
   lsblk -o NAME,SIZE,MODEL,FSTYPE,PARTLABEL,SERIAL
   ```
3. `ls -l <by-id-X>`. It must point at the `sd…` that step 2 showed with the new drive's
   serial.
4. Partition it. **This erases the drive, and `-s` means nobody asks first.** What each
   part does: runbook-data-disks B4.
   ```sh
   sudo parted -s <by-id-X> mklabel gpt mkpart junk-<X> 1MiB 100%
   ```
5. One partition, named `junk-<X>`, under the new drive's serial:
   ```sh
   lsblk -o NAME,SIZE,PARTLABEL,SERIAL <by-id-X>
   ```
6. Format it. Type `YES`, then the data drives' passphrase twice (Vaultwarden, "junkyard
   data disks (LUKS)": the same one for every data drive). From here on, the
   `by-partlabel` path: it can only name this partition.
   ```sh
   sudo cryptsetup luksFormat --type luks2 --sector-size 4096 --label junk-<X> /dev/disk/by-partlabel/junk-<X>
   ```
7. Add the LUKS keyfile (asks for the passphrase):
   ```sh
   sudo cryptsetup luksAddKey /dev/disk/by-partlabel/junk-<X> /etc/luks-keys/junk.key
   ```
8. Expect `Label: junk-<X>`, keyslots `0` and `1`, and `sector: 4096 [bytes]` under `Data
   segments`. Note the `UUID:` line:
   ```sh
   sudo cryptsetup luksDump /dev/disk/by-partlabel/junk-<X>
   ```
9. Open it with the LUKS keyfile (no prompt):
   ```sh
   sudo cryptsetup open --key-file /etc/luks-keys/junk.key /dev/disk/by-partlabel/junk-<X> junk-<X>
   ```
10. Its port: note the line without `-part` that points at step 2's `sd…`. On the board,
    `pci-0000:00:17.0-ata-<n>` is SATA`<n>`:
    ```sh
    ls -l /dev/disk/by-path/
    ```

**On junkyard (hardware):**

11. Label the tray `junk-<X>`, next to the serial label.

**On desk:**

12. lab-private `docs/junkyard-drives.md`: the new drive's row: name, serial, port, date
    added, New (`yes` or `no`), Hours and Max temp (from the burn-in, steps 4 and 6).
    Commit and push.

**Done when:** `/dev/mapper/junk-<X>` exists, the tray is labeled, and the record is pushed.

### Replace a failed drive

When ZED says a drive faulted or was removed, or smartd says one is failing. This is one
drive of a mirror: the other still has everything. Both drives of a mirror gone means the
pool is lost: runbook-data-disks, Path B.

Below, `junk-<F>` is the failed drive, and `<failed>` is how `zpool status` names it (step
1). If the failed drive still runs, leave it connected until step 10: the resilver then
reads from both. A free port (SATA7) lets the new drive go in beside it. With no free
port, take the failed drive out in Install a new drive, step 3: the pool runs on one drive
until the resilver ends. While `junk-<F>` is gone and its crypttab line is still there
(step 11 removes it), each boot waits about 90 s for it, then goes on (not tested).

The new drive gets the full burn-in all the same. Until the resilver ends, that mirror has
one copy of everything, and the burn-in adds about 4 days to that; a failing drive usually
lasts that long, so leave it connected if it still runs. A spare that's already burned in
skips the wait.

If the new drive is bigger, the pool only grows once both drives of that mirror are
(`autoexpand=on`).

**On junkyard:**

1. `zpool status junk`. Note the failed drive: under `mirror-<n>`, `FAULTED`, `UNAVAIL`,
   `REMOVED`, or with errors. That's `<failed>`: `junk-<F>`, or, if the drive is gone, a
   long number with `was /dev/mapper/junk-<F>` beside it.
2. Then, in order: [Install a new drive](#install-a-new-drive),
   [Burn in a new drive](#burn-in-a-new-drive), [Prepare a new drive](#prepare-a-new-drive).
   Back here when `/dev/mapper/junk-<X>` is open.
3. The replace. ZFS copies the mirror onto `junk-<X>` (the resilver), then drops
   `<failed>` by itself. No output means it started. `no such device in pool`: give
   `<failed>` as `/dev/mapper/junk-<F>`. `device is too small`: the new drive is smaller
   than the old, even by a little, and can't go in this mirror.
   ```sh
   sudo zpool replace junk <failed> /dev/mapper/junk-<X>
   ```
4. `zpool status junk`. Expect `resilver in progress` with an estimate, and `replacing-<n>`
   holding `<failed>` and `junk-<X>`.
5. Wait for ZED's Pushover that the resilver finished. Hours, on a full drive.
6. `zpool status junk`. Expect `ONLINE` on every line, `junk-<X>` in the mirror,
   `<failed>` gone, and `resilvered ... with 0 errors`.

If the failed drive is still connected:

7. `sudo cryptsetup close junk-<F>`
8. Only if it leaves the house (a return, an RMA): wipe its LUKS keyslots, so nothing on it
   opens again, not even with the passphrase. Type `YES`:
   ```sh
   sudo cryptsetup erase /dev/disk/by-partlabel/junk-<F>
   ```
9. `sudo systemctl poweroff`

**On junkyard (hardware):**

10. Unplug the power cord, take the failed drive out, power cord back in, power on.

**On junkyard:**

11. `sudo nvim /etc/crypttab`: delete `junk-<F>`'s line. By hand, because the play only
    adds crypttab lines (`state: present`): it never removes one.

**On desk:**

12. In `~/git/lab`, a branch:
    ```sh
    git switch main && git pull && git switch -c junkyard-replace-junk-<F>
    ```
13. `nvim ansible/host_vars/junkyard.yml`:
    - `junkyard_data_luks`: `junk-<F>`'s line out; `junk-<X>` in, with its LUKS UUID
      (Prepare a new drive, step 8);
    - `junkyard_smart_data_drives`: in `junk-<F>`'s entry (its port in
      `docs/junkyard-drives.md`; SATA`<n>` is `...-ata-<n>`), the path becomes `junk-<X>`'s
      port (Prepare a new drive, step 10). Keep its `long_test_day`.

> [!TIP]
> Reminder: run each play with `--check --diff` first. Read the diff, and check that the
> PLAY RECAP shows `failed=0`. Then run the same line without them.

**On desk, still:**

14. junkyard's play:
    ```sh
    ansible-playbook playbooks/junkyard.yml
    ```
    Expect `Data drives in crypttab` (`junk-<X>`), and, if the port changed, `smartd.conf`
    and `Restart smartd`. Nothing else.
15. The same line once more. Expect `changed=0`.

**On junkyard:**

16. [Drills: Reboot](#reboot). Expect every data drive opened, `junk-<X>` among them.

**On desk:**

17. Commit `ansible/host_vars/junkyard.yml`, push the branch, merge it in Forgejo's web UI,
    then `git switch main && git pull`.
18. lab-private `docs/junkyard-drives.md`: `junk-<F>`'s row gets the date removed, and why.
    Commit and push.

**Done when:** `zpool status junk` shows every drive `ONLINE`, the reboot test passed, and
both repos are pushed.

### Add a mirror pair

Two new drives become a second mirror in `junk`, and the pool grows by one drive's size.
It needs two free ports: today that means the ASM1166 card first (Ports, above).

Check the dry run (step 3) before the real one. A drive added without the word `mirror`
holds part of the pool's data with no second copy.

**On junkyard:**

1. In order: [Install a new drive](#install-a-new-drive) (both drives),
   [Burn in a new drive](#burn-in-a-new-drive) (both at once), then
   [Prepare a new drive](#prepare-a-new-drive) for each: `junk-<X>` and `junk-<Y>`, the next
   two unused names. Back here when both are open.
2. `zpool status junk`. Expect `ONLINE`, no errors, and no scrub or resilver running.
3. The dry run. `-n` only prints the layout it would make: the old `mirror-0`, and a new
   `mirror` with `junk-<X>` and `junk-<Y>`. Nothing is written. `ashift` is set for good per
   mirror, so it's given here and not left to a default:
   ```sh
   sudo zpool add -n -o ashift=12 junk mirror /dev/mapper/junk-<X> /dev/mapper/junk-<Y>
   ```
4. The real one: the same without `-n`. No output means it worked. If it says a device is
   in use, **stop**: never add `-f` without knowing why.
   ```sh
   sudo zpool add -o ashift=12 junk mirror /dev/mapper/junk-<X> /dev/mapper/junk-<Y>
   ```
5. `zpool status junk`. Expect `mirror-0` and `mirror-1`, every line `ONLINE`.
6. `sudo zdb -C junk | grep ashift`. Expect `ashift: 12` once per mirror.
7. `zpool list -v junk`. Expect `SIZE` up by about one drive.

**On desk:**

8. In `~/git/lab`, a branch:
   ```sh
   git switch main && git pull && git switch -c junkyard-add-mirror
   ```
9. `nvim ansible/host_vars/junkyard.yml`:
   - `junkyard_data_luks`: `junk-<X>` and `junk-<Y>`, with their LUKS UUIDs (Prepare a new
     drive, step 8);
   - `junkyard_smart_data_drives`: both new ports (Prepare a new drive, step 10), each with
     a `long_test_day` no other drive uses, the two on different days, and away from the
     scrub on the 1st.

> [!TIP]
> Reminder: run each play with `--check --diff` first. Read the diff, and check that the
> PLAY RECAP shows `failed=0`. Then run the same line without them.

**On desk, still:**

10. junkyard's play:
    ```sh
    ansible-playbook playbooks/junkyard.yml
    ```
    Expect `Data drives in crypttab` (the two new drives), `smartd.conf` and `Restart
    smartd`. Nothing else.
11. The same line once more. Expect `changed=0`.

**On junkyard:**

12. [Drills: Reboot](#reboot). Expect all four data drives opened.

**On desk:**

13. Commit `ansible/host_vars/junkyard.yml`, push the branch, merge it in Forgejo's web UI,
    then `git switch main && git pull`.

**Done when:** `zpool status junk` shows both mirrors `ONLINE` after the reboot, and the
branch is merged.

## Drills

Tests that prove a safety net still works. None of them changes anything for good. Each
says when it's worth running; beyond that, now and then.

### Reboot

A shutdown lets go of the pool, the boot disk unlocks without typing, the data drives open
and the pool imports. After drive work, a hold lift, or a change to `nbde.yml` or the
`storage` role.

**On junkyard:**

1. `sudo systemctl reboot`

**On junkyard (console):**

2. Watch the shutdown: done in seconds, with no repeating `Disassembling device-mapper
   devices` lines. Then the boot disk unlocks by itself, and nothing asks for the data
   drives. (The lines repeat? Let the watchdog reset it, and don't reboot again until
   it's looked at.)

**On desk:**

3. `ssh junkyard`

**On junkyard:**

4. Every data drive opened: a `crypt` device under each `junk-…` partition:
   ```sh
   lsblk -o NAME,TYPE,PARTLABEL
   ```
5. `zpool status junk`. Expect `ONLINE`.
6. `zfs list -o name,mounted`. Expect every dataset `yes`.
7. `systemctl status junkyard-boot-check.service`. Expect `status=0/SUCCESS`: no boot check
   alert.
8. `systemctl --failed`. Expect `0 loaded units listed`.

**Done when:** the drives opened and the pool imported with no typing, and nothing failed.

### Tang down

nuc is down while junkyard boots (after a power cut, nuc may come up later). Clevis keeps
asking Tang, so junkyard unlocks by itself once nuc is back. After a change to `nbde.yml`
or to Clevis. Keep a terminal open on nuc, and the console in front of you.

**On nuc:**

1. `sudo systemctl stop tangd.socket`

**On junkyard:**

2. `sudo systemctl reboot`

**On junkyard (console):**

3. Expect the passphrase prompt to stay. Wait two minutes, don't type.

**On nuc:**

4. `sudo systemctl start tangd.socket`

**On junkyard (console):**

5. Expect the prompt to go away by itself within seconds. Still there after three minutes:
   type the passphrase, and find out why. Until it's fixed, a nuc outage means a trip to
   the console.

**On desk:**

6. `ssh junkyard true`

**On junkyard:**

7. When it unlocked. Expect `Unlocked` about as long after `Link is Up` as Tang was down
   (minutes, not the usual second):
   ```sh
   sudo journalctl -b -o short-monotonic | grep -E 'Link is Up|Unlocked'
   ```

**Done when:** step 5 needed no typing, and junkyard is up.

### Tang's packets lost

A request to Tang that gets no answer at all, unlike Tang down's stopped socket, which
refuses at once. Clevis's curl gives up after 5 s and tries again (without that timeout,
a lost request waited about 2 minutes). After a change to `nbde.yml`'s curl settings. Keep a terminal open on nuc, and the console in
front of you.

**On nuc:**

1. Drop junkyard's packets to Tang (not saved: gone at nuc's next reboot, and removed in
   step 5):
   ```sh
   sudo iptables -I INPUT -s <junkyard-ip> -p tcp --dport 7500 -j DROP
   ```

**On junkyard:**

2. `sudo systemctl reboot`

**On junkyard (console):**

3. Expect the passphrase prompt to stay. Wait one minute, don't type.

**On nuc:**

4. `date`. Note the time.
5. Let the packets through again:
   ```sh
   sudo iptables -D INPUT -s <junkyard-ip> -p tcp --dport 7500 -j DROP
   ```

**On junkyard (console):**

6. Expect the prompt to go away within about 5 s.

**On junkyard:**

7. A try about every 5 s while Tang was blocked (`Error communicating`), then `Unlocked`
   soon after step 4's time:
   ```sh
   sudo journalctl -b -o short-iso --no-pager | grep -E 'Error communicating|Unlocked'
   ```

**Done when:** step 6 took seconds, not minutes.

### kdump

junkyard crashes on purpose. kdump's second kernel saves the crashed one's memory to
`/var/crash` and reboots, about 20 s from crash to the next boot, with nothing to type.
Then the normal boot unlocks as usual. After a change to kdump or the boot disk's
encryption. Outside 04:00 to 06:59, with the console in front of you.

**On junkyard:**

1. `sudo kdumpctl status`. Expect `Kdump is operational`.
2. `sudo kdumpctl test`. It asks to confirm: answer `y`. The SSH session dies.

**On junkyard (console):**

3. Watch, don't type for two minutes. Expect lines about `makedumpfile` and `saving
   vmcore`, a reboot by itself, then the usual unlock. A passphrase prompt that's still
   there after two minutes: type it, and note it. It stops with nothing happening: power
   it off and on.

**On desk:**

4. `ssh junkyard true`

**On junkyard:**

5. `sudo kdumpctl status`. Expect `Kdump is operational`, and `success` for the last test.
6. `sudo ls -la /var/crash/*/`. Expect one folder, with `vmcore` and `vmcore-dmesg.txt`.
7. The crash kernel's own log. Expect the `sysrq: Trigger a crash` line near the end:
   ```sh
   sudo sh -c 'tail -20 /var/crash/*/vmcore-dmesg.txt'
   ```
8. Delete the test dump (over 1 GB): `sudo sh -c 'rm -rf /var/crash/*'`

**Done when:** step 3 needed no typing, and the dump is deleted.

### Restore a file from a snapshot

A file comes back by copying it out of the dataset's hidden, read-only `.zfs/snapshot/`
folder. This uses a snapshot made by hand, which sanoid never prunes. After a change to
the `sanoid` role.

**On junkyard:**

1. A test file (no `sudo`): `echo practice > /junk/storage/restore-test`
2. `sudo zfs snapshot junk/storage@restore-test`
3. `rm /junk/storage/restore-test`
4. `ls /junk/storage/.zfs/snapshot/restore-test/`. Expect `restore-test`.
5. Copy it back:
   ```sh
   cp /junk/storage/.zfs/snapshot/restore-test/restore-test /junk/storage/
   ```
6. `cat /junk/storage/restore-test`. Expect `practice`.
7. `sudo zfs destroy junk/storage@restore-test`
8. `rm /junk/storage/restore-test`

**Done when:** step 6 printed `practice`, and the test snapshot and file are gone.

### NFS: who gets in

desk mounts with its certificate and writes, every write lands as 1000, and a mount
without a client certificate, or of a dataset desk isn't on the list for, is refused.
After `nfs-tls.yml` changes (a new CA, say) or an export change.

**On desk:**

1. `sudo mkdir /mnt/junk-test`
2. Mount `junk/emulation` over TLS, with desk's certificate:
   ```sh
   sudo mount -t nfs4 -o xprtsec=mtls junkyard.<domain>:/junk/emulation /mnt/junk-test
   ```
3. `findmnt /mnt/junk-test`. Expect `vers=4.2` and `xprtsec=mtls` in the options.
4. `touch /mnt/junk-test/nfs-test`
5. As root: `sudo touch /mnt/junk-test/nfs-root-test`

**On junkyard:**

6. Both belong to 1000, root's too (`all_squash`). Expect `1000 1000` on both lines:
   ```sh
   ls -ln /junk/emulation/nfs-test /junk/emulation/nfs-root-test
   ```

**On desk:**

7. `rm /mnt/junk-test/nfs-test /mnt/junk-test/nfs-root-test`
8. `sudo umount /mnt/junk-test`
9. Without TLS, as a machine with only desk's address would. Expect it to **fail** with
   `mount.nfs4: Operation not permitted`. If it mounts: **stop**, unmount, and check that
   `sudo exportfs -v` on junkyard shows `xprtsec=mtls`:
   ```sh
   sudo mount -t nfs4 junkyard.<domain>:/junk/emulation /mnt/junk-test
   ```
10. With TLS but no client certificate (`xprtsec=tls`: desk checks junkyard, but doesn't
    prove itself). Expect the same `Operation not permitted`:
    ```sh
    sudo mount -t nfs4 -o xprtsec=tls junkyard.<domain>:/junk/emulation /mnt/junk-test
    ```
11. A dataset desk isn't exported to, with its certificate. Expect `access denied by
    server`, and no mount:
    ```sh
    sudo mount -t nfs4 -o xprtsec=mtls junkyard.<domain>:/junk/backups/homeassistant /mnt/junk-test
    ```
    **Not tested:** this one hasn't been tried with TLS. If it mounts, unmount, and check
    `sudo exportfs -v` on junkyard: only HA's address should be on that line.
12. `sudo rmdir /mnt/junk-test`

**On junkyard:**

13. `journalctl -u tlshd -b --no-pager`. Expect only `Started`/`Stopped` lines and `Built
    from ktls-utils ...`: the play sets `loglevel=0`, so handshakes aren't logged. To watch
    them while debugging, raise `loglevel` in `/etc/tlshd.conf` by hand and restart
    `tlshd`; the next `nfs-tls.yml` run puts it back.
14. `sudo ausearch -m avc -ts today -c tlshd`. Expect `<no matches>`.

**Done when:** desk mounted and wrote with `xprtsec=mtls`, every write landed as 1000, and
steps 9 to 11 were refused.

### Every alert path

Each step ends with a Pushover from Junkyard Dawg. A quiet one (priority -1) makes no
sound: look in the app. The fault and the scrub use a throwaway pool made of two files, so
`junk` is never touched. After a change to the `monitoring` or `alerts` role, or to
Pushover.

**On junkyard:**

1. The test pool's files:
   ```sh
   sudo truncate -s 256M /var/tmp/zedtest-a /var/tmp/zedtest-b
   ```
2. The test pool (`cachefile=none`: never imported at boot; `-m none`: nothing mounted):
   ```sh
   sudo zpool create -o cachefile=none -m none zedtest mirror /var/tmp/zedtest-a /var/tmp/zedtest-b
   ```
3. A scrub; `-w` waits for it. Expect a quiet Pushover, `ZFS scrub_finish event for
   zedtest`, with `scrub repaired 0B ... with 0 errors`. (Not `junk`: its scrub takes
   hours, and runs on the 1st anyway.)
   ```sh
   sudo zpool scrub -w zedtest
   ```
   **Not tested:** the scrub was tested on `junk` while it was nearly empty, not on the
   test pool.
4. Fault one side (`-f` marks it `FAULTED`, as a dying drive would be). Expect a priority
   1 Pushover within seconds, `ZFS device fault for pool zedtest`:
   ```sh
   sudo zpool offline -f zedtest /var/tmp/zedtest-a
   ```
5. `sudo zpool destroy zedtest`
6. `sudo rm /var/tmp/zedtest-a /var/tmp/zedtest-b`

> [!TIP]
> Reminder: run each play with `--check --diff` first. Read the diff, and check that the
> PLAY RECAP shows `failed=0`. Then run the same line without them.

**On desk:**

7. smartd's path and the temperature notice, with two temporary settings: smartd sends a
   test alert per drive when it starts, and the notice limit drops to 25 °C:
   ```sh
   ansible-playbook playbooks/junkyard.yml --tags monitoring -e junkyard_smart_test=true -e junkyard_temp_notice=25
   ```
   Expect `smartd.conf` and the health script changed, then `Restart smartd`. Then a
   priority 0 Pushover per drive, `SMART EmailTest on` each `junk-…` and on `the boot
   SSD`. They prove the whole chain: smartd, its hook inside SELinux, the spool, the
   sender.

**On junkyard:**

8. `sudo ls /var/lib/smartmontools/alerts`. Expect no output: the spool emptied.
9. The health check, with the 25 °C limit. Expect a priority 0 Pushover per data drive,
   `junk-… at <n> °C` (none for a drive that's asleep):
   ```sh
   sudo systemctl start junkyard-health.service
   ```

**On desk:**

10. Back to the real settings. Expect `smartd.conf` and the health script changed again,
    `Restart smartd`, and no test alerts:
    ```sh
    ansible-playbook playbooks/junkyard.yml --tags monitoring
    ```

**On junkyard:**

11. The boot check, by hand (it also runs at every boot). Expect `status=0/SUCCESS` and no
    Pushover:
    ```sh
    sudo systemctl start junkyard-boot-check.service && systemctl status junkyard-boot-check.service --no-pager
    ```
12. `sudo ausearch -m avc -ts today -se fsdaemon_t`. Expect `<no matches>`: no SELinux
    denials for smartd.
13. `systemctl --failed`. Expect `0 loaded units listed`.

Step 9's temperature notices clear at the next hourly run. A Pushover that never comes:
`journalctl -u zfs-zed -b` (ZED), `journalctl -u smartd -u junkyard-smart-alert -b`
(smartd), `journalctl -u junkyard-health -b` (the health check).

**Done when:** every step's Pushover arrived at the right priority, the spool is empty,
there are no denials, and step 10 left the real settings.
