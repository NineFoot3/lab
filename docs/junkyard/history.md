# junkyard history

What happened while building junkyard, oldest first: problems, measurements
and what they taught. The [runbook](runbook.md) and [design](design.md) say
what's true now; this is the background.

## 2026-11-26: Debian

First installed with Debian 13; Phase 1 of the play deployed. That version of
the play and the runbook are in the repo's old history, archived privately
(see PRIVACY.md).

## 2026-11-30: RHEL 10

Reinstalled with RHEL 10 before any data was on it. Installing ZFS from RHEL
10.3 media with a 10.2 kmod pulled in a kernel from 10.2
(`kernel-core-6.12.0-211.74.1.el10_2`).

## 2026-12-01: Reinstall for an encrypted boot disk

Reinstalled again to put the boot disk on LUKS2. This time the kmod was built
for `264.22.1.el10_3` and the installed kernel was `264.14.1.el10_3`, the same
minor: the installed kernel was kept and the kmod linked into it.

The first RHEL install had given `home` the whole VG (388.8 GiB, no free
space), and shrinking it on a live system went badly. Two lessons, now in
[design: Boot disk](design.md#boot-disk): never rename a mounted LV that fstab
names, and an LV can only be created if the VG has free extents. Cockpit also
gave a 500 error while `/home` wasn't mounted.

The CPU hit **100 °C** at first. Reseating the stock cooler fixed it.

## 2026-12-02: Clevis boot time

The `initrd` figure from `systemd-analyze` includes waiting for the unlock:

| Setup | initrd |
|---|---|
| Passphrase typed by hand (before Clevis) | 34 s |
| Clevis, DHCP in the initramfs | 73 s |
| Clevis, static `ip=` | 41 s |
| Clevis, static `ip=`, switch port on Edge | 8.5 s |

The DHCP lease in the initramfs took 65 s. With a static `ip=`, the link came
up at 4 s but Clevis only reached Tang at 39 s: spanning tree's wait on a
normal switch port. With the port on Edge, Clevis reached Tang 1.5 s after
link-up. Why: [design: Boot time](design.md#boot-time).

## 2026-12: Burn-in

Both drives: SMART long test and a `badblocks` write + read pass, both clean.
The second long test (runbook 7.4) was skipped on purpose.

## 2026-12-08: Data drives on LUKS2

LUKS2, the keyfile and `crypttab` done. The reboot test showed why the steps
use `by-partlabel` paths: the kernel's `sda`/`sdb` letters swapped between
boots.

## 2026-12-08: The pool, and a hung shutdown

The pool was created and imported fine after the first reboot, but the
**shutdown** before it hung: dracut kept trying to close `junk-a` and
`junk-b` while ZFS still held them, until the hardware watchdog reset the box
after 10 minutes. Fixed the same day with `zfs-dracut`
([design: Pool](design.md#pool)).

After the fix, the last shutdown step took a few seconds (journal stop to the
next kernel: 15 s, about 10 s of it firmware and GRUB; the hung one was about
7 minutes). Both imports were skipped in the initramfs, and the real one
finished at 18 s, after the unlocks. Boot time:

| | firmware | loader | kernel | initrd | userspace | total |
|---|---|---|---|---|---|---|
| Before zfs-dracut | 7.7 s | 2.5 s | 0.8 s | 7.0 s | 11.1 s | 29.2 s |
| After | 7.7 s | 2.5 s | 0.8 s | 7.9 s | 10.5 s | 29.4 s |

The initrd's extra 0.9 s is most likely the `zfs` module, which `zfs-dracut`
now loads there.

## 2026-12-09: Datasets

The 13 datasets were created by the play and all mounted after a reboot.

## 2026-12-09: Slow unlock

On the reboot after the datasets, the boot disk unlocked by itself, but after
about 2 min 20 s instead of the usual 5 s. The journal: four tries before the
link was up (normal), link up at 4.2 s, then one request that got no answer
for 136 s, then a try that worked at once. nuc's journal shows only the
successful request, so the slow one never reached Tang. The switch port was
still on Edge. Clevis's request has no timeout of its own, so one lost packet
costs over 2 minutes. The three boots before unlocked at about 5 s. If it
happens again: runbook Status, "Watch for".

## 2026-12-14: 2.5 GbE

junkyard's cable moved from the USW-16-PoE (port 16, 1 GbE, Edge) to the
desk switch (USW Flex 2.5G 5, port 2; STP off, Non-STP Loop Protection on).
The link came up at 2500 Mb/s with no errors in `ip -s link`, and junkyard
showed up in UniFi about 3 s after it was plugged in. The rsync running
on junkyard at the time (16.4, Emulation) carried on; the four NFS clients
each sent "waiting on junkyard" during the swap and "recovered" after it,
the first live test of those alerts.

The first boot on the new port, the same evening: link up at 4.8 s (at
2.5 Gbps), the boot disk unlocked at 5.8 s, so Clevis reached Tang 1.0 s
after link-up (1.5 s on the old port on Edge). initrd 8.8 s, userspace
14.8 s, 45.3 s in all, 18.4 s of it the firmware. The ARC limit held
(`zfs_arc_max` 8589934592; runbook 18 step 7).
