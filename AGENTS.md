# Statika · nosníky — agent instructions

This repository is **public**: never commit secrets, signing keys or Firebase configs.

## Before any task: merge Dependabot updates

Do this first, at the start of **every** task in this repository, before your own changes:

1. List open Dependabot PRs:
   `gh pr list --author app/dependabot --state open --json number,title,mergeable,statusCheckRollup`.
   If there are none (or the repository has no `.github/dependabot.yml`), go on with the task.
2. Take them one at a time, oldest first:
   - **CI must be green** on the PR (`gh pr checks <n>`). A pending check: wait for it; a red one: do not merge.
   - **Verify locally** in a separate worktree, never in the owner's main checkout (it may hold uncommitted work):
     `git fetch origin pull/<n>/head:dependabot-<n> && git worktree add ~/dev/<repo>-dependabot-<n> dependabot-<n>`.
     Run the commands of "Local build and test" plus a debug build. If the update touches the build or release
     toolchain (Gradle wrapper, AGP, Kotlin, Google/Firebase/Crashlytics plugins, `Gemfile`/fastlane, Xcode project,
     SPM/CocoaPods, GitHub Actions used by the fallback workflows), also run the release dry run from the
     "Release, signing & secrets" section (`scripts/release.sh android build dry_run:true`, and the iOS archive dry run
     where the app has iOS). Dry runs only: never a real upload.
   - **All green:** `gh pr merge <n> --squash`, then `git worktree remove ~/dev/<repo>-dependabot-<n>` and
     `git branch -D dependabot-<n>`. Re-check the next PR's `mergeable` after each merge.
   - **Conflict** (`CONFLICTING`): comment `@dependabot rebase` on the PR and return to it after the others.
   - **Anything fails:** do not merge. Comment on the PR with the failing command and a short error excerpt (no secret
     values), and tell the owner. Do not start a migration on your own (major-version API changes, code rewrites):
     report it and continue with the task.
3. Never merge with failing or skipped checks, never use `--admin`, never push to a Dependabot branch.
4. After merging, start your own work from the updated `origin/main` (`git fetch origin` and branch or rebase from it).
Here: for updates of the web app in the repository root run `npm ci && npm test && npm run build`; for `mobile/` updates use "Local build and test" and the release dry run from [mobile/AGENTS.md](mobile/AGENTS.md) (run from `mobile/`). The repository has no `.github/dependabot.yml` yet, so normally there is nothing to merge.

- The repository root is the web app (React + TypeScript + Vite): `npm install`, `npm test`, `npm run build`;
  see [README.md](README.md). It is deployed to GitHub Pages by `.github/workflows/pages.yml` on push to `main`.
- The Android and iOS app lives in [`mobile/`](mobile/README.md). **Before building, signing or releasing it, read
  [mobile/AGENTS.md](mobile/AGENTS.md)** (section "Release, signing & secrets"): secrets come from Infisical through
  `mobile/scripts/release.sh` only, releases go through fastlane lanes, and every upload starts with `dry_run:true`.
- The task generator in `src/model/` is mirrored bit for bit in `mobile/shared`; after changing it regenerate the
  golden file (`GOLDEN=1 npx vitest run src/model/golden.test.ts`), otherwise `.github/workflows/android.yml` fails.
