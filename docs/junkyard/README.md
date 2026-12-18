# junkyard

junkyard is the lab's NAS, replacing landfill (a Synology from 2016).

- RHEL 10, SELinux enforcing
- ZFS mirrors on LUKS2
- Built and configured entirely through Ansible

**Security:** LUKS2 on every disk · Clevis unlock (Tang + TPM2) · SELinux enforcing ·
key-only SSH · NFS over TLS with client certificates · SMB 3.1.1, encrypted · Secure Boot
off ([why](encryption.md))

## Docs

| File | For |
|---|---|
| [runbook-junkyard.md](runbook-junkyard.md) | Rebuilding the OS, with the data drives unplugged |
| [runbook-data-disks.md](runbook-data-disks.md) | Connecting the data drives: an existing pool, or a new one |
| [upkeep.md](upkeep.md) | Keeping it running: updates, trouble, drive work, drills |
| [design.md](design.md) | What's built |
| [encryption.md](encryption.md) | How the disks are encrypted and unlock |

## Config

- `ansible/playbooks/junkyard.yml`: a list of roles (`ansible/roles/junkyard_*`). Its data:
  `ansible/host_vars/junkyard.yml`.
- `ansible/playbooks/nbde.yml`: the boot disk's unlock (Tang on nuc, Clevis on junkyard).
- `ansible/playbooks/nfs-tls.yml`: NFS over TLS, the CA and every host's certificate.

## Reading the runbooks

- **Do the steps in order, one at a time.** A bold **On \<machine\>:** line starts each run
  of steps on one machine, and the numbering carries on across machines. A new bold line
  means a new machine. Brackets say where on it: (console) is its own monitor and
  keyboard, and (BIOS), (installer) and (hardware) work the same way. "still" carries on a
  long run; a time ("about a day later") means wait that long first.
- **Ansible runs on desk**, from `~/git/lab/ansible`. Every play asks for the sudo password
  itself.
- **Each play section opens with a reminder:** run the play with `--check --diff` first,
  read the diff, check that the PLAY RECAP shows `failed=0`, then run the same line
  without them.
- **Placeholders:** `<domain>`, `<junkyard-ip>` and `<nuc-ip>` are `private_domain`,
  `private_ips.junkyard` and `private_ips.nuc` in lab-private
  (`inventory/group_vars/all/private.yml`). A capital letter means one drive: in
  `junk-<X>` and `<by-id-X>`, the same `X` is the same drive. Any other placeholder is
  explained in its step.
- **Not tested:** marks steps that haven't been run for real yet.
- **If something goes wrong:** upkeep's [Trouble](upkeep.md#trouble).
