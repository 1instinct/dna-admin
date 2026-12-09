# CI/CD

Merging a PR into `master` tests the app, deploys it to the staging Heroku app, then (after the
`production` environment approves) to the production Heroku app. Nothing deploys until the secret and
variables below exist; until then each deploy job fails early with a message naming what is missing.

## Audit (before this change)

| Item | Finding |
| --- | --- |
| GitHub repo / default branch | `1instinct/dna-admin`, `master` |
| GitHub workflows | none (`.github/` held only `copilot-instructions.md` and a PR template) |
| Other CI | `.drone.yml` is listed in `.dockerignore`, but no Drone config is in the repo; no CircleCI or GitLab config |
| Stack | Spree 4.2.5 (custom fork) on Rails 6.1, Ruby 2.7.2 (locked), PostgreSQL |
| Test command | `bundle exec rails db:test:prepare && DISABLE_SPRING=1 bundle exec rails test` (from `CLAUDE.md`); `config/initializers/dotenv.rb` needs placeholder env vars |
| Heroku remotes | `dev`, `staging`, `prod` -> `dna-admin-dev`, `dna-admin-staging`, `dna-admin-prod` (git remotes in the maintainer checkout). The Heroku CLI session used for this audit could not see these apps (`Couldn't find that app`), so their stack, dynos and config var names were NOT audited. |
| How it deploys | Heroku container stack: `heroku.yml` builds `Dockerfile` for `web` and provisions `heroku-postgresql:essential-0`; `deploy-heroku.sh <app>` sets the stack to `container` and runs `git push heroku main:main \|\| master:master`; `setup-heroku.sh` and `HEROKU_DEPLOYMENT.md` describe first-time setup |
| Release phase | none in `heroku.yml`, so a deploy never migrates or seeds (`HEROKU_DEPLOYMENT.md` runs `rails db:seed` by hand) |
| Other deploy paths | `k8-*.yml` and `k8-deploy.sh` (Kubernetes), `docker-compose.yml`; not used by Heroku |
| Vercel / EAS | not used |

## What runs now

| Workflow | Trigger | What it does |
| --- | --- | --- |
| `.github/workflows/ci.yml` | pull request, and called by `deploy.yml` | Postgres 14 service, Ruby 2.7.2, `db:create db:schema:load`, `rails test` (ratchet against 1 known error) |
| `.github/workflows/deploy.yml` | push to `master` (docs-only pushes ignored) | tests, then `staging` (`environment: staging`), then `production` (`environment: production`) |

## Owner checklist (nothing here was created by this change)

1. Repository secret `HEROKU_API_KEY` (a Heroku API token, e.g. from `heroku authorizations:create`, with access to both apps).
1. Repository variables `HEROKU_APP_STAGING` and `HEROKU_APP_PRODUCTION` (the Heroku app names).
1. Environments `staging` and `production` (Settings > Environments). Add required reviewers to `production`.
1. Both apps must already be on the `container` stack (`heroku stack:set container -a APP`).
1. Branch protection on `master`: require the `CI / Rails tests (Postgres)` check.
1. The `dev` Heroku app is not wired up; add a job if it should deploy too.

## Rulings

1. Deploy method matches the existing scripts: `git push` to Heroku, which builds the container from `heroku.yml`. `HEROKU_API_KEY` is written to `~/.netrc` on the runner so it never appears on a command line.
1. No `--force`. If an app has commits that are not on `master`, the push is rejected and the job fails.
1. App names come from repository variables, not the workflow, so forks can reuse the workflow unchanged.
1. NO migration, seed or release step was added. A deploy never touches the database schema or data; run `rails db:migrate` or `rails db:seed` by hand (`heroku run`) when a release needs it.
1. CI uses placeholder values for the env vars `config/initializers/dotenv.rb` requires (see `CLAUDE.md`). None is a credential.
1. CI adds the runner platform to `Gemfile.lock` in its own checkout (not committed) so prebuilt nokogiri is used instead of compiling it.
1. CI runs on `ubuntu-22.04` because Ruby 2.7.2 is not published for newer runner images.
1. Spree and the other `1instinct/*` gems are public, so no token is needed for `bundle install`.
1. CI runs `bin/rails`, not `bundle exec rails`: under `bundle exec` Ruby 2.7.2 has already activated its default `uri` 0.10.0, which conflicts with the locked `uri` 1.1.1.
1. The suite is nearly green on GitHub Actions: 1308 runs, 0 failures, 1 error (`Profiles::AvatarUploadTest`, "dimensions come from the header": ImageMagick `identify` rejects a pixel-less PNG on the runner). The Tests step is a ratchet: it fails if failures plus errors rise above `TEST_BASELINE` (1) in `ci.yml`.

## Rollback

1. `heroku releases -a APP`, then `heroku rollback vNNN -a APP`. Instant, does not need CI. Rolling back code does not undo migrations.
1. Git: revert the PR on `master`; the revert goes through staging and production again.
