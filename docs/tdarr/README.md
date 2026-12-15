# Tdarr flows

The transcode flows the Tdarr server on `deck` runs, exported from its web UI
(Flows, then a flow's export button). Kept here so they're versioned and
readable; Tdarr's live copy is in its own database
(`/srv/containers/tdarr/server` on `deck`, backed up by Borg).

## Not deployed by Ansible

A flow is imported by hand in Tdarr's web UI (Flows, Import).

After changing a flow in Tdarr, export it again over the file here and commit, so the two don't drift.

| File | Flow |
|---|---|
| [anime.json](flows/anime.json) | anime: 720p x265 CRF30 |
| [movies.json](flows/movies.json) | movies: 1080p x265 CRF22 |
| [movies-high.json](flows/movies-high.json) | movies-high: 4K x265 CRF18 |
| [tv.json](flows/tv.json) | tv: 720p x265 CRF27 |
| [tv-high.json](flows/tv-high.json) | tv-high: 1080p x265 CRF20 |

Originally exported 2026-09-07, and then added to this repo 2026-12-14 unchanged

## desk's node

desk runs the only Tdarr node (the server's internal node is off). Its
config is edited by hand, not by Ansible (it holds the node's API key):
`/mnt/data/tdarr/configs/Tdarr_Node_Config.json` on desk. Restart the node
after changing it: `sudo systemctl restart tdarr-node`.

Its path translators map the server's paths (inside the container on deck)
to desk's NFS mounts of junkyard:

| Server | desk |
|---|---|
| `/tv` | `/mnt/junk/media/tv` |
| `/tv-high` | `/mnt/junk/media/tv-high` |
| `/movies` | `/mnt/junk/media/movies` |
| `/movies-high` | `/mnt/junk/media/movies-high` |
| `/anime` | `/mnt/junk/media/anime` |
| `/temp` (the transcode cache) | `/mnt/junk/media/tdarr_cache` |

The cache is a folder in `junk/media`, not its own dataset (decided
2026-12-14): the node's last step, replacing the original, is then a rename
on junkyard instead of a copy over the network. junkyard's drives take the
cache's writes, not desk's SSDs. `junk/media` has no snapshots, so a
finished job's cache files free their space at once.
