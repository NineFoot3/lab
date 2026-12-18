# runbook-data-disks

## Purpose

Connecting the data drives to a junkyard built by [runbook-junkyard](runbook-junkyard.md).
This runbook starts where that one ends: ZFS installed, no pool, and the boot check
alerting "Pool junk is not imported" at every boot. It ends with the pool imported at
boot, every client backing up and mounting, and the off-site copy running.

How to read the steps, the placeholders, and where Ansible runs:
[README](README.md#reading-the-runbooks).

```mermaid
graph LR
    A[Path A: existing pool] --> F[Finish F1–F4]
    B[Path B: new pool] --> F
    F -->|pool was lost| R[F5: restore from off-site]
    F -->|otherwise| G[F6–F9]
    R --> G
```

## Pick one path, then do the Finish

| Are you adding | Go here | Description |
|---|---|---|
| an existing pool? | [Path A](#path-a-existing-pool) | The data drives and the pool are fine; the OS around them was rebuilt |
| a new pool? | [Path B](#path-b-new-pool) | New drives: a first build, or the pool is lost (then the Finish includes a restore from the off-site box) |

None of these fit? See [upkeep](upkeep.md): one drive failed but the pool still runs
(degraded), adding a mirror pair to a running pool, and more.

---

## Path A: existing pool

> [!NOTE]
> This path is **data-safe/non-destructive**

Below, `junk-<X>` and `junk-<Y>` are the pool's two drives, by the names on their trays
and in lab-private `docs/junkyard-drives.md` (today `junk-a` and `junk-b`).

### A1. Plug the drives back in

**On junkyard:**

1. `sudo systemctl poweroff`

**On junkyard (hardware):**

2. Unplug the power cord.
3. Connect each drive to **its old SATA port** (lab-private `docs/junkyard-drives.md`):
   smartd's config names the drives by port.
4. Power cord in, then boot into the BIOS.

**On junkyard (BIOS):**

5. Both drives listed, SATA mode AHCI. Save and exit.

**On junkyard (console):**

6. Watch, don't type: the boot disk unlocks by itself. Nothing asks for the data drives
   (they have no crypttab lines yet).

**On junkyard:**

7. `lsblk -o NAME,SIZE,MODEL,FSTYPE,PARTLABEL,SERIAL`. Expect each drive with one
   partition, `crypto_LUKS`, partition labels `junk-<X>` and `junk-<Y>`, and the serials
   from the record.

**Done when:** every drive shows up with its own name and serial.

New hardware: smartd names the drives by `/dev/disk/by-path`, which includes the SATA
controller's PCI address (`pci-0000:00:17.0-ata-5`), so the paths change.
`junkyard_smart_data_drives` and `junkyard_smart_boot_drive` in `host_vars/junkyard.yml`
then need the new paths (`ls -l /dev/disk/by-path/`), edited on the `junkyard-rebuild`
branch (`git switch junkyard-rebuild` first) and committed in F9. If they're wrong, F1's
play stops at `Refuse to continue with a missing drive path`.

### A2. A new LUKS keyfile

The old LUKS keyfile was on the old boot disk, and every drive still has it in keyslot 1.
The passphrase (keyslot 0) opens each drive, so the old keyfile's slot is killed and a new
keyfile takes its place.

**On junkyard:**

1. The passphrase still opens `junk-<X>` (Vaultwarden, "junkyard data disks (LUKS)"). No
   error means it's right:
   ```sh
   sudo cryptsetup open --test-passphrase /dev/disk/by-partlabel/junk-<X>
   ```
2. Same for `junk-<Y>`:
   ```sh
   sudo cryptsetup open --test-passphrase /dev/disk/by-partlabel/junk-<Y>
   ```
3. `junk-<X>`'s keyslots. Expect `0` and `1`:
   ```sh
   sudo cryptsetup luksDump /dev/disk/by-partlabel/junk-<X>
   ```
4. Same for `junk-<Y>`:
   ```sh
   sudo cryptsetup luksDump /dev/disk/by-partlabel/junk-<Y>
   ```
5. The keyfile's folder, root-only: `sudo install -d -m 0700 /etc/luks-keys`
6. The new keyfile, root-only from the start:
   ```sh
   sudo sh -c 'umask 077 && head -c 64 /dev/urandom > /etc/luks-keys/junk.key'
   ```
7. `sudo ls -lZ /etc/luks-keys`. Expect `-rw-------`, `root root`, `etc_t`, 64 bytes.
8. Remove the old keyfile's slot from `junk-<X>`. It asks `Enter any remaining
   passphrase:`: give the passphrase.
   ```sh
   sudo cryptsetup luksKillSlot /dev/disk/by-partlabel/junk-<X> 1
   ```
9. Same for `junk-<Y>`:
   ```sh
   sudo cryptsetup luksKillSlot /dev/disk/by-partlabel/junk-<Y> 1
   ```
10. Add the new keyfile to `junk-<X>` (asks for the passphrase):
    ```sh
    sudo cryptsetup luksAddKey /dev/disk/by-partlabel/junk-<X> /etc/luks-keys/junk.key
    ```
11. Same for `junk-<Y>`:
    ```sh
    sudo cryptsetup luksAddKey /dev/disk/by-partlabel/junk-<Y> /etc/luks-keys/junk.key
    ```
12. `junk-<X>`'s keyslots again. Expect `0` and `1`:
    ```sh
    sudo cryptsetup luksDump /dev/disk/by-partlabel/junk-<X>
    ```
13. Same for `junk-<Y>`:
    ```sh
    sudo cryptsetup luksDump /dev/disk/by-partlabel/junk-<Y>
    ```

**Done when:** each drive has keyslots 0 (the passphrase) and 1 (the new keyfile).

Why kill before add: the new keyfile lands in slot 1, the same layout as before, and the
old keyfile's slot never stays behind. It's safe because steps 1 and 2 proved the
passphrase first.

### A3. Open and import

**On junkyard:**

1. Open `junk-<X>` with the new keyfile:
   ```sh
   sudo cryptsetup open --key-file /etc/luks-keys/junk.key /dev/disk/by-partlabel/junk-<X> junk-<X>
   ```
2. Same for `junk-<Y>`:
   ```sh
   sudo cryptsetup open --key-file /etc/luks-keys/junk.key /dev/disk/by-partlabel/junk-<Y> junk-<Y>
   ```
3. `hostid`. Expect `73b8a4fa`.
4. `sudo zpool import`, with no name: it only lists. Expect `junk`, `state: ONLINE`, the
   mirror with `junk-<X>` and `junk-<Y>`, and **no** line saying it was last accessed by
   another system.
5. `sudo zpool import junk`
6. `zpool status junk`. Expect `ONLINE`, and `0 0 0` errors on every line.
7. `zfs list -o name,mounted`. Expect `junk` itself `no` and every dataset (13 today)
   `yes`.
8. `ls -l /etc/zfs/zpool.cache`. It exists now: the next boot imports from it.

**Done when:** the pool is `ONLINE` and every dataset is mounted.

If step 4 says the pool was last used by another system, the hostid differs: stop and
check step 3. Use `zpool import -f` only once you're sure no other machine has these
drives. Never `zpool create` on this path.

Then: [Finish](#finish).

---

## Path B: new pool

> [!CAUTION]
> This path is **DATA DESTRUCTIVE**. Only take this path if you're fine with every drive it touches being wiped.

Below, `<by-id-X>` and `<by-id-Y>` are the new drives' full `/dev/disk/by-id/` paths (B1),
and `junk-<X>` and `junk-<Y>` the names they get (B3). `<by-id-X>` is the drive that
becomes `junk-<X>`.

### B0. Only if junkyard's OS is fine: clear the lost pool

Skip this after runbook-junkyard: a new OS has no trace of the old pool. When only the
drives died and the OS still runs, what's left of the old pool has to go first, or B7's
`zpool create junk` refuses (a pool named `junk` still exists). Below, `<old-name>` is each
old drive's name (`junk-a`, ...).

**Not tested:** the order of these steps hasn't been tried on a real lost pool.

**On junkyard:**

1. `zpool list`. Is `junk` still listed (`FAULTED`, `UNAVAIL`, ...)? If not, skip to
   step 3.
2. `sudo zpool export junk`. If it refuses: `sudo zpool export -f junk`.
3. `ls /dev/mapper/`. Any old drive still open (`<old-name>`)?
4. For each one: `sudo cryptsetup close <old-name>`
5. `sudo nvim /etc/crypttab`: delete the old drives' lines (`<old-name> UUID=...`). Keep
   the boot disk's line (`luks-...`). By hand, because the play only adds crypttab lines
   (`state: present`): it never removes one.

**Done when:** `zpool list` shows no pool and `/etc/crypttab` has only the boot disk's
line.

The old drives also leave `junkyard_data_luks` in `host_vars`: B6 replaces them with the
new ones.

### B1. Install the drives

**On junkyard:**

1. `sudo systemctl poweroff`

**On junkyard (hardware):**

2. Unplug the power cord. (Old, dead drives still in? Take them out.)
3. The drives into the case's drive trays.
4. SATA data cables. Ports: **SATA5 and SATA6**, the right-hand pair. **Never SATA8**: it
   stops working if an M.2 SATA SSD goes in M2_2 (lab-private `docs/junkyard-drives.md`).
5. SATA power cables.
6. Power cord in, then boot into the BIOS.

**On junkyard (BIOS):**

7. Both drives listed, SATA mode AHCI. Save and exit.

**On junkyard:**

8. The drives' by-id paths. Use the lines without `-part`. Pick which drive is
   `<by-id-X>` and which `<by-id-Y>`:
   ```sh
   ls -l /dev/disk/by-id/ | grep ata-
   ```
9. `<by-id-X>`'s serial matches its label:
   ```sh
   sudo smartctl -i <by-id-X>
   ```
10. Same for `<by-id-Y>`:
    ```sh
    sudo smartctl -i <by-id-Y>
    ```

**Done when:** every drive is listed with the serial printed on its label.

### B2. Burn-in

[upkeep: Burn in a new drive](upkeep.md#burn-in-a-new-drive). Destructive, about 4 days;
do it inside the seller's return window. Come back here when both drives are clean.

### B3. Names and passphrase

The names: the next unused letters, never reused
([design: Pool](design.md#pool)). On a first build that's `junk-a` and
`junk-b`. After a lost pool, `junk-a` and `junk-b` are taken: the new drives are `junk-c`
and `junk-d`. From here on, put each drive's letter in `junk-<X>` and `junk-<Y>`, lowercase
as in the real names (`junk-c`).

**On phone or desk (Vaultwarden):**

1. The data drives' passphrase: one for all data drives. Reuse "junkyard data disks
   (LUKS)" if it exists. A first build: generate one (6 words or more) and save it under
   that name.

**On paper:**

2. A first build: write it down, kept with the boot disk's.

### B4. Partition and format

`<by-id-X>` and `<by-id-Y>` are full paths, never `/dev/sd…`: the kernel hands those letters
out at each boot, in whatever order it finds the drives. And never anything `nvme`.

**On junkyard:**

1. No burn-in still running. Expect no output: `pgrep -a badblocks`
2. Every disk with its serial. Expect the new drives with no partitions under them and
   `FSTYPE` empty. Note which `sd…` has which serial:
   ```sh
   lsblk -o NAME,SIZE,MODEL,FSTYPE,PARTLABEL,SERIAL
   ```
3. The by-id paths again. Each ends in the serial; its arrow (`-> ../../sd…`) must match
   step 2:
   ```sh
   ls -l /dev/disk/by-id/ | grep ata-
   ```
4. `<by-id-X>` once more, pasted in full. It must point at the `sd…` that step 2 showed
   with that drive's serial, never at anything `nvme`:
   ```sh
   ls -l <by-id-X>
   ```
5. Partition `<by-id-X>`. **This erases the drive, and `-s` means nobody asks first:**
   ```sh
   sudo parted -s <by-id-X> mklabel gpt mkpart junk-<X> 1MiB 100%
   ```

   | Part | What it does |
   |---|---|
   | `-s` | `--script`: parted asks no questions. Steps 2 to 4 are the "are you sure?" |
   | `mklabel gpt` | Writes a new, empty GPT partition table. The destructive part |
   | `mkpart junk-<X>` | One partition. On GPT the word after `mkpart` is its name: `/dev/disk/by-partlabel/junk-<X>` |
   | `1MiB 100%` | From 1 MiB (aligned to the 4 KiB sectors) to the end of the disk |

6. Same check for `<by-id-Y>` (it must point at the other `sd…`):
   ```sh
   ls -l <by-id-Y>
   ```
7. Partition `<by-id-Y>`:
   ```sh
   sudo parted -s <by-id-Y> mklabel gpt mkpart junk-<Y> 1MiB 100%
   ```
8. One partition each, with the right name under the right serial:
   ```sh
   lsblk -o NAME,SIZE,PARTLABEL,SERIAL
   ```
9. Format `junk-<X>`. Type `YES`, then the passphrase twice. `--sector-size 4096` matches
   the drives' physical sectors and the pool's `ashift=12`; the rest are the defaults
   (AES-XTS, 512-bit key, argon2id). From here on, the `by-partlabel` paths: they can only
   name the right partition.
   ```sh
   sudo cryptsetup luksFormat --type luks2 --sector-size 4096 --label junk-<X> /dev/disk/by-partlabel/junk-<X>
   ```
10. Same for `junk-<Y>`:
    ```sh
    sudo cryptsetup luksFormat --type luks2 --sector-size 4096 --label junk-<Y> /dev/disk/by-partlabel/junk-<Y>
    ```
11. The passphrase opens `junk-<X>`. No error means it's right:
    ```sh
    sudo cryptsetup open --test-passphrase /dev/disk/by-partlabel/junk-<X>
    ```
12. Same for `junk-<Y>`:
    ```sh
    sudo cryptsetup open --test-passphrase /dev/disk/by-partlabel/junk-<Y>
    ```

**Done when:** both partitions are LUKS2 and the passphrase opens both.

### B5. The LUKS keyfile

**On junkyard:**

1. `sudo ls -l /etc/luks-keys/junk.key`. Came through B0 (the OS is fine)? It exists:
   keep it and skip to step 4. After runbook-junkyard: `No such file`.
2. The folder, root-only: `sudo install -d -m 0700 /etc/luks-keys`
3. The keyfile, root-only from the start:
   ```sh
   sudo sh -c 'umask 077 && head -c 64 /dev/urandom > /etc/luks-keys/junk.key'
   ```
4. `sudo ls -lZ /etc/luks-keys`. Expect `-rw-------`, `root root`, `etc_t`, 64 bytes.
5. Add the keyfile to `junk-<X>` (asks for the passphrase):
   ```sh
   sudo cryptsetup luksAddKey /dev/disk/by-partlabel/junk-<X> /etc/luks-keys/junk.key
   ```
6. Same for `junk-<Y>`:
   ```sh
   sudo cryptsetup luksAddKey /dev/disk/by-partlabel/junk-<Y> /etc/luks-keys/junk.key
   ```
7. Check `junk-<X>`: `Label: junk-<X>`, keyslots `0` and `1`, and `sector: 4096 [bytes]`
   under `Data segments`. Note the `UUID:` line for B6:
   ```sh
   sudo cryptsetup luksDump /dev/disk/by-partlabel/junk-<X>
   ```
8. Same for `junk-<Y>`:
   ```sh
   sudo cryptsetup luksDump /dev/disk/by-partlabel/junk-<Y>
   ```

**Done when:** both drives show keyslots 0 and 1.

### B6. Open, label, record

**On junkyard:**

1. Open `junk-<X>` with the keyfile (no prompt):
   ```sh
   sudo cryptsetup open --key-file /etc/luks-keys/junk.key /dev/disk/by-partlabel/junk-<X> junk-<X>
   ```
2. Same for `junk-<Y>`:
   ```sh
   sudo cryptsetup open --key-file /etc/luks-keys/junk.key /dev/disk/by-partlabel/junk-<Y> junk-<Y>
   ```
3. Each drive's name next to its serial:
   ```sh
   lsblk -o NAME,SERIAL,PARTLABEL <by-id-X> <by-id-Y>
   ```

**On junkyard (hardware):**

4. Label each tray with its name, next to the serial label.

**On desk:**

5. lab-private `docs/junkyard-drives.md`: each drive's row: name, serial, SATA port, date
   added, New (`yes` or `no`), Hours and Max temp (from the burn-in, upkeep's steps 4 and
   6). Commit and push.
6. In `~/git/lab`, onto the rebuild branch **before** editing `host_vars` (with an
   uncommitted edit, `git switch` refuses to change branches):
   - after runbook-junkyard: `git switch junkyard-rebuild` (its section 9 made it);
   - came through B0 (the OS is fine): `git switch main && git pull`, then
     `git switch -c junkyard-rebuild`.
7. `ansible/host_vars/junkyard.yml`, every variable that names a drive:
   - `junkyard_data_luks`: each new drive's name and its LUKS UUID from B5. The old
     drives come out;
   - `junkyard_smart_data_drives`: each drive's `/dev/disk/by-path` port
     (`ls -l /dev/disk/by-path/`) and its `long_test_day`;
   - `junkyard_smart_boot_drive`: only if the hardware is new.

   Don't commit yet (F9).

**Done when:** both are open as `/dev/mapper/junk-<X>` and `/dev/mapper/junk-<Y>`, the trays
are labeled, and the record is committed.

### B7. Create the pool

Made by hand on the two LUKS2 devices, never on the raw drives: ZFS only ever sees
`/dev/mapper/junk-<X>` and `/dev/mapper/junk-<Y>`. The pool is always named `junk`: the play
and every client expect it. The options and why: [design: Pool](design.md#pool).

**On junkyard:**

1. `hostid`. Expect `73b8a4fa`.
2. `zpool list`. Expect `no pools available`.
3. The dry run. `-n` only prints the layout it would create: `junk`, then `mirror`, then
   `junk-<X>` and `junk-<Y>` under it. Nothing is written:
   ```sh
   sudo zpool create -n -o ashift=12 -o autoexpand=on -O compression=lz4 -O atime=off -O xattr=sa -O acltype=posixacl -O dnodesize=auto -O normalization=formD -O canmount=off junk mirror /dev/mapper/junk-<X> /dev/mapper/junk-<Y>
   ```
4. Create it: the same without `-n`. No output means it worked. If it says a device is in
   use or has a filesystem on it, **stop**: never add `-f` without knowing why.
   ```sh
   sudo zpool create -o ashift=12 -o autoexpand=on -O compression=lz4 -O atime=off -O xattr=sa -O acltype=posixacl -O dnodesize=auto -O normalization=formD -O canmount=off junk mirror /dev/mapper/junk-<X> /dev/mapper/junk-<Y>
   ```
5. `zpool status junk`. Expect `ONLINE` for `junk`, `mirror-0` and both drives, with
   `0 0 0` errors.
6. `zpool get ashift,autoexpand junk`. Expect `12` and `on`.
7. The root dataset's properties. Expect the values from
   [design: Pool](design.md#pool) and `utf8only on`:
   ```sh
   zfs get compression,atime,xattr,acltype,dnodesize,normalization,utf8only,canmount,mountpoint junk
   ```
8. `ls -l /etc/zfs/zpool.cache`. It exists: the next boot imports from it.

**Done when:** all of the above match.

Then: [Finish](#finish). After a lost pool, the Finish includes the restore (F5).

---

## Finish

Both paths. junkyard's side first, then the other hosts.

### F1. The rest of the play

No `--skip-tags` now. What runbook-junkyard skipped runs here: storage (crypttab,
zfs-dracut, the ARC cap), the Borg accounts, the datasets, snapshots, NFS, Samba,
monitoring and the off-site copy.

> [!TIP]
> Reminder: run each play with `--check --diff` first. Read the diff, and check that the
> PLAY RECAP shows `failed=0`. Then run the same line without them.

**On desk:**

1. junkyard's play, all of it:
   ```sh
   ansible-playbook playbooks/junkyard.yml
   ```
   The dry run, Path A: the crypttab lines, zfs-dracut, the import drop-ins, the ARC cap,
   the Borg accounts, sanoid, NFS, Samba, monitoring and the off-site copy. The datasets
   came with the pool, so they're unchanged, except `SELinux label for the pool's files`:
   the rule is new to this OS. Path B: the datasets are created too.

   The real run: `Rebuild every initramfs` changed, then the initramfs check passes (it
   also checks the LUKS keyfile isn't in the initramfs). On Path A, `Apply the label`
   walks the whole pool: seconds, and it changes no file's label. The last task, `The key
   to add on the off-site box`, prints an SSH public key (`ssh-ed25519 AAAA...`): F4 uses
   it.
2. The same line once more. Expect `changed=0`.

**Done when:** step 2 shows `changed=0`.

If it stops at `Refuse to continue with a missing drive path`, a drive's port differs from
`junkyard_smart_data_drives` in `host_vars/junkyard.yml` (A1's note, or B6 step 7).

### F2. Reboot test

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

4. Both drives opened: a `crypt` device under each partition:
   ```sh
   lsblk -o NAME,TYPE,PARTLABEL /dev/disk/by-partlabel/junk-<X> /dev/disk/by-partlabel/junk-<Y>
   ```
5. `zpool status junk`. Expect `ONLINE`.
6. `zfs list -o name,mounted`. Expect every dataset `yes`.
7. `systemctl status junkyard-boot-check.service`. Expect `status=0/SUCCESS`: no boot
   check alert this time.
8. `systemctl --failed`. Expect `0 loaded units listed`.
9. `cat /sys/module/zfs/parameters/zfs_arc_max`. Expect `8589934592` (8 GiB, the ARC cap).

**Done when:** the drives opened and the pool imported with no typing, and nothing failed.

### F3. Checks on junkyard

**On junkyard:**

1. The datasets' top folders. Expect `public_content_rw_t` on every line, `richard richard`
   and `drwxr-xr-x` on the shared ones, and each `backups/<host>` owned by its Borg account
   with `drwx------`:
   ```sh
   ls -ldZ /junk /junk/* /junk/backups/*
   ```
2. `systemctl list-timers sanoid.timer`. Expect a `NEXT` time within 15 minutes.
3. Path A: the old snapshots are there:
   ```sh
   zfs list -t snapshot -o name,creation -r junk | tail
   ```
   Path B: take the first ones now (`sudo systemctl start sanoid.service`), then the same
   list shows `_hourly`, `_daily` and `_weekly` snapshots.
4. The exports. Expect one line per dataset with its hosts' addresses, `all_squash`, and
   `xprtsec=mtls` for every client except HA's:
   ```sh
   sudo exportfs -v
   ```
5. Listening on 2049, and nothing on 111 (no NFSv3). Expect a `:2049` line and no `:111`:
   ```sh
   sudo ss -tlnp | grep -E ':(2049|111) '
   ```
6. `systemctl is-active zfs-zed smartd junkyard-smart-alert.path`. Expect `active` three
   times.
7. The scrub's `NEXT` on the 1st of next month, the health check's within the hour:
   ```sh
   systemctl list-timers zfs-scrub-monthly@junk.timer junkyard-health.timer
   ```
8. `getent passwd borg-pi4`. Expect uid and gid 851, home `/`.
9. The refquotas. Expect one per `backups/<host>`, and `none` on `junk/backups` itself:
   ```sh
   zfs get -r -o name,value refquota junk/backups
   ```
10. `sudo ss -tlnp | grep smbd`. Expect only `:445` lines.

**Done when:** each matches.

The deeper tests (every alert path, a practice restore, NFS from desk with and without
TLS) are in [upkeep: Drills](upkeep.md#drills).

### F4. The off-site box: junkyard's new SSH key

F1 made junkyard a new SSH key pair for the off-site copy, `/root/.ssh/offsite`. Its public
half goes onto the box's sub-account, and the old junkyard's comes off. Below, `<account>`
and `<box>` are the sub-account and the box (`private_offsite_user` and
`private_offsite_host` in lab-private). `<main-account>` is the box's main account, and
`<sub-account-folder>` is the sub-account's home as the main account's sftp sees it (both
in Vaultwarden, with their passwords).

Came through B0 (the OS is fine)? junkyard's SSH key pair is the same one: skip to F5.

**On junkyard:**

1. Add the new SSH public key on the sub-account. Not through the web console: its key
   list is the main account's, and the sub-account only reads `.ssh/authorized_keys` in
   its own home. The box's `install-ssh-key` logs in once with the sub-account's password
   (Vaultwarden; reset it in the console if it's lost) and adds the key without removing
   others. Expect `Key No. 1 (ssh-ed25519 junkyard offsite) was installed in RFC4716
   format`, then the same `in OpenSSH format`:
   ```sh
   sudo sh -c 'ssh -p 23 -o UserKnownHostsFile=/root/.ssh/offsite.known_hosts -o StrictHostKeyChecking=yes -o PubkeyAuthentication=no <account>@<box> install-ssh-key < /root/.ssh/offsite.pub'
   ```
2. Log in with the new SSH key, the way the copy does. Expect no password prompt, and on a
   rebuild `borg-mirror` and `homeassistant` in the list:
   ```sh
   sudo sftp -P 23 -i /root/.ssh/offsite -o IdentitiesOnly=yes -o UserKnownHostsFile=/root/.ssh/offsite.known_hosts <account>@<box> <<< 'ls'
   ```
   - `Permission denied (publickey,password)`: the key isn't in the sub-account's
     `authorized_keys` (step 1).
   - `Host key verification failed`: the box answered with another host key than the
     pinned one. Stop, and compare its fingerprint with the one in lab-private's comment
     before changing anything.
3. `cat /root/.ssh/offsite.pub`: the new SSH public key, to tell it apart in step 6.

**On desk:**

4. In your home directory, not inside a repo (the file holds SSH public keys), fetch the
   sub-account's `authorized_keys` from the **main** account (the box's shell can't edit
   files). Its password is in Vaultwarden:
   ```sh
   sftp -P 23 <main-account>@<box> <<< 'get <sub-account-folder>/.ssh/authorized_keys'
   ```
5. `nvim authorized_keys`
6. Delete the old junkyard's SSH public key. The box stores each key twice, so it's two
   entries, and both carry the same `junkyard offsite` comment as the new one: tell them
   apart by the long base64 part, which isn't step 3's. Delete both:
   - the four-line block from `---- BEGIN SSH2 PUBLIC KEY ----` to
     `---- END SSH2 PUBLIC KEY ----` (RFC4716 format);
   - the one `ssh-ed25519 ... junkyard offsite` line (OpenSSH format).

   Save. What's left: the new SSH public key's block and line, and any other key's.
7. Put it back:
   ```sh
   sftp -P 23 <main-account>@<box> <<< 'put authorized_keys <sub-account-folder>/.ssh/authorized_keys'
   ```
8. `rm authorized_keys`

**On junkyard:**

9. Step 2 again. Expect it still logs in.
10. Path A, and Path B on a first build: the copy's dry run. Expect, for each host, `---
    <host> ---`, a few changed files, the stats, and no `ERROR`:
    ```sh
    sudo /usr/local/libexec/junkyard-offsite --dry-run --itemize-changes
    ```
    Path B after a lost pool: skip this. With no repos yet, it reports an `ERROR` per host
    and sends nothing.

**Done when:** the new SSH key logs in, and the old SSH public key is gone from the
sub-account's `authorized_keys`, in both formats.

Removing a key in the web console doesn't remove it from the box: only step 6 does.

### F5. Pool lost: restore from the off-site box

Only for Path B after a lost pool.

What comes back: the Borg repos (`borg-mirror/<host>/borg` on the box) and Home
Assistant's backup tarballs (`homeassistant/`). **What isn't on the box is gone:** media,
storage, emulation, syncthing and the rest of the pool have no copy anywhere yet.

Never `borg init` a host whose repo is on the box, and keep the off-site timer stopped
until the restore is checked. The daily 06:30 copy runs with `--delete-after`: after a
`borg init` by hand, the next run would shrink the box's copy to that new, empty repo.
(On empty folders it only reports errors and sends nothing.)

**On junkyard:**

1. Stop the off-site timer: `sudo systemctl stop junkyard-offsite.timer`
2. Each host's repo, back from the box, with the copy's own SSH options (the pinned host
   key, root's SSH key). One host at a time: pi4, nuc, techtop, deck, desk.
   ```sh
   sudo rsync -rlt -h --partial --info=progress2 -e "ssh -p 23 -i /root/.ssh/offsite -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/root/.ssh/offsite.known_hosts" <account>@<box>:borg-mirror/<host>/borg/ /junk/backups/<host>/borg/
   ```
3. Each repo's owner back to its Borg account:
   ```sh
   sudo chown -R borg-<host>:borg-<host> /junk/backups/<host>/borg
   ```
4. The SELinux labels: `sudo restorecon -R /junk/backups`
5. Home Assistant's tarballs:
   ```sh
   sudo rsync -rlt -h --partial --info=progress2 -e "ssh -p 23 -i /root/.ssh/offsite -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/root/.ssh/offsite.known_hosts" <account>@<box>:homeassistant/ /junk/backups/homeassistant/
   ```
6. Their owner, as HA writes them: `sudo chown 1000:1000 /junk/backups/homeassistant/*.tar`
7. Their mode: `sudo chmod 0644 /junk/backups/homeassistant/*.tar`
8. Each repo looks like a Borg repo: a `config` file and a `data/` folder.
   ```sh
   sudo ls /junk/backups/*/borg
   ```
9. Start the off-site timer again: `sudo systemctl start junkyard-offsite.timer`

**Done when:** every host's repo is back with its owner, and the timer is running.

`-t` keeps the files' times, so the next 06:30 copy sends nothing back that hasn't changed.

### F6. The Borg clients

Every client pins junkyard's SSH host key for its backups, and junkyard's is new.
`borg.yml` reads the new one over Ansible's own connection.

Came through B0 (the OS is fine)? The host key is the same: skip to step 3.

> [!TIP]
> Reminder: run each play with `--check --diff` first. Read the diff, and check that the
> PLAY RECAP shows `failed=0`. Then run the same line without them.

**On desk:**

1. Borg on pi4 first. The dry run: junkyard's line in the client's known_hosts changed,
   and the client's SSH public key written to `/etc/ssh/lab-borg-keys/borg-pi4` on
   junkyard:
   ```sh
   ansible-playbook playbooks/borg.yml --limit pi4
   ```
2. The same line for nuc, techtop, deck and desk, one host at a time (`--limit nuc`,
   ...).

**On each Borg client (pi4, nuc, techtop, deck, desk):**

3. One backup by hand, through the wrapper the unit runs. Expect `0`:
   ```sh
   sudo /usr/local/bin/borg-backup.sh; echo $?
   ```

**Done when:** every client wrote one backup to junkyard.

**After F5's restore only,** step 3 fails on each client with "Cache, or information
obtained from the security directory is newer than repository" (exit 64). The restored
repo is older than what the client last saw, and Borg refuses that on purpose. On that
client:

**Not tested:** this fix is from Borg 1.4's source; it hasn't been tried on a real
restore.

4. Find the repo's folder in Borg's security directory. The folder name is `<repo-id>`:
   ```sh
   sudo sh -c 'grep -l junkyard /root/.config/borg/security/*/location'
   ```
5. Remove that folder and the repo's cache:
   ```sh
   sudo rm -r /root/.config/borg/security/<repo-id> /root/.cache/borg/<repo-id>
   ```
6. Step 3 again. Expect `0`.

### F7. NFS over TLS

junkyard's TLS private key is new, so its certificate is too. The CA on desk is the same.

Came through B0 (the OS is fine)? Nothing changed here: skip to F9.

> [!TIP]
> Reminder: run each play with `--check --diff` first. Read the diff, and check that the
> PLAY RECAP shows `failed=0`. Then run the same line without them.

**On desk:**

1. NFS over TLS, with no `--limit`. The dry run: junkyard gets a new TLS private key and
   certificate; the CA and the other hosts are unchanged:
   ```sh
   ansible-playbook playbooks/nfs-tls.yml
   ```
2. The same line once more. Expect `changed=0`.
3. `ls /mnt/junk/emulation`: desk's mount works again.

**Done when:** desk lists the folder. The other clients recover by themselves
(`shares-recovery`, with "recovered" alerts).

### F8. Samba and the macbook

**On junkyard:**

1. richard's Samba password: the one in Vaultwarden, so the macbook's keychain still
   matches:
   ```sh
   sudo smbpasswd -a richard
   ```

**On macbook:**

2. Within a minute or two, `mount -t smbfs` lists all six shares: the LaunchAgent
   reconnects by itself.

**Done when:** all six are mounted.

### F9. Commit `host_vars` and merge the rebuild branch

One branch per rebuild: `junkyard-rebuild`. This runbook's `host_vars` changes (new drives,
a changed port) go on it, and it's merged once.

**On desk:**

1. In `~/git/lab`: `git switch junkyard-rebuild` (already checked out after B6).
2. Commit `ansible/host_vars/junkyard.yml`, if it changed.
3. Push the branch.
4. Merge it in Forgejo's web UI.
5. `git switch main && git pull`

**Done when:** `git status` on `main` is clean and `git diff origin/main` shows nothing.

## End

**junkyard is back** when the pool imports by itself at boot, every client's Borg backup
and NFS mount work, the macbook has its shares, and the 06:30 off-site copy says OK the
next morning.

**The next morning, on junkyard:**

1. The 06:30 off-site copy. Expect `off-site copy OK` at the end (a failed run would also
   have sent a Pushover):
   ```sh
   sudo journalctl -u junkyard-offsite --since today --no-pager
   ```
