# junkyard

junkyard is my DIY NAS, replacing landfill (Synology): RHEL 10, headless,
ZFS on LUKS2. Config: `ansible/playbooks/junkyard.yml`, and `nbde.yml` for the
boot disk's unlock.

| File | For |
|---|---|
| [runbook.md](runbook.md) | The steps: building junkyard in order, and upkeep. Starts with what's done and what's next |
| [design.md](design.md) | What was decided and why |
| [encryption.md](encryption.md) | How the disk encryption works, for a reader |
| [history.md](history.md) | What happened along the way: problems, measurements, lessons |

Not here: drive serials and ports (lab-private `docs/junkyard-drives.md`).

`junkyard` / `junkyard.<domain>`, `<junkyard-ip>` (UDM DHCP reservation +
local DNS record), NIC `enp2s0` (NetworkManager). Placeholders: `<domain>`,
`<junkyard-ip>` and `<nuc-ip>` stand for `private_domain`,
`private_ips.junkyard` and `private_ips.nuc` in lab-private
(`inventory/group_vars/all/private.yml`).
