# lab

My homelab's Docker containers and host config (systemd units, Borg, CIFS mounts, alerts,
disk encryption), managed with Ansible.

The main copy of this repo lives on my self-hosted Forgejo, where Renovate and CI run.
This is a mirror of its `main` branch: issues and pull requests here aren't read.

## AI is used in this repo

I work on this repo with `Claude Opus` assisting me.

- I review, edit, test, and finalize everything before it's committed
- The AI helps write, test and review changes
- No commit is made without human review and approval
- Nothing in this repo is "*vibe coded*". I understand every line of code in this repo
- The AI is a tool, and nothing more


## Deploy

From the `ansible/` directory:
```
ansible-playbook playbooks/<playbook>.yml
```
`<playbook>` is a host (`nuc`) or a cross-host playbook (`borg`, `shares`, ...). Dry run first: add `--check --diff`. Every run asks for the sudo password (`become_ask_pass` in `ansible.cfg`), so `-K` isn't needed.

Cross-host playbooks are rolled out one host at a time with `--limit <host>`. Deploy `pushover` before `borg`, `shares` and `kiwix`; they stop without it.

A nightly drift check (`drift.yml`) runs the container playbooks with `--check --diff` against `main` and sends an alert if a host no longer matches the repo.

## First-time setup (each new clone)

    ansible-galaxy collection install -r ansible/requirements.yml
    git config core.hooksPath .githooks

The second line enables the privacy hooks (see [PRIVACY.md](PRIVACY.md)). Both need `gitleaks`, which `ansible-playbook playbooks/desk.yml` installs.

## Updates

Images are pinned. Renovate runs on nuc (systemd timer) and lists updates in the Dependency Dashboard issue on Forgejo.

1. Tick an update on the dashboard (or start Renovate by hand: `sudo systemctl start renovate` on nuc).
2. Read release notes in the pull request, then merge.
3. `git pull`, then `ansible-playbook playbooks/<host>.yml --check --diff`, then `ansible-playbook playbooks/<host>.yml`.

Some updates skip the dashboard and automerge after CI passes (see `renovate.json5`). Merging only changes the repo; nothing deploys until the playbook runs. The nuc Caddy build is always approval-only. A few images are on `:latest` on purpose (see the playbooks).

## Layout
```
├── .forgejo/workflows/     <--- CI: no vault files here, syntax check, lint
├── .githooks/              <--- privacy hooks and their tests
├── ansible
│   ├── files/              <--- scripts and configs copied to hosts
│   ├── group_vars/all/     <--- shared variables (private ones: lab-private)
│   ├── playbooks/          <--- one per host, plus cross-host ones
│   │                            (borg, drift, journal, kiwix, motd, nbde,
│   │                             pushover, renovate, shares, ...)
│   ├── templates/          <--- Jinja templates
│   ├── ansible.cfg
│   ├── inventory.yml
│   └── requirements.yml    <--- pinned Galaxy collections
├── docs/
│   └── junkyard/           <--- the NAS: runbook, upkeep, design, history, disk encryption
└── renovate.json5          <--- Renovate settings
```

## What's not here

Anything that identifies my network or holds a secret lives in a separate private repo,
`lab-private`, which `ansible.cfg` loads as a second inventory source:

- the domain, subnets and every machine's address (`private_*` variables)
- the SSH public keys and a few other identifying values (also `private_*`)
- every secret, in `ansible-vault` files (`vault_*` variables)

So this repo shows how everything is built, but it can't deploy anything without that overlay.
Playbooks name every variable they need. Without the overlay, `--syntax-check` still works,
which is what CI runs. See [PRIVACY.md](PRIVACY.md) for how the split is kept.
