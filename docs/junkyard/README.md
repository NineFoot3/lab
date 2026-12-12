# junkyard

`junkyard` is my DIY NAS, replacing my aging 2016 Synology NAS (nicknamed `landfill`)
- OS: RHEL 10 (headless)
- Data disks: ZFS mirror pairs
- All disks encrypted at rest with LUKS2
- All config managed through ansible
- SELinux enforced

Config: `ansible/playbooks/junkyard.yml` (a list of roles, `ansible/roles/junkyard_*`),
its data in `ansible/host_vars/junkyard.yml`
Boot disk's unlock: `nbde.yml`

| File | For |
|---|---|
| [runbook.md](runbook.md) | Building junkyard, section by section. Starts with what's done and what's next |
| [upkeep.md](upkeep.md) | Keeping it running: lifting the kernel hold, re-binding Clevis, trouble, replacing the NFS CA |
| [design.md](design.md) | What was decided and why |
| [encryption.md](encryption.md) | How the disk encryption works, for a reader |
| [history.md](history.md) | What happened along the way: problems, measurements, lessons |

Not here: drive serials and ports (lab-private `docs/junkyard-drives.md`).

`junkyard` / `junkyard.<domain>`, `<junkyard-ip>` (UDM DHCP reservation +
local DNS record), NIC `enp2s0` (NetworkManager). Placeholders: `<domain>`,
`<junkyard-ip>` and `<nuc-ip>` stand for `private_domain`,
`private_ips.junkyard` and `private_ips.nuc` in lab-private
(`inventory/group_vars/all/private.yml`).
