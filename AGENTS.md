# Statika · nosníky — agent instructions

This repository is **public**: never commit secrets, signing keys or Firebase configs.

- The repository root is the web app (React + TypeScript + Vite): `npm install`, `npm test`, `npm run build`;
  see [README.md](README.md). It is deployed to GitHub Pages by `.github/workflows/pages.yml` on push to `main`.
- The Android and iOS app lives in [`mobile/`](mobile/README.md). **Before building, signing or releasing it, read
  [mobile/AGENTS.md](mobile/AGENTS.md)** (section "Release, signing & secrets"): secrets come from Infisical through
  `mobile/scripts/release.sh` only, releases go through fastlane lanes, and every upload starts with `dry_run:true`.
- The task generator in `src/model/` is mirrored bit for bit in `mobile/shared`; after changing it regenerate the
  golden file (`GOLDEN=1 npx vitest run src/model/golden.test.ts`), otherwise `.github/workflows/android.yml` fails.
