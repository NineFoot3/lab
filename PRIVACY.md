# Privacy

How this repo stays safe to publish. Every commit here is written as if it were public:
files, paths, commit messages and author info.

## History

The repo's history starts at a clean "fresh start" commit; older history is archived
privately. The pre-push hook pins that commit (`.githooks/public-root`), so the old history
can't be pushed anywhere by accident.

## Hooks

Enabled per clone with `git config core.hooksPath .githooks`. Both use the list of private
strings in `~/.config/git/private-strings`, which comes from another private repo.

| Hook | Blocks |
|------|--------|
| `pre-commit` | Secrets (gitleaks), and any listed string in the staged files or their paths. If the list is missing, it warns and skips that check. |
| `pre-push` | For every remote: a branch pushed under a different name; any history that doesn't start at the pinned fresh-start commit; any new commit that fails gitleaks or the list (contents, paths, author, messages). If gitleaks, the list or the pinned root is missing, it blocks. One exception: an author or committer email that's exactly an entry of `~/.config/git/private-strings-allow` (also from the private repo; my GitHub noreply address) passes, in that field only. |

Every remote gets the same checks, my own Forgejo included. Both hooks fail closed: if a check
can't run, the commit or push is blocked. Matches are printed masked as `***`. `--no-verify`
skips everything.

Renovate commits and merges on Forgejo, where no local hook runs. Those commits reach this
mirror only through my own push of `main`, which the pre-push hook scans commit by commit.

Forgejo writes its own commits for some merge styles, and their messages carry a
`Reviewed-on:` link to the private server. So the repo only allows merges that write no
commit message of Forgejo's: "Rebase then fast-forward" (the default) and "Fast-forward
only", and Renovate automerges by fast-forward.

CI adds one more check on every push: no `vault.yml` may exist in this repo, encrypted or not.

## Testing

After **any** hook change, run its test suite before committing. Both run in a throwaway
clone and never touch this repo or a real remote:

    sh .githooks/test-pre-commit.sh
    sh .githooks/test-pre-push.sh

## Not in the repo

Kept in a separate private repo, `lab-private` (my Forgejo only, never mirrored):

- **Secrets:** every password, token and key, in `ansible-vault` files (`vault_*` variables).
  Encrypted there too: a long passphrase is no reason to publish them.
- **Identifying details:** the domain, the subnets, every machine's address, SSH public keys,
  account names, drive serials (`private_*` variables, plain YAML).
- **Known weak spots that aren't fixed yet:** notes about them stay private until they're
  fixed. A fixed one can become a write-up here.

What is public on purpose: host names, service names and subdomain labels, software and
versions, ports, the firewall rules' structure (who may reach what, with the addresses
filled in from `lab-private`), disk UUIDs, schedules and the timezone. Without the domain
and the addresses they point nowhere, and hiding them would mean hiding the repo.
