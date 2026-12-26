# AGENTS.md

GitHub profile repo (`xBandaku/xBandaku`): the deliverable is `README.md` plus hand-authored SVG artwork. There is no application, package manager, or test suite.

## Commands

- Refresh generated data: `pwsh -NoProfile -File ./scripts/Update-Profile.ps1`
  - Use PowerShell 7 (`pwsh`), not Windows PowerShell 5.1; the script needs `Start-ThreadJob` and .NET `SHA256.HashData`.
  - Set `GH_TOKEN` to avoid anonymous GitHub API rate limits. The owner comes from `GITHUB_REPOSITORY_OWNER`, otherwise from the `origin` remote.
  - Pull/contribution/star API failures abort before any file is written; failed extras fetches only warn and keep the existing cards.
- Generate the contribution snake: the workflow runs Platane/snk first, then `python scripts/grow-snake.py assets/github-snake.svg assets/github-snake-dark.svg`. The script is idempotent and uses only the Python stdlib.
- CI checks (`.github/workflows/ci.yml`): PowerShell parse plus `Invoke-ScriptAnalyzer -Severity Error`, all SVGs parse as XML, every local README image exists, and generated section markers are intact. Run `Invoke-ScriptAnalyzer -Path . -Recurse -Severity Error` locally after changing `scripts/*.ps1` (install `PSScriptAnalyzer` first if missing).

## Generated content

- `README.md` content between `<!-- name:start -->` and `<!-- name:end -->` is replaced by `Update-Profile.ps1`. Only `projects`, `contributed`, `prs`, `stars`, and `languages` are accepted; CI rejects missing, nested, or unexpected markers. Edit around these blocks.
- `assets/stats.svg` is fully regenerated.
- Featured cards in `assets/projects/` are only partially regenerated: the updater rewrites `<g id="license-badge">` and `<g id="repo-metadata">`. New auto-updated cards need an entry in `$featured` (plus an `extras` fetch for contributed repos) and a `<g id="repo-metadata">` group; otherwise the updater skips the card or throws. Other card copy and artwork persist.
- `assets/github-snake*.svg` are generated; do not hand-edit.
- README uses `*-stats.svg` variants for GLSS and GLQS. Their plain counterparts, all HUD Live OLED and HideOwnStreamPreview cards, and `assets/intro.svg` are unused; check README references before editing artwork.
- Featured card URLs carry `?v=<hash>` to bypass GitHub image caching. `Update-Profile.ps1` recalculates it; after editing a card manually, rerun it or bump the hash. The `assets/banner.svg` and `assets/badges/powershell.svg` URLs carry the same kind of hash, but the updater does not touch them: after editing either file, set its hash to the first 12 characters of the file's SHA-256. Pushes touching only `assets/**` do not trigger the refresh workflow.

## Workflow gotchas

- `update-profile.yml` runs daily at 11:17 UTC and on pushes to `main` that touch README, scripts, or the workflow. It commits as `github-actions[bot]` with `Refresh public GitHub activity`; rebase before editing generated files.
- CI runs on pull requests and manual dispatch only, never on pushes to `main`.
- `.gitattributes` normalizes text files to LF; keep LF in README and SVGs.
- Actions in workflows are pinned to full commit SHAs; preserve the pins when editing.
