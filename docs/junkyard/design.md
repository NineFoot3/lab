# junkyard design

What was decided for junkyard, and why. The steps are in the
[runbook](runbook.md); the disk encryption has its own page,
[encryption.md](encryption.md). Dates mark when a decision was made.

## Hardware

| Part | Model | Notes |
|---|---|---|
| CPU | Intel i3-14100 | Stock (boxed) cooler. BIOS set to Boxed Cooler (runbook section 1) |
| Board | MSI PRO B760-P WIFI DDR4 | |
| RAM | 32 GB DDR4-3200, 2 sticks | Non-ECC. Memtest86+ ~20 passes clean |
| Boot | Samsung 970 PRO 512 GB (NVMe) | |
| Data | 2x Toshiba MG08ACA16TE 16 TB (refurbished) | SATA5 and SATA6. A ZFS mirror on LUKS2 |
| Case | Fractal Define 7 XL | Room for more mirror pairs |
| TPM | Intel PTT (firmware TPM 2.0) | One of the two Clevis pins for the boot disk (see Encryption) |

BIOS version: 1.I0 (2026-07-28)

More SATA later: an ASM1166 card (AHCI, in-kernel driver). **Not** an LSI
9211-8i: RHEL dropped SAS2008 support. Which onboard ports to use, and why
SATA8 goes last: runbook 7.1 step 1.

## Boot disk

Samsung 970 PRO, `nvme0n1`, as the installer made it (runbook section 2):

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

- The free space is for growing LVs and LVM practice. XFS **grows online**
  (`lvextend -r`, seconds, no unmount) but **can never shrink**. LVs grow by
  changing `junkyard_lvs` in the play, never by hand.
- The play mounts `/tmp` as tmpfs (4 GiB, `nodev,nosuid,noexec`) and `/home`
  with `nodev,nosuid`.
- **Never rename a mounted LV that fstab names.** systemd binds the mount to
  the device name: the rename unmounts it and ends every session using it.
  ([history](history.md), 2026-12-01.)
- An LV can only be created if the VG has free extents (`vgs`, column `VFree`).

## ZFS on RHEL

Decided 2026-11-30.

- OpenZFS's kABI-tracking kmod from the `zfs-kmod` repo, no DKMS.
- Secure Boot off: the kmod is unsigned, and signing it ourselves (MOK) was
  decided against. Why: [encryption.md](encryption.md#why-secure-boot-is-off).
- The boot disk is XFS, not ZFS: if ZFS ever fails to load, the box still
  boots and SSH still works; only the pool is missing.

**The kernel + ZFS hold.** The OpenZFS kmod is built for one RHEL minor
release's kernel ABI. The `zfs-kmod` repo URL (`epel/10/`) always serves the
newest minor OpenZFS supports, and RHEL ships kernels for the newest RHEL
minor. Between the two dates they don't match, and a kernel the kmod doesn't
support boots without ZFS. So the kernel and every ZFS package are excluded in
`dnf.conf` and only move together, on purpose, with the lift (upkeep.md, section 1). Everything
else keeps updating normally (`sudo dnf update` is always safe).

**The cost:** RHEL stops shipping kernels for the old minor when the new one
comes out. Until OpenZFS publishes kmods for it (usually weeks), junkyard runs
a kernel without new security fixes. Lift the hold soon after it's possible.

**Never** run `zpool upgrade` right after a lift. New feature flags stop the
older module from importing the pool, which rules out rolling back. Wait a few
weeks.

`zfs-kmod-watch.timer` checks every Monday and sends a Pushover while a lift
is possible.

## Encryption

**LUKS2 on every disk** (revised 2026-12-01). For a reader, with a table of
what it protects against: [encryption.md](encryption.md). The details:

- **Boot disk:** LUKS2 from the installer. Unlocked at boot by **Clevis** with
  an `sss` policy at threshold 2: **Tang on nuc AND the TPM2** (PCR 7). The
  passphrase stays as the fallback keyslot (Vaultwarden, paper, and
  `vault_junkyard_luks_passphrase` in junkyard's vault in lab-private, which
  the bind task needs).
- **Tang on nuc:** the Debian `tang` package (the `nbde_server` system role
  is RHEL-family only), socket-activated on **7500/tcp** (Caddy has 80), open
  to junkyard only. Keys in `/srv/tang` through a systemd drop-in, so nuc's
  Borg backs them up (it covers `/srv`, not `/var/lib/tang`).
- **Clevis on junkyard:** `clevis luks bind` in a task (the `nbde_client`
  role isn't used: it's built around Tang-only bindings), skipped if
  `clevis luks list` already shows the binding. The binding is pinned to
  Tang's signing-key thumbprint, read on nuc in the same run. The Tang URL
  uses nuc's IP, not its name. All in `nbde.yml`.
- **The initramfs network:** `clevis-dracut`, and `rd.neednet=1` plus a
  static `ip=` built into every initramfs (dracut `kernel_cmdline`), not
  DHCP. The running system keeps that network profile for the boot, so `ip=`
  carries the DNS server too. If junkyard's IP ever changes, change it in
  `nbde.yml` as well as on the UDM.
- **Data disks:** LUKS2 on each, unlocked from `/etc/crypttab` with a keyfile
  on the encrypted root. Each disk also has a passphrase keyslot as the
  fallback. ZFS sits on the `/dev/mapper` devices.
  - **A partition, not the whole disk:** a GPT table tells any tool or OS
    that the disk is in use, and gives a name without the serial
    (`by-partlabel`).
  - **One passphrase for all data drives**, not the boot disk's. It's the
    fallback if the keyfile is lost (say, the boot disk dies): Vaultwarden and
    paper. It isn't in the Ansible vault: nothing automated needs it.
  - **The keyfile** is 64 random bytes in `/etc/luks-keys/`, root-only. It
    only exists on junkyard; anyone who can read it already has the unlocked
    box. The play checks it, never creates it, and checks it's not in the
    initramfs.
  - **No wipe pass:** `badblocks` already filled the drives with random data,
    so used and unused space look the same.
  - **No header backups:** a damaged header loses one disk, and the mirror
    rebuilds it from the other.
  - **`crypttab` uses the LUKS UUIDs** (public, like the other disk UUIDs),
    never `by-id` paths: those contain the serials.
  - **ZFS native encryption was dropped:** it leaves dataset and snapshot
    names and sizes readable, its encrypted send/receive has had bugs, and its
    one advantage (raw encrypted sends offsite) isn't used, since Borg is the
    backup.
- **Re-binding** after a BIOS update, a CMOS reset or a TPM clear (PCR 7
  changes): upkeep.md, section 2.

### Boot time

How long the unlock takes depends on the network being ready fast. The
measurements: [history](history.md), 2026-12-02.

- **No DHCP:** the lease took 65 s in the initramfs, so `nbde.yml` sets a
  static `ip=`.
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
- If junkyard moves to another switch port, set that port the same way, or
  the boot goes back to about 40 s.
- Since 2026-12-14 junkyard is on the desk switch (USW Flex 2.5G 5), port 2,
  at 2.5 GbE. That port has STP off with Non-STP Loop Protection on instead
  of Edge: no listen-and-learn wait at all, and the loop protection still
  shuts the port if a loop shows up on it. junkyard showed up in UniFi about
  3 s after the cable went in. To check: `journalctl -b -o short-monotonic | grep -E 'enp2s0: Link is Up|Unlocked'`
  shows both times; they should be a couple of seconds apart.

### Drive names

For every data drive:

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

## Burn-in

Decided 2026-12-01: SMART long test, one random-pattern `badblocks` write +
read pass, SMART long test again. About 4 days, both drives at once, inside
the seller's return window. Steps: runbook section 7.

## Pool

`junk`: a mirror of the two 16 TB drives, on their LUKS2 devices
(`/dev/mapper/junk-a`, `/dev/mapper/junk-b`). Growing later: two more drives
through runbook section 8 (the next names), then
`zpool add junk mirror /dev/mapper/<name3> /dev/mapper/<name4>`.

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

The pool records the hostid (`junkyard_hostid` in the play, `73b8a4fa`): a
different one on import means `zpool import -f`.

**Releasing the pool at shutdown.** ZFS has to let go of `junk-a` and
`junk-b` before LUKS can close them. Nothing tells it to: a normal shutdown
never exports a pool, because an export also removes it from
`/etc/zfs/zpool.cache`, and the next boot wouldn't import it. Without help,
the close fails with "Device or resource busy" and dracut retries until the
hardware watchdog resets the box (10 minutes; [history](history.md),
2026-12-08). OpenZFS's `zfs-dracut` adds one step to dracut's last stage,
after root is unmounted: `zpool export -aF`. The `-F` lets go of the drives
without writing anything: the disks and the cache file stay as they are, so
the next boot imports as usual.

The rest of `zfs-dracut` is for ZFS on root and does nothing here, except
that it puts the two pool-import services into the initramfs. The drives are
still locked there, so a drop-in skips them inside it (`/etc/initrd-release`
only exists in the initramfs); after the switch to the real root they run as
before. It's pinned to the installed `zfs` version (the hold hides it from
dnf otherwise), and a hold lift upgrades it with the rest.

### ARC

Decided 2026-12-13, set 2026-12-14 (runbook 18): the ARC, ZFS's read cache
in RAM, is capped at 8 GiB (`junkyard_zfs_arc_max_gib`,
`/etc/modprobe.d/zfs.conf`). ZFS's default is half of RAM, 15.4 GiB of 30.8;
it was full on 2026-12-13. ARC memory counts as "used" (not as cache in
`free`'s sense) and ZFS gives it back slowly when something else needs RAM,
so the room is reserved up front for what's planned on this box:

| | GiB |
|---|---|
| ARC | 8 |
| RHEL itself | about 3 |
| IdM VM (phase 6) | 4 |
| Keycloak and Postgres (phase 7) | about 1.5 |
| Left over | about 14 |

**Why 8, on trial.** The range was 8 to 12. `arc_summary` on 2026-12-14,
after 5 days at the full 15.4 GiB (a week of bulk copying, so not typical):
86% of reads hit the cache; metadata 100%, and it took only about 1.2 GiB;
6.1 GiB of data had been read more than once. Of 7.2 million misses, only
44 thousand were **ghost hits** (reads of something the ARC had evicted,
which a bigger ARC would have caught): the misses were first-time reads,
which no cache size helps. So 8 should hold what's worth caching. A normal
week at 8 decides it: many ghost hits mean the extra 4 GiB would pay, and
the cap goes back to 12 (one variable, applied live).

The cap is a module option, so it's in the initramfs too (zfs-dracut loads
zfs there), and the play sets the live value through sysfs: no reboot
needed.

## Datasets

Decided 2026-12-09. A dataset is where a property changes: snapshots, which
hosts it's exported to, `recordsize`, the SELinux label. Every dataset draws
on the whole pool (no fixed sizes), so splitting costs no space. Moving files
**between** datasets is a copy and a delete, not a rename, so the boundaries
are set before the copy from landfill. Mountpoints are `/junk/<name>`.

| Dataset | Holds (from landfill) | Snapshots | Exported to |
|---|---|---|---|
| `junk/media` | `Storage/media/`: movies, TV, anime, YouTube, audiobooks, podcasts. `recordsize=1M` | none | techtop, deck, desk (NFS) |
| `junk/bittorrent` | `Storage/qbittorrent/` | none | techtop; desk read-only (NFS) |
| `junk/emulation` | Everything emulation: the ROM library (`library/`, from `media/games`), the front end's media (`media/`), desk's play set (`desk_roms/`) and its old Syncthing saves (`desk_syncthing_saves/`). Was `junk/games` until 2026-12-14 | `standard` | desk, deck (NFS) |
| `junk/tdarr` | Tdarr's `/temp` (today `media/tdarr_workshop`), **only if it stays on the NAS** | none | deck (NFS) |
| `junk/kiwix` | `Storage/kiwix/` | none | nuc; desk read-only (NFS) |
| `junk/storage` | `archive_work_through`, `os store`, `software store` | `standard` | desk (NFS); macbook (Samba) |
| `junk/syncthing` | Nothing: stays empty (nuc as a Syncthing source wasn't needed; decided 2026-12-14). Permissions not settled | `standard` | nuc, desk (NFS) |
| `junk/backups/<host>` | Each host's Borg repo, nothing else | `backups` | nothing: Borg over SSH |
| `junk/backups/homeassistant` | HA's backup tarballs (was `junk/homeassistant` until 2026-12-14) | `backups` | HA (NFS, from HAOS's network storage) |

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
- **emulation on its own** (renamed from games 2026-12-14): desk and deck run
  the emulators, so they get the export. desk plays from its own local disk
  (`data2`, so a game never loads over the network); junkyard holds the
  copy, which desk's Borg doesn't cover. The saves need snapshots, which
  media doesn't have; ROMs and scraped images rarely change, so the
  snapshots stay small. desk's folders keep their own names and layout
  (`desk_roms/`, `desk_syncthing_saves/`) beside `library/`: nothing is
  merged.
- **homeassistant on the `backups` template:** it holds nightly tarballs, not
  live data. Under `backups/` (renamed 2026-12-14), so every backup lives
  there. It's its own ZFS filesystem, and an NFS export never reaches past
  its own filesystem, so HA's IP-only export can't see the Borg repos next
  to it.
- **desk gets everything but the backups** (decided 2026-12-12): it's where
  everything is done, and it already mounts all of landfill. Read-only on
  bittorrent and kiwix: only qBittorrent and the ZIM updater should change
  those. Fixing something there by hand is done on junkyard itself, where
  `richard` is uid 1000 and so owns every file in the shared datasets. Not
  `backups/` (Borg over SSH only, and HA's backups: restores go through HA).

What the play sets (runbook section 10):

| Part | What the play does |
|---|---|
| Pool root | `setuid=off`, `devices=off`, inherited by every dataset: nothing on a data share should run as another user or act as a device |
| Datasets | `junk/<name>`, mounted at `/junk/<name>`; `recordsize=1M` on `media` only |
| Mounted check | Stops the play if a dataset isn't mounted, so the next tasks can't write into `/junk` on the root disk instead |
| SELinux | `/junk(/.*)?` labeled `public_content_rw_t`, the type for files that sharing services read and write. Left alone, `/junk` would be `etc_runtime_t` and each dataset `default_t` |
| Top folders | Owned by 1000:1000, mode 0755 (NFS squashes every write to 1000). `backups/<host>`: its Borg account `borg-<host>`, 0700 ([Borg](#borg)) |
| Relabel | `restorecon -R /junk`, only when the rule or a dataset is new |

Removing a dataset from the play's list never destroys it; that's only by hand.

## Snapshots

**sanoid** decides when to take snapshots and when to delete them. ZFS itself
only takes one when told (`zfs snapshot`) and never deletes one on its own.
sanoid is to ZFS what Snapper's timeline is to btrfs.

| Template | Hourly | Daily | Weekly | Monthly | For |
|---|---|---|---|---|---|
| `standard` | 24 | 7 | 4 | 0 | storage, syncthing, emulation (the same counts as desk's `/home` in Snapper) |
| `backups` | 0 | 7 | 4 | 0 | Borg repos and HA's backup tarballs (they change once a night) |
| none | | | | | media, bittorrent, tdarr, kiwix (see the dataset list) |

- **Installed from upstream**, pinned to a tag and its commit (`junkyard_sanoid_tag` and `junkyard_sanoid_commit` in the play), because neither EPEL 10 nor RHEL packages it. The play clones it to `/usr/local/src/sanoid` and copies the script to `/usr/local/sbin/sanoid`. Renovate offers new tags on the Dependency Dashboard (approval only); read upstream's `CHANGELIST` before approving.
- **Its own units**, modeled on upstream's Debian ones: a timer every 15 minutes runs `sanoid --cron` (take what's due, then prune what's past its count). A failed run alerts through `junkyard-alert@`. Most runs do nothing.
- **Times in UTC** (`TZ=UTC` in the unit, as upstream does): snapshot names like `autosnap_2026-12-10_00:00:01_hourly` are UTC, and the daily one is taken at 23:59 UTC. In local time, the repeated hour when DST ends would muddle which snapshot is newer. `zfs list -o creation` still shows local time.
- **Only its own snapshots are pruned:** sanoid deletes only `autosnap_*` snapshots past their count. One made by hand (`zfs snapshot junk/storage@before-cleanup`) stays until it's destroyed by hand.
- **Restoring a file:** every dataset has a hidden `.zfs/snapshot/<name>/` folder, read-only, with the whole dataset as it was. Copy the file back out. Over NFS the same folder is visible to clients. Rolling a whole dataset back (`zfs rollback`) is rarely what's wanted: it destroys everything newer.
- **What it costs:** a snapshot holds the blocks that changed or were deleted since it was taken. Deleting a big file from a snapshotted dataset frees no space until the last snapshot holding it expires (up to 4 weeks with these counts). That's the reason media and downloads get none.
- **Alerts when snapshots stop being taken:** `sanoid --monitor-snapshots` in the hourly health check ([Alerts and checks](#alerts-and-checks)). Copying snapshots to another drive (`zfs send`, or upstream's syncoid) belongs with [backing up junkyard itself](#backing-up-junkyard-itself).

## File sharing

Decided 2026-12-08: **NFS v4.2** for the Linux hosts, not SMB. landfill stays
on SMB, unchanged; clients mount both during the move, one folder at a time.

- Why: NFS passes the real uid through, so ownership is Linux's own. Over SMB the server only sees an account, so every client mount has to fake the owner (`uid=1000,gid=1000` in `shares.yml`) and every file on landfill belongs to one Synology account. NFSv4 also has locking built into the protocol (leases, so a dead client's locks expire), not SMB's oplocks (which landfill has turned off) or NFSv3's separate `lockd`.
- The weak spot: NFS believes the uid the client claims. So each dataset is exported only to the hosts that use it (by IP), with `all_squash,anonuid=1000,anongid=1000`: every write, root's included, lands as 1000:1000. The same "everything is 1000" rule as today, enforced by the server.
- NFSv4 only: 2049/tcp, no rpcbind and no v3. Clients use `hard` mounts (they wait out a junkyard restart instead of erroring). `shares.yml` gets NFS lines next to the CIFS ones.
- **Never a database on a share**, NFS or SMB: SQLite needs local locks and shared memory. App data stays in `/srv/containers` on each host, as today.
- Encrypted, and every client proves itself with a certificate: NFS over TLS (below). HA's export is the exception: plain, by IP only.
- Per-host isolation from the NAS access plan (`docs/nas-access-plan.md` in lab-private) comes from the per-IP exports and from Borg over SSH (below), not from SMB accounts.
- Before qBittorrent's downloads move to junkyard: Settings → Advanced → Disk IO type **POSIX-compliant** (by hand, in its web UI). qBittorrent 5's default memory-maps files, which does badly on any network share.
- **Samba on junkyard, for the macbook only** (decided 2026-12-15, runbook section 19, role `junkyard_samba`):
  - Why not NFS on the macbook too: macOS's NFS client does NFSv3 and v4.0, with no TLS, so it can't mount the `xprtsec=mtls` exports; Homebrew has no kernel NFS client, only user-space ones that need macFUSE or FUSE-T. Opening a plain export to it would bring back trust by address alone. NFS `hard` mounts also hang Finder when a laptop changes networks. SMB is Apple's own file-sharing protocol (it replaced AFP): encryption and signing are built in, and it reconnects after sleep or a network change.
  - SMB 3.1.1 only, encryption and signing required, port 445 only (no NetBIOS, no Bonjour: it doesn't reach WireGuard, so Finder connects by name, `smb://junkyard.<domain>/<share>`).
  - One account, richard, with its own Samba password (set by hand, `smbpasswd -a`). `force user`/`force group`: every write lands as 1000:1000, as NFS's `all_squash` does. Only the macbook's two addresses (at home, over WireGuard) are in `hosts allow` and firewalld's 445 rules.
  - One share per dataset with `smb: rw` or `smb: ro` in `host_vars/junkyard.yml`: read-write emulation, storage, syncthing; read-only media, bittorrent, kiwix. The datasets keep their SELinux label (`public_content_rw_t`); the boolean `smbd_anon_write` lets smbd write that label only. `samba_export_all_rw` would let it write nearly every file.
  - macOS support: `vfs_fruit` with `streams_xattr` (Finder metadata in extended attributes; `xattr=sa` on the pool) and `catia`. `.DS_Store` files are vetoed, so they don't appear on the Linux clients. No Time Machine (iCloud covers the macbook).
  - Mounted at login and whenever junkyard can be reached, quietly otherwise: a LaunchAgent in the dotfiles repo (`host-macbook`, `local.junkyard-mount`), runbook 19.3.
- **How the play does it** (runbook section 12):
  - Each dataset's `nfs:` list in `host_vars/junkyard.yml` names its hosts. Their addresses come from `private_ips` in lab-private, so none are in this repo.
  - The play writes `/etc/exports.d/lab.exports` from those lists, not ZFS's `sharenfs` property. With `sharenfs`, ZFS writes its own exports file, so one setting would be in two places. A plain exports file is also the standard RHEL way (`exportfs`, `/etc/exports.d`).
  - NFSv4 only: `vers3=n` in `/etc/nfs.conf.d/lab.conf`, and `rpcbind` and `rpc-statd` masked (only v3 uses them), so port 111 stays closed.
  - firewalld opens 2049/tcp to each client's address only.
  - Options on every export: `rw,sync,no_subtree_check,sec=sys,all_squash,anonuid=1000,anongid=1000`, with `ro` in place of `rw` for a host in the dataset's `nfs_ro:` list (desk on bittorrent and kiwix). `sync` means a write is on disk before the client hears it's done.
  - deck is exported to its wired address only. Over Wi-Fi or WireGuard it gets nothing, which is fine: Tdarr runs docked.
- **What stops another machine pretending to be a client, with exports alone: only its IP address.** (NFS over TLS, below, closes this for every client but HA.) With `sec=sys` there's no login or key. junkyard checks the address a request comes from and believes the uid the client sends; `all_squash` makes that uid not matter. Anything on the LAN that takes a client's address (unplug techtop, set another machine to techtop's static IP, plug it in) gets that client's shares, read and write, as 1000. Host names play no part: the exports list addresses.
  - What it can't do: reach a share its address isn't listed for, write as root, see anything outside the exported datasets, or touch `backups/` (Borg goes over SSH, with keys).
  - What limits the damage: snapshots on emulation, syncthing and homeassistant (a fake client can't delete them). media and bittorrent have none, so whatever is deleted there is gone until it's downloaded again.
  - Taking an address needs a cable into the switch or a device on the Wi-Fi. Inside the house, that's the same trust SMB to landfill has today: every host's SMB password sits in a root-only file on that host.
  - **Decided 2026-12-09:** NFS over TLS with client certificates for every client but HA, set up before any data moves (runbook section 13, below). HA stays IP-only; that limit is accepted (it only holds HA's backup tarballs, with snapshots).
  - The options that were weighed: **NFS over TLS with client certificates** (`xprtsec=mtls`, RHEL 10's `tlshd`), where each host proves itself with a key; **Kerberos** (`sec=krb5p`), the classic answer, which needs a KDC; or 802.1X on the switch ports. HAOS can do none of these, so HA's export would stay as it is.
- **NFS over TLS** (runbook section 13, `nfs-tls.yml`): every export but HA's has `xprtsec=mtls`. A client now needs a listed address **and** a certificate from the lab NFS CA, with its private key; junkyard proves itself to the clients the same way. The traffic is encrypted.
  - **How it works:** the client asks over port 2049 to switch to TLS. The kernel hands the connection to `tlshd` (ktls-utils) on each end, which does the handshake and checks the certificates against the CA, then gives the session keys back to the kernel, which encrypts from then on (kTLS).
  - **One CA, one layer, NFS only:** "lab NFS CA" signs host certificates directly (`pathlen:0`: it can't make other CAs). A root-plus-intermediate chain is for keeping the root offline when you can't reach everything that trusts it. Here a leaked key is fixed by making a new CA and running the play once (upkeep.md, section 4), so the extra layer buys nothing. Anything else that ever needs a CA gets its own, so a leak stays contained.
  - **The CA lives on desk only**, in `~/.local/share/lab-ca/nfs/` (key mode 0600, desk's LUKS disk, backed up by desk's Borg). It's used only when the play signs. Each host has the CA's certificate (public), which is all checking needs, so with desk off for days or weeks every host still reboots and mounts. Only renewals wait.
  - **Each host's key is made on the host** and never leaves it. The play takes a certificate request from the host, signs it on desk, and copies the certificate back.
  - **Lifetimes:** host certificates 1 year, renewed by the play once under 30 days are left; the CA 10 years. A weekly timer on each host alerts (Pushover) when its certificate has under 14 days (it means the host hasn't been deployed in its renewal window) or the CA under 180.
  - **The truststore is only the lab CA**, on both ends. Left unset, `tlshd` would trust the system's public CAs.
  - **Mount by name** (`junkyard.<domain>`): the client checks junkyard's certificate against the name it mounted. junkyard's certificate lists its name, short name and address; the server side ignores the names on client certificates (Debian's ktls-utils README).
  - **Where things are:** RHEL and Fedora keep the key and certificates in `/etc/pki/tls/` (labeled `cert_t`, which `tlshd`'s SELinux domain `ktlshd_t` can read); Debian and deck in `/etc/tlshd/`. The config is written to both `/etc/tlshd/config` (ktls-utils 1.4) and `/etc/tlshd.conf` (1.0 and 1.2), so an upgrade changes nothing.
  - **deck** gets ktls-utils from the AUR by hand (`paru -S ktls-utils`): paru doesn't run as root and wants its build script reviewed, which is the point with the AUR. `paru -Syu` keeps it updated.
  - **Not covered:** revoking one certificate (`tlshd` can read a CRL, but with five hosts replacing the CA is simpler), and a client whose root is taken over (its key goes with it; accepted).
  - Red Hat supports NFS over TLS from RHEL 10.0 and 9.6 (a Technology Preview in 9.4).
- The NAS-ownership rule in lab's CLAUDE.md gets rewritten when the first host moves.
- The share health check (`files/shares/`, deployed by `shares.yml`) gets adapted, not dropped:
  - **Recovery** (force-unmount and remount) is mostly not needed: a `hard` mount stays in place through an outage and carries on when junkyard answers again. It stays as a rare fallback.
  - **Alerts** matter more: with `hard`, programs wait silently instead of erroring, so the Pushover "waiting on NAS" and "recovered" messages are how an outage gets noticed.
  - **The probe must never hang:** test 2049/tcp on junkyard first (as `nas_up` does with 445 today), and touch the mount only with `timeout -s KILL` (a process stuck on a hard mount ignores the plain `timeout` signal).
  - **Container restarts** after a replaced mount stay. An outage no longer replaces the mount, but automount's idle unmount could, so the NFS lines have no `x-systemd.idle-timeout` (decided 2026-12-11). Only running containers are restarted: one stopped on purpose stays stopped.
  - **Two servers during the move:** `/etc/shares-recovery.conf` lists the servers (address and port: landfill 445, junkyard 2049) and the server each mount is on. A mount is probed only while its server answers. Each server that stops answering alerts once ("waiting on junkyard"), and once more when it's back while another is still away. Runbook 16.1.
- firewalld: 2049/tcp only from the hosts with exports. 445/tcp from the macbook's two addresses only (runbook 19).

## Alerts and checks

Decided 2026-12-10 (runbook section 14, role `junkyard_monitoring`). Three
watchers, because each sees something the others don't: **smartd** sees a
drive's own health (the earliest warning: pending sectors rise before data
is lost), a **scrub** finds silent corruption and unread bad spots, and
**ZED** reports what ZFS meets the moment it happens. The drives are used
(about 31,700 and 39,700 hours at burn-in), so the first change in their
counters matters.

- **Pushover:** an app "Junkyard Dawg", `vault_pushover_token_junkyard` in
  junkyard's vault (lab-private), sent with `pushover -a junkyard`. Used by
  ZED, smartd, the health check, the boot check, the hold watcher and
  failed units. Priorities as in the rest of the lab: 1 for a problem
  (through quiet hours), 0 for something to look at, -1 for good news that
  only proves the monitoring is alive (a clean scrub). Nothing uses 2.
- **Scrub:** monthly, OpenZFS's own `zfs-scrub-monthly@junk.timer` (the 1st
  at 00:00, plus up to an hour), the usual advice for enterprise drives.
  Once the pool is full a scrub takes many hours and may still run during
  the 04:00 backups; they'd only be slower.
- **ZED:** a `zed.rc` template. ZED's mail hook (`ZED_EMAIL_PROG`) points at
  `junkyard-zed-notify`, which sends Pushover, so the token stays in
  `/etc/pushover.conf` (not ZED's built-in Pushover settings, which would
  put it in `zed.rc`) and the priority depends on the event. ZED's stock
  zedlets still decide what's worth reporting. `ZED_NOTIFY_VERBOSE=1` (clean
  scrubs too) and `ZED_NOTIFY_DATA=1` (read and checksum errors).
- **smartd:** one line per drive, by port (`/dev/disk/by-path`; by-id names
  contain the serials). Short self-test weekly (Sunday 02:00); long test
  monthly, the 15th and the 16th at 03:00, two weeks from the scrub and one
  drive per day, so one side of the mirror is always at full speed.
  Temperature: critical at 50 °C (smartd, priority 1), a notice at 45 °C
  (Toshiba's limit is 55). smartd's own lower limit only writes a log line,
  so the notice comes from the health check.
- **smartd and SELinux:** smartd runs as `fsdaemon_t`, and so does any
  script it starts. Fedora's policy (`smartmon.te`) gives that domain no
  outbound TCP, so a hook calling Pushover would be denied. It may manage
  files under `/var/lib/smartmontools` (`fsdaemon_var_lib_t`), so the hook
  only writes the alert there; `junkyard-smart-alert.path` (systemd, not
  confined) sends it. Chosen over a local policy module: no change to
  smartd's confinement at all.
- **Health check** (hourly): `sanoid --monitor-snapshots` with sanoid's
  default limits (catches sanoid stopping), the 45 °C notice, each Borg
  repo written recently, and the pool's fill (`zpool list`'s CAP): a notice
  at 70%, priority 1 at 80% (decided 2026-12-13, ahead of where ZFS starts
  to slow down, about 80%). Each problem alerts once until it clears; the
  record is in `/run`.
- **How full the pool is, at a glance:** the login message shows a bar
  per pool (`motd.yml`). `df` misleads here: each dataset shows its own
  use plus the whole pool's free space. `zfs list -o space -r -d1 junk`
  breaks it down per dataset.
- **The boot check** also checks the pool is imported and `ONLINE`.
- **Watching the watchers:** `OnFailure=junkyard-alert@` on ZED, smartd, the
  sender and the health check. A silent watcher looks the same as all well.

## Borg

Decided 2026-12-11 (runbook section 15):

- **Over SSH, not CIFS.** Each host backs up to junkyard as its own
  account, `borg-<host>` (fixed uid/gid 850 to 854). The account owns only
  `/junk/backups/<host>` (0700) in the pool; its home is `/` (see the
  SELinux note below). Chosen over one shared `borg` account:
  isolation then rested on each key's restriction alone; with one account
  per host, Unix permissions still keep a host out of the others' repos if
  a restriction were ever wrong.
- **One key per host,** made on the host (`/root/.ssh/borg-junkyard`), its
  public half written to junkyard by `borg.yml` with
  `command="borg serve --restrict-to-repository /junk/backups/<host>/borg",restrict`.
  The key files are root-owned under `/etc/ssh/lab-borg-keys/`, and sshd
  reads only those for the Borg accounts (`Match User borg-*`), so an
  account can't add a key from its own home. junkyard's host key is read
  over Ansible's connection into a known_hosts file used only by Borg.
- **Snapshots protect the repos** (`backups` template: 7 daily, 4 weekly).
  A compromised host can wreck its live repo but not yesterday's snapshot,
  which replaces Hyper Backup's protection. Rolling a repo back to a
  snapshot leaves the host's Borg cache newer than the repo: delete the
  host's cache (`/root/.cache/borg/<repo id>`) before its next run.
- **No append-only mode:** pruning would then need every passphrase on
  junkyard.
- **A refquota per host** (pi4 25G, nuc 50G, deck 150G, techtop 200G, desk
  500G; 5 to 10 times today's size), so one runaway host can't fill the
  pool. `refquota`, not `quota`: the snapshots of pruned data don't count
  against it.
- **History kept:** the repos (about 80 GB) are copied from landfill over a
  temporary read-only CIFS mount, with the same keys and passphrases. A
  host's copy and switch happen in one sitting, between backups; one run
  with `LAB_BORG_RELOCATED_OK=yes` accepts the new place.
- **Rollout:** pi4 first, alone; the other four together once pi4's
  nightly backup has worked and the bulk copy of landfill's data is done
  (both read from landfill's disks). landfill's copies stay untouched as the fallback until
  landfill is emptied.
- **Missed backups:** junkyard's hourly health check alerts if a repo
  hasn't been written for 36 hours (deck: 8 days, it travels). Each host
  already alerts on its own failures, but a host whose timer stopped
  sends nothing.
- Versions: junkyard has EPEL 10's borgbackup 1.4.5; nuc, pi4 and techtop
  1.4.0, deck 1.4.5. Any 1.4 client works with a 1.4 server.
- Not yet: junkyard backing itself up ([below](#backing-up-junkyard-itself)),
  and joining `borg_hosts`. The non-Borg folders in each host's folder on
  landfill can't share `backups/<host>`, which only its Borg account can
  reach. Decided 2026-12-14 (runbook 16.4): techtop's
  `audiobookshelf_metadata/` moves to techtop's own disk
  (`/srv/containers/audiobookshelf/metadata`, backed up by Borg); deck's
  `tdarr flows/` (hand exports) go into git, `docs/tdarr/`; pi4's `certs/`
  (an old mkcert key and cert, unused) stays on landfill and is wiped with
  it.

**The accounts' home is `/`, not the repo folder (2026-12-14).** At first
each account's home was its `/junk/backups/<host>`. Every Borg login then
logged two SELinux denials: sshd's privileged half (`sshd-session`,
`sshd_session_t`) resolves the home at login (`realpath`, for its key-file
checks), and was denied `search` on `/junk`, labeled `public_content_rw_t`
for the shares. Backups still worked, but the noise would hide a real
denial.

SELinux wasn't asking for a home: every account has a home field and sshd
reads it; this one pointed into a share, where sshd rightly may not look.
An account that needs no home gets `/`, as RHEL's own system accounts do.
`borg serve` never writes to its home (nothing but `borg` in pi4's folder
after three nights) and its forced command names the repo by absolute
path. Rejected: labeling `/junk/backups` like `/home` (`semanage fcontext
-e`), which leaves `/junk` itself unsearchable and relabels the repos; a
policy module letting sshd into the share label, which widens sshd's reach
into every share; and a real home per account under `/home`, five empty
folders with no purpose.

## Moving data from landfill

- `Storage`: 5.3 TB. Expected about 15 h at gigabit; landfill reads at 50
  to 67 MB/s, so it took over a day. One folder at a time; clients mount
  both NASes during the move (landfill's CIFS shares where they are,
  junkyard's exports at `/mnt/junk/<dataset>`).
- **How:** a bulk copy while landfill is still in use (writers stopped,
  Plex still reading), then per folder a catch-up pass with `--delete` and
  the containers' switch. rsync on junkyard, from landfill's share mounted
  read-only, so nothing on landfill can change by mistake. `--chown=1000:1000
  --chmod=D0755,F0644` gives the files the owner and modes NFS writes would;
  no labels are copied, so files take `/junk`'s SELinux label. From a login
  shell in tmux, not `systemd-run`: that runs rsync as `rsync_t`, which may
  not read CIFS files; the boolean `rsync_use_cifs` stays off. Runbook
  section 16.
- **Under Docker, not with the Podman move** (decided 2026-12-13): Podman
  comes when each host is rebuilt as RHEL, much later, and the services
  shouldn't stay stopped until then. media and bittorrent switch together:
  qBittorrent, Sonarr and Radarr mount both.
- Home Assistant's backups (to `junk/backups/homeassistant` over NFS) and the
  macbook's Finder mounts.
- The emulation folders to `junk/emulation` (`junk/syncthing` stays empty:
  decided 2026-12-14).
- Tdarr's `/temp` (the transcode cache): a folder in `junk/media`,
  `tdarr_cache`, not its own dataset (decided 2026-12-14), so the node's
  final move into the library is a rename on junkyard, not a copy over the
  network; junkyard's drives take the writes, not desk's SSDs. Details:
  `docs/tdarr/README.md`.

## Backing up junkyard itself

Plan, 2026-12-06: build the framework first, then move data from landfill to
junkyard bit by bit. Once landfill is no longer used, pull both its drives,
e-waste the failing one, put the other into junkyard, give it a full burn-in
(runbook section 7), and only then make it the offline backup. Until then,
landfill still holds the data.

landfill's 4 TB USB drive (`/volumeUSB1/usbshare`), checked 2026-12-14:
nothing on it is worth keeping. It held DSM's own files (keystore, log
archive), Hyper Backup sets (only DSM can read them), the original Xbox
collection (already in `junk/emulation`) and an OS image store (already on
junkyard, same files). It's wiped with landfill and free for reuse, for
example as a second offline copy.

### Off-site copy of the Borg repos

Decided 2026-12-13. landfill used to copy every host's Borg repo to an
off-site box once a week (a DSM task). Since 15.4 the repos live on
junkyard, so the copy moved here (role `junkyard_offsite`, runbook section
17):

- **Daily at 06:30**, not weekly: a lost junkyard would cost at most a day
  of backups instead of up to a week. After the first run each night only
  sends that night's new segments, and the box's traffic is free.
- **Same script logic** as landfill's: each repo must look like a Borg repo
  and be unlocked, or it's skipped and the run fails; `rsync
  --delete-after --partial`; one `<host>/borg` folder each, the same layout
  as before, so the move needed no full re-upload. The hosts come from
  `junkyard_borg_users`, so a new Borg client is included by itself.
- **Its own key, made on junkyard**, never copied off. landfill's key was
  removed from the box rather than reused, so retiring one machine never
  touches the other's access.
- **The box's host key is pinned** from lab-private, checked against the
  provider's published fingerprint, not trusted on first connect.
- **The box's own snapshots** (weekly, ten kept, Friday afternoon) are the
  protection against the copy itself: the key can delete, so a broken or
  compromised junkyard could empty the mirror with `--delete-after`. The
  snapshot time stays clear of the morning's backups and copy.
- **Alerts:** a failed run alerts through `junkyard-alert@`; the hourly
  health check alerts when the last success is over 36 hours old (a timer
  that stopped).
- **Home Assistant's backups too** (added 2026-12-14): HA's own tarballs
  from `junk/backups/homeassistant` go to their own `homeassistant/` folder
  on the box, beside the Borg mirror, never inside it (it holds only Borg
  repos). They're encrypted by HA, not Borg, so the script checks each one
  first: its `backup.json` must say `"protected": true`, or none are sent
  and the run fails. That `backup.json` itself is HA's unencrypted
  metadata (backup name, date, HA version, add-on names); the configuration
  and data are inside the encrypted parts. HA keeps three automatic
  backups and `--delete-after` follows it; history is the box's snapshots.
- **What's not covered yet:** the shared data (media, storage, syncthing
  and the rest) has no copy outside junkyard. That's landfill's drive,
  above.
- The provider and account are only in lab-private.
