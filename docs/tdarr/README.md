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
