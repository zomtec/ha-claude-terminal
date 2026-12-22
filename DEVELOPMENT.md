# Development Guide

## Checks

GitHub runs these on every pull request that changes the add-on. Locally:

```bash
shellcheck -S warning -s bash -e SC1008 -e SC1091 claude-terminal/run.sh claude-terminal/scripts/*.sh
hadolint claude-terminal/Dockerfile
node --test tests/*.test.js
```

GitHub also builds the image for amd64 and aarch64, starts the amd64 one and
scans it for known vulnerabilities.

## Testing on Home Assistant

Changes are tested as a second add-on next to the released one, installed from
a test branch:

1. Create a branch and change `claude-terminal/config.yaml` there:
   - remove `image:`, so Home Assistant builds the add-on itself
   - set `name` and `panel_title` to `Claude Terminal (test)`
   - set `version` to `x.y.z-test.1`
2. In Home Assistant, add the repository with the branch name at the end:
   `https://github.com/zomtec/ha-claude-terminal#<branch>`
3. Install **Claude Terminal (test)**. It has its own data, so log in again.
   Stop the released add-on while testing.
4. For every further change, raise the number in `-test.N`. Otherwise Home
   Assistant offers no update.

Never merge the `config.yaml` changes from step 1 into `main`.

Without a branch, `scripts/dev-deploy.sh root@<ha-host>` copies the working
tree to Home Assistant over SSH as **Claude Terminal (dev)**.

### Before a release

- Fresh install: login works, Claude starts, `claude-doctor` reports no problem.
- Restart: login and Remote Control environment are still there.
- Every changed option: switch it on and off and read the add-on log.

## Releasing

Merging to `main` publishes nothing unless it changes the version.

1. Set `version` in `claude-terminal/config.yaml`.
2. Add a `## x.y.z` section at the top of `claude-terminal/CHANGELOG.md`.
3. Merge to `main`. `release.yml` builds and publishes both images, then
   creates the tag `vx.y.z` and the GitHub release.

After the very first release, check on GitHub that both container packages are
**public**; otherwise Home Assistant cannot pull the images.

To rebuild the images of the current version, for example after a security fix
in the base image, run the **Release** workflow by hand from the Actions tab.
