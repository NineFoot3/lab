# junkyard upkeep

Keeping junkyard running once it's built: what to type, and what to expect.
The build itself: [runbook.md](runbook.md). Why things are the way they are:
[design.md](design.md). Placeholders such as `<domain>`: [README.md](README.md).

Every step names the machine first. Run them in order, one at a time.

Ansible commands run on desk from the lab repo's `ansible/` folder
(`cd ~/git/lab/ansible`): `ansible.cfg` there uses relative paths. It also
asks for the sudo password on every run (`become_ask_pass`), so `-K` isn't
needed.

## Contents

1. [Lifting the kernel hold](#1-lifting-the-kernel-hold)
2. [Re-binding Clevis](#2-re-binding-clevis)
3. [Trouble](#3-trouble)
4. [Replacing the NFS CA](#4-replacing-the-nfs-ca)

**Not written yet**

- **Rebuilding on a new boot disk** while the data drives survive: the
  play stops at the data-drive keyfile check (runbook section 4), because
  the keyfile was on the old boot disk. Open the drives with their
  passphrase and make a new keyfile (runbook 8.3) before the play.
- **Adding a mirror pair** to the pool.
- **Replacing a failed drive.**

---

## 1. Lifting the kernel hold

Why the hold exists, and what it costs: [design: ZFS on RHEL](design.md#zfs-on-rhel).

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
   git switch main && git pull && git switch -c zfs-lift-<minor>
   ```
7. **desk:** Set `junkyard_boot_kernel` in `ansible/host_vars/junkyard.yml` to the version from step 5:
   ```
   nvim ansible/host_vars/junkyard.yml
   ```
8. **desk:** Lift. It refuses if a pool is unhealthy, scrubbing or resilvering. It upgrades the held packages, checks the new kernel has a zfs module matching zfs userland, and sets it as the default:
   ```
   ansible-playbook playbooks/junkyard.yml --tags zfs_upgrade
   ```
9. **junkyard:** Reboot:
    ```
    sudo systemctl reboot
    ```
10. **junkyard:** Check the kernel is the new one:
    ```
    uname -r
    ```
11. **junkyard:** Check the module and userland match:
    ```
    zfs version
    ```
12. **junkyard:** Check the pool imported and is healthy:
    ```
    zpool status
    ```
13. **desk:** Check the whole play is clean. Expect no changes:
    ```
    ansible-playbook playbooks/junkyard.yml --check --diff
    ```
14. **desk:** Commit, push, open the PR, merge.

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
   git switch main && git branch -D zfs-lift-<minor>
   ```
7. **desk:** Check the play agrees. Expect no changes:
   ```
   ansible-playbook playbooks/junkyard.yml --check --diff
   ```

**Done when (junkyard):** `zfs version` shows matching versions and `zpool status` shows the pool ONLINE.

## 2. Re-binding Clevis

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
   ansible-playbook playbooks/nbde.yml
   ```
6. **junkyard:** Reboot and watch the console, as in [runbook 6.2](runbook.md#6-network-bound-unlock-tang--clevis).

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

## 3. Trouble

### 3.1 Locked out of SSH

The play checks login three times and stops before the next risky step, so
this should not happen. If it does:

1. **junkyard (console: monitor + keyboard):** Log in as `richard` with the password. Console login doesn't use sshd. Without a monitor: Cockpit (`https://junkyard-pit.<domain>`, password login, **Terminal** page) works too, as long as Cockpit's own firewall rule and nuc's Caddy are fine. Cockpit needs `/home` mounted (without it, it gives a 500 error); use the console then.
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
6. **desk:** Run `ansible-playbook playbooks/junkyard.yml --check --diff`, then `ansible-playbook playbooks/junkyard.yml`. That puts the drop-in back the managed way.
7. **junkyard (console):** Drop the runtime firewall opening:
   ```
   sudo firewall-cmd --reload
   ```

Steps 2 to 4 are an emergency exception to "no hand edits". Steps 6 and 7 undo them.

**Done when (desk):** `ssh junkyard true` works, and `ansible-playbook playbooks/junkyard.yml --check` shows no changes.

### 3.2 Boot stops in emergency mode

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
(`nano /etc/fstab`) and reboot (`systemctl reboot`); the next `ansible-playbook playbooks/junkyard.yml`
puts the line back. That's an emergency exception to "no hand edits".

The GRUB change in step 2 lasts for one boot only.

**Done when (desk):** `ssh junkyard` works, and `ansible-playbook playbooks/junkyard.yml --check`
shows no changes.

## 4. Replacing the NFS CA

When the weekly alert says the CA has under 180 days left, or if its key
(`~/.local/share/lab-ca/nfs/ca.key` on desk) may have leaked. The play
notices certificates signed by another CA and re-signs them all; mounts
already open keep their connection, new ones use the new certificates.

1. **desk:** Move the old CA aside:
   ```
   mv ~/.local/share/lab-ca/nfs ~/.local/share/lab-ca/nfs.old-$(date +%F)
   ```
2. **desk:** Dry run. Expect the CA play to make a new key, and every host's
   `CA certificate on the host` and `Host certificate` to change:
   ```
   ansible-playbook playbooks/nfs-tls.yml --check --diff
   ```
3. **desk:** The real run:
   ```
   ansible-playbook playbooks/nfs-tls.yml
   ```
4. **desk:** Test a mount as in [runbook 13.4](runbook.md#13-nfs-over-tls), steps 1 to 7.
5. **desk:** If the old key may have leaked, delete it now; otherwise once
   the new CA has worked for a while:
   ```
   rm -r ~/.local/share/lab-ca/nfs.old-*
   ```

If a certificate doesn't change in step 2, force every host to re-sign:
`ansible-playbook playbooks/nfs-tls.yml -e nfs_tls_force_renew=true`.
