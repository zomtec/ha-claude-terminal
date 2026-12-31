# Development Guide

## Checks

GitHub runs these on every pull request that changes the add-on. Locally:

```bash
shellcheck -S warning -s bash -e SC1008 -e SC1091 claude-terminal/run.sh claude-terminal/scripts/*.sh tests/*.sh
hadolint claude-terminal/Dockerfile
node --test tests/*.test.js

docker build -t local/claude-terminal ./claude-terminal
tests/boot-test.sh local/claude-terminal
```

GitHub builds and boot-tests the images for amd64 and aarch64. It scans for
known vulnerabilities in every pull request that changes the add-on, after each
release and weekly. All findings show up under Security, Code scanning; severe
ones that have an update also fail the scan. The scan is not a required check.

## Testing on Home Assistant

Changes are tested as a second add-on next to the released one, installed from
a test branch:

1. Create a branch and change `claude-terminal/config.yaml` there:
   - remove `image:`, so Home Assistant builds the add-on itself
   - set `name` and `panel_title` to `Claude Terminal (test)`
   - set `version` to `x.y.z-test.1`
   - add `stage: experimental`, so the store marks it as experimental
2. In Home Assistant, add the repository with the branch name at the end:
   `https://github.com/zomtec/ha-claude-terminal#<branch>`
3. Install **Claude Terminal (test)**. It has its own data, so log in again.
   Stop the released add-on while testing.
4. For every further change, raise the number in `-test.N`. Otherwise Home
   Assistant offers no update.

Never merge the `config.yaml` changes from step 1 into `main`.

### Updating ha-mcp

Dependabot opens a pull request for a new release, and the boot test starts it
in the image. Before merging, read the release notes: required Home Assistant
version (`DOCS.md` and `translations/en.yaml` name it) and renamed tools, which
break allow and deny lists. Merging ships nothing until the next release.

### Before a release

- Fresh install: login works, Claude starts, `claude-doctor` reports no problem.
- Restart: login and Remote Control environment are still there.
- Every changed option: switch it on and off and read the add-on log.

## Releasing

Merging to `main` publishes nothing unless it changes the version.

1. Set `version` in `claude-terminal/config.yaml`.
2. Add a `## x.y.z` section at the top of `claude-terminal/CHANGELOG.md`.
3. Merge to `main`. `release.yml` builds, boot-tests and publishes both images,
   then creates the tag `vx.y.z` and the GitHub release.

After the very first release, check on GitHub that both container packages are
**public**; otherwise Home Assistant cannot pull the images.

A security fix in the base image needs a new patch version: Home Assistant
updates existing installs only when the version changes. Running the **Release**
workflow by hand (from `main`) rebuilds the current version for new installs.
