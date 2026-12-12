# How junkyard's disk encryption works

## `junkyard` is my NAS
- Headless **RHEL 10** on boot drive
- **ZFS** for the data
- Entire build-out is through Ansible
- Still auto-boots after a power cut, without manual passphrase entry

This page explains how, why **Secure Boot is off**, and what the setup does and doesn't protect
against.

The config is in [`ansible/playbooks/nbde.yml`](../../ansible/playbooks/nbde.yml). The by-hand
steps and tests are in the [runbook](runbook.md) (section 6; re-binding: [upkeep.md](upkeep.md), section 2),
the technical decisions in [design.md](design.md).

## The short version

- Every disk is encrypted with LUKS2: the boot disk and the data disks.
- At boot, the boot disk unlocks itself only if **two** things agree:
  1. **Tang**, a small key server (nuc), answers over the network.
  2. **The TPM** on `junkyard`'s own board confirms the firmware's Secure Boot settings haven't
     changed.
- If either one is missing, the boot stops at the passphrase prompt. The passphrase always
  works, as the fallback.

So the box unlocks by itself at home, and nowhere else.

## Why Secure Boot is off

ZFS on RHEL comes as a kernel module from the OpenZFS project (`kmod-zfs`). It isn't signed
with a key the firmware trusts. With Secure Boot on, the kernel refuses to load unsigned
modules, so there would be no ZFS.

The way around that is to make my own signing key, enroll it in the firmware (a "MOK"), and
sign the module myself after every ZFS update. I decided against it. It adds a step to every
ZFS update that can leave the pool unreadable if it's missed, and the signing key would have
to live somewhere it can sign: on `junkyard` itself, which defeats much of the point, or on
another machine in the loop for every update.

What Secure Boot would have added: the firmware checks that the bootloader and kernel are
signed, and the TPM can tell whether the boot chain was swapped. Without it, someone who can
change what `junkyard` boots (the `/boot` partition isn't encrypted) can run their own code
before the disk unlocks. That's the main limit of this setup, and the table below is honest
about it.

## How the unlock works

The boot disk is LUKS2. LUKS lets one disk have several *keyslots*: different ways to get at
the same disk key. junkyard's boot disk has two:

| Keyslot | What opens it |
|---|---|
| 0 | The passphrase: long, generated, kept in my password manager, on paper, and in Ansible's encrypted vault (the bind task needs it) |
| 1 | Clevis, with a policy that needs **both** Tang and the TPM |

**Clevis** is the client side. It lives in the initramfs, so it runs before the disk is open.
Its policy here is "sss with threshold 2": the key for keyslot 1 is split into two shares
(Shamir's Secret Sharing), and both are needed.

- **The Tang share.** Tang runs on nuc (socket-activated, port 7500). Tang never stores or
  sees `junkyard`'s key. At bind time, Clevis combines its secret with Tang's public key and
  keeps only a blinded value in the LUKS header. At boot, it asks Tang to do one math
  operation on a blinded value; the answer is useless to anyone listening, and only `junkyard`
  can turn it back into the share. Without Tang's private key, that value can't be recovered.
- **The TPM share.** Sealed in the TPM (Intel PTT on the board) against PCR 7. PCR 7 is a
  measurement of the firmware's Secure Boot state and key databases. The TPM only unseals the
  share if PCR 7 matches what it was at bind time.

```mermaid
flowchart LR
    boot[junkyard boots] --> initramfs[initramfs: Clevis]
    initramfs -->|network| tang[Tang on nuc]
    initramfs --> tpm[TPM on junkyard's board]
    tang -->|share 1| combine{both shares?}
    tpm -->|share 2, if PCR 7 matches| combine
    combine -->|yes| unlocked[disk unlocks, boot continues]
    combine -->|no| prompt[passphrase prompt]
```

A few details that matter:

- **Tang only answers `junkyard`.** The Tang socket only accepts connections from `junkyard` and
  from nuc itself, and nuc's firewall has the same rule. Other machines on my network get no
  answer.
- **The binding trusts one Tang key.** Ansible reads Tang's signing-key thumbprint on nuc and
  pins the binding to it, so a fake Tang server on the network can't slip its own key in.
- **Tang's keys are backed up** with the rest of nuc's `/srv`, by nuc's Borg backup.
- **A static IP in the initramfs.** The early-boot network uses a fixed address instead of
  DHCP: the DHCP lease took about a minute there. With that, plus the switch port set to skip
  spanning tree's 30-second wait, the unlock takes about 8 seconds.
- **The data disks** get LUKS2 too, each unlocked at boot from a keyfile
  on the encrypted boot disk, with their own passphrase keyslot as a fallback. ZFS sits on top
  of the unlocked devices. I chose LUKS over ZFS's native encryption: native encryption leaves
  dataset names, snapshot names and sizes readable, and its one big advantage (sending
  encrypted snapshots offsite as-is) isn't something I use, since Borg does the backups.

## What happens when...

| Scenario | Tang | TPM | Result |
|---|---|---|---|
| Normal boot at home | answers | matches | Unlocks by itself in seconds |
| nuc is down or slow (say, after a power cut, nuc comes up after `junkyard`) | no answer | matches | Waits at the passphrase prompt. Clevis keeps retrying, so it should unlock once nuc is back (not tested yet). Or type the passphrase |
| The whole box is stolen and booted elsewhere | unreachable | matches | Passphrase prompt. Without it, the data stays locked |
| The boot disk alone is stolen, or copied | unreachable | different board | Nothing unlocks |
| Someone has the disk **and** Tang's keys (say, from nuc's backups) | their copy | different board | Still nothing: the TPM share only exists in `junkyard`'s TPM |
| A BIOS update, CMOS reset or TPM clear | answers | changed | Passphrase prompt. The data is fine; type the passphrase once, then re-seal the TPM share (upkeep.md, section 2) |
| Someone turns Secure Boot on | answers | changed | Passphrase prompt (and ZFS wouldn't load anyway) |
| `junkyard`'s IP changes | unreachable | matches | Passphrase prompt, until the static IP in `nbde.yml` is updated |
| nuc is lost or rebuilt | gone | matches | Passphrase prompt, until Tang's keys are restored from backup onto the same address |
| **nuc and `junkyard` are stolen together** | answers | matches | **Unlocks.** Not protected |
| **Someone in the home changes what `junkyard` boots** | answers | matches | **Not protected.** With Secure Boot off, PCR 7 doesn't see a changed bootloader, kernel or initramfs, so a tampered boot still gets both shares |

## What it's for, and what it isn't

**It protects against** the common cases for a home NAS: a burglar taking the box, a disk
leaving the home (a failed drive sent back under warranty, a disk sold or thrown out), and
a copy of a backup on its own. In all of those, the data is unreadable without the
passphrase.

**It doesn't protect against** someone with time and physical access inside my home network:
they can tamper with the unencrypted `/boot`, or take nuc along with `junkyard`. That's a
deliberate trade-off: an encrypted disk that unlocks itself on reboot, with ZFS on RHEL,
instead of typing a passphrase at a console after every power cut or update. Physical
security of the home is outside what disk encryption can do anyway.

What's in place beyond the encryption:

- SSH is key-only, root login is disabled, and only my user may log in.
- The firewall (firewalld) only opens SSH, Cockpit and node-exporter to specific machines.
- SELinux is enforcing (RHEL's default).
- Security updates install automatically (dnf-automatic). The kernel is held back on purpose
  until OpenZFS has a module for the new one, and a weekly check alerts me when it can move.
- The passphrase is long and generated, and kept in more than one place.
