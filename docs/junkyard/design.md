# junkyard design

junkyard is the lab's NAS: RHEL 10 and ZFS, built and run through Ansible. The steps are
in [runbook-junkyard](runbook-junkyard.md), [runbook-data-disks](runbook-data-disks.md)
and [upkeep](upkeep.md); the disk encryption in [encryption.md](encryption.md).

## Hardware

| Part | Model |
|---|---|
| CPU | Intel i3-14100 |
| Board | MSI PRO B760-P WIFI DDR4 |
| RAM | 32 GB DDR4-3200, non-ECC |
| Boot | Samsung 970 PRO 512 GB NVMe |
| Data | 2x Toshiba MG08ACA16TE 16 TB, refurbished |
| Case | Fractal Define 7 XL |

- More drives: an ASM1166 SATA card. Not an LSI 9211-8i: RHEL dropped its driver.
- SATA8 stays empty: the board turns it off when M2_2 holds an M.2 SATA SSD.

## OS and ZFS

- RHEL 10, SELinux enforcing.
- OpenZFS's kABI-tracking kmod, not DKMS.
- The kernel and ZFS are held in dnf and only updated together: a kernel the kmod wasn't
  built for boots without ZFS. Everything else updates as usual.
- Secure Boot off: the kmod is unsigned.
- The boot disk is XFS, not ZFS: without ZFS, the box still boots and SSH still works.

## Encryption

- LUKS2 on every disk.
- The boot disk unlocks with Clevis, needing both Tang on nuc and the TPM2.
- The data drives unlock with a keyfile on the encrypted boot disk.

## Pool

- `junk`: ZFS mirrors on the LUKS2 devices, grown one mirror pair at a time.
- `ashift=12`, `lz4`, `atime=off`, `xattr=sa`, POSIX ACLs, `normalization=formD` (for
  macOS file names).
- ARC capped at 8 GiB, leaving RAM for VMs planned on this box.
- Every drive is burned in before it holds data.
- Drives are named `junk-a`, `junk-b`, … in arrival order. A name is never reused.

## Datasets

| Dataset | Holds | Snapshots |
|---|---|---|
| `media` | Movies, TV, audiobooks, podcasts, Tdarr's cache | none |
| `bittorrent` | Downloads | none |
| `emulation` | ROMs, saves | `standard` |
| `kiwix` | Offline wikis (ZIM files) | none |
| `storage` | Archives, OS and software images | `standard` |
| `syncthing` | (empty) | `standard` |
| `backups/<host>` | Each host's Borg repo | `backups` |
| `backups/homeassistant` | Home Assistant's backups | `backups` |

- Snapshots by sanoid. `standard`: 24 hourly, 7 daily, 4 weekly. `backups`: 7 daily,
  4 weekly.
- No snapshots where the data can be fetched again and churns (media, downloads).

## Sharing

- **NFS v4.2 over TLS** for the Linux hosts, each with a client certificate from the lab
  NFS CA. Each dataset goes only to the hosts that use it; every write lands as uid 1000.
- **Plain NFS for Home Assistant**, to its backups dataset only: HAOS can't do NFS over
  TLS.
- **Samba for the macbook only:** SMB 3.1.1, encrypted.
- No databases on shares.

## Alerts

- Pushover, from ZED, smartd, failed units and an hourly health check (snapshots,
  temperatures, Borg repos, pool fill, the off-site copy).
- Monthly scrub. smartd: short tests weekly, long tests monthly.

## Backups

- The Borg target for every lab host: over SSH, one account and one SSH key per host,
  each restricted to its own repo.
- Snapshots of the repos: a compromised host can't reach its older backups.
- A daily copy of every Borg repo to an off-site box.
