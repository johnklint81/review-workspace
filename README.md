# Review Workspace

Collaborative web application for managing a literature review with three authors.

The current project is the **C. elegans review**.

**Production:** [review-workspace.vercel.app](https://review-workspace.vercel.app)

## Overview

Review Workspace is a Flutter Web application supporting a three-author systematic literature review workflow. The application is deployed to production; final production verification is ongoing.

- Each article is independently screened by two assigned reviewers.
- Screening decisions remain blinded to other reviewers until both assigned reviewers have voted, including when a reviewer is a project administrator.
- Disagreements can be discussed by the original reviewers.
- Either reviewer can resolve a conflict by changing their decision to match the other reviewer. No second confirmation is required.
- A third reviewer can arbitrate when disagreement remains.
- Decisions can be revised, with automatic reassessment of conflicts and arbitration requests.
- Screening progress, reviewer activity and decision history are tracked centrally.
- Bibliographic records can be imported from CSV files.

## Technology

| Layer | Technology |
| --- | --- |
| Frontend | Flutter Web, Dart, Material 3 |
| Backend | Supabase, PostgreSQL, Supabase Auth, Edge Functions, Storage |
| Hosting | Vercel |
| Development | Android Studio, Git, GitHub, Supabase CLI, Vercel CLI, Docker |

## Architecture

```text
Browser
   |
   v
Flutter Web (Vercel)
   |
   +-------------------+----------------------+
   |                   |                      |
Supabase Auth     Supabase API          Edge Functions
                       |                      |
                  PostgreSQL                  |
                  RLS and RPCs                |
                       |                      |
                       +----------------------+
                                              |
                                    Private Supabase Storage
```

Flutter provides the responsive user interface. Supabase provides authentication, database access, server-side authorization, transactional database functions and protected backup storage. Vercel hosts the compiled frontend.

## Database model

| Table | Purpose |
| --- | --- |
| `projects` | Review projects |
| `project_members` | Project membership and roles |
| `articles` | Bibliographic records and abstracts |
| `article_assignments` | Reviewer assignments |
| `screening_decisions` | Current screening decisions |
| `screening_decision_history` | Initial decisions and subsequent changes |
| `conflict_messages` | Reviewer discussion |
| `conflict_resolutions` | Current conflict resolution outcomes |
| `conflict_resolution_history` | Superseded resolutions and arbitration history |
| `arbitration_requests` | Third-reviewer arbitration assignments |
| `conflict_proposals` | Legacy consensus proposal records |
| `model_characterizations` | Model characterization data |

Initial independent screening decisions are recoverable from the audit history. Current screening decisions and formal resolution outcomes are tracked separately so that subsequent agreement does not overwrite the initial screening record.

## Review workflow

### Article import and assignment

Administrators can import bibliographic CSV files, preview and map columns, and generate reviewer assignments. Assignment generation provides a preview before confirmation and distributes two reviewers per article with balanced workloads. Assignment permissions are enforced by the database.

The Articles page supports search by title, article ID or DOI and pagination with 10, 20, 50 or all articles (20 by default). Pagination is currently client-side.

### Independent screening

Reviewers screen assigned articles using Include or Do not include. Decisions are blinded until both assigned reviewers have voted. Reviewers can access and revise their own decisions through My history, which displays server-generated screening and revision timestamps in local time, newest first.

### Conflict discussion and resolution

When two screening decisions differ, a conflict is created. The original reviewers can discuss the article. Either reviewer can change their decision to match the other, immediately resolving the conflict by discussion. Resolved conflicts leave the active conflict list and remain accessible in the resolved view.

### Arbitration

If disagreement remains, either original reviewer can request arbitration by the third reviewer. The designated arbitrator can inspect the original decisions and discussion and submit a final Include or Exclude outcome with a mandatory written rationale.

### Decision revisions

Reviewers may revise decisions after resolution. The database reassesses the article, reopens conflicts when appropriate, cancels pending arbitration when agreement is reached, and archives superseded resolutions. Repeating an unchanged decision does not invalidate a resolution.

## User roles and authentication

Roles are project-scoped. The administrator can manage assignments and create protected backups while also participating as a reviewer. Administrative privileges do not confer global database access or bypass screening blinding.

Reviewers can screen assigned articles, participate in authorized discussions and perform designated arbitration. Administrative authorization is enforced by backend functions and database policies, not merely by hiding UI controls.

Users authenticate through Supabase Auth. Public registration is disabled; access is intended for invited project members. Project membership controls access to review data.

## Protected backups

The `create-review-backup` Edge Function generates project-scoped JSON backups in **format version 6**. It verifies administrator membership before using privileged server-side credentials.

Backups include all 12 application tables listed above, including screening decision history, arbitration requests and superseded conflict resolutions.

Administrators can create backups at any stage of screening. Because backups contain unblinded decisions, the application does not return a readable download URL. Files are stored in the private `review-backups` bucket and must be retrieved by a privileged operator through Supabase Studio or another authorized administrative mechanism.

A restrictive Storage policy denies access to backup objects for `anon` and `authenticated` application roles, including project administrators.

Application backups exclude Supabase Auth accounts and credentials, unrelated projects, platform tables and unrelated Storage objects. They are not full disaster-recovery backups. Database exports and Storage object backups must be managed separately.

## Project reset (local implementation, pending production deployment)

The administrator can reset review data only when the database operator enables test mode in `private.project_reset_settings`. Reset is disabled by default. The confirmation phrase is `RESET PROJECT`. A protected snapshot must be uploaded before deletion; the database rechecks authorization and the snapshot fingerprint under table locks. The reset deletes articles and associated review data, preserving accounts, project membership, protected backups and reset audit records (`private.project_reset_audit`). The locks temporarily block writes across projects. Disable test mode before importing real review data. This setting governs the reset endpoint, not all other deletion permissions.

## Current functionality

### Implemented

- Responsive Flutter Web interface and project dashboard
- Supabase authentication and project-scoped roles
- Bibliographic CSV preview, mapping and article import
- Article search, metadata, abstracts and pagination
- Administrator-controlled balanced reviewer assignment
- Independent blinded screening and revisable decisions
- Screening history with timestamps and colored decision labels
- Conflict discussion, single-reviewer consensus and third-reviewer arbitration
- Automatic resolution reassessment and audit history
- Screening statistics and reviewer progress
- Protected application backups (version 6)
- Production deployment to Supabase and Vercel

### Remaining work

- Final production smoke tests and physical smartphone verification
- Production verification of the locally tested reset and protected Storage access
- Full Auth and Storage disaster-recovery rehearsal
- Import of the actual literature dataset and production reviewer assignments
- Further automated testing and deployment automation
- Screening-result import from external platforms, if required
- Further model characterization workflow development

## Local development

### Requirements

Install Flutter (including Dart), Node.js, npm, Git and Docker. Android Studio is the development IDE. Supabase CLI and Vercel CLI can be invoked through npm.

```bash
flutter pub get
flutter analyze
flutter test
```

### Local Supabase

```bash
npx supabase start
npx supabase status
npx supabase db push --local
```

Run the backup Edge Function in a separate terminal when testing backups:

```bash
npx supabase functions serve create-review-backup
```

### Running Flutter locally

Run `fish scripts/run_local.fish` from the repository after starting local Supabase. It retrieves the local publishable key without persisting it. The manual alternative follows.

Use the local Supabase URL and the local publishable key reported by `supabase status`. In fish:

```fish
set -gx SUPABASE_URL http://127.0.0.1:54321
set -gx SUPABASE_PUBLISHABLE_KEY 'YOUR_LOCAL_PUBLISHABLE_KEY'

flutter run -d chrome \
  --dart-define=SUPABASE_URL=$SUPABASE_URL \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=$SUPABASE_PUBLISHABLE_KEY
```

Never use a secret or service-role key in the Flutter client. Keep local and production environments separate.

### Database tests

The repository includes SQL integration tests for reviewer assignment and review security. They are intended for the local test database with the expected test accounts and fixtures.

```bash
psql -X -v ON_ERROR_STOP=1 \
  'postgresql://postgres:postgres@127.0.0.1:54322/postgres' \
  -f tests/test_reviewer_assignment.sql

psql -X -v ON_ERROR_STOP=1 \
  'postgresql://postgres:postgres@127.0.0.1:54322/postgres' \
  -f tests/test_review_security.sql
```

The tests use transactions and roll back their test changes. Do not run these fixture-based tests against production.

## Production deployment

Database migrations are version-controlled in `supabase/migrations/`; Edge Functions are stored in `supabase/functions/`.

Before deploying, run local tests, create and verify a private production database backup, inspect the linked project and review pending migrations.

```bash
npx supabase migration list --remote
npx supabase db push --remote --dry-run
```

After reviewing the target and migration list, apply the migrations and deploy the backup function:

```bash
npx supabase db push --remote
npx supabase functions deploy create-review-backup --remote=YOUR_PROJECT_REF
npx supabase functions list --remote=YOUR_PROJECT_REF
```

### Flutter production build

After setting the production variables below, use `fish scripts/build_production.fish`. It checks the exact hosted URL, requires a publishable key, probes the hosted Auth endpoint and builds without deploying.

In fish, configure the production URL and publishable key:

```fish
set -gx SUPABASE_URL 'https://tzxaoqdqvjqfytuhikfx.supabase.co'
set -gx SUPABASE_PUBLISHABLE_KEY 'YOUR_PRODUCTION_PUBLISHABLE_KEY'

flutter build web --release \
  --dart-define=SUPABASE_URL=$SUPABASE_URL \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=$SUPABASE_PUBLISHABLE_KEY
```

### Prebuilt Vercel deployment

Use the existing linked Vercel project. The compiled website is located in `build/web/`. Prepare `.vercel/output/static` to contain the current compiled files. In the established local setup, this path is already linked to `build/web/`; do not copy files onto themselves.

For a fresh setup, where `.vercel/output/static` does not yet exist:

```bash
mkdir -p .vercel/output/static
cp -a build/web/. .vercel/output/static/
```

Create the Build Output API configuration for Flutter single-page routing:

```bash
printf '%s\n' '{"version":3,"routes":[{"handle":"filesystem"},{"src":"/.*","dest":"/index.html"}]}' > .vercel/output/config.json
```

Verify the linked Vercel project and compiled output before deploying:

```bash
cat .vercel/project.json
cmp build/web/main.dart.js .vercel/output/static/main.dart.js
npx vercel deploy --prebuilt --prod
```

Perform production smoke tests before opening the workspace to the review team. Publish verified source commits to GitHub after checking the deployment configuration. Automatic Git-triggered deployment is not assumed to be configured.

## Security and verification

This repository is public. Never commit secret keys, service-role keys, database passwords, user passwords, authentication tokens, private backups or private research data.

The Supabase publishable key is intended for client-side use. Security relies on authentication, project-scoped authorization, PostgreSQL Row Level Security, restricted table privileges and server-side validation. Privileged backup credentials remain server-side.

Local CLI state, build artifacts and environment files should remain excluded from Git, including `node_modules/`, `supabase/.temp/`, `.vercel/`, `.env` and `.env.*`.

### Verification status (29 November 2026)

| Check | Result |
| --- | --- |
| Flutter analysis | No issues found |
| Flutter unit tests | 2 passed |
| Reviewer assignment SQL tests | Passed |
| Database security assertions | 18 passed |
| Protected backup format 6 | Export verified locally |
| Production database backup | Created; checksums verified |
| Application-level restoration | Passed in isolated Docker database |
| Production migration rehearsal | 9 migrations passed |
| Production migrations | All 15 synchronized through `20261124001500` |
| Production backup Edge Function | Deployed and active |
| Vercel production deployment | Successful |
| Production smoke tests | Pending verification |
| Full disaster recovery, direct Storage API and concurrency tests | Outstanding |

The restoration rehearsal used placeholder authentication users and reconstructed Storage schema definitions. It does not establish full Supabase disaster recovery. The production database contained no articles or screening decisions at the time of the rehearsal.

### Local reset verification (30 November 2026)

Migration `20261124001600` applied locally; production deployment pending. Flutter analysis and two tests passed. Reset SQL, HTTP authorization, Storage upload failure and concurrent transaction tests passed. The pre-reset backup was downloaded and a transactional restoration rehearsal matched 216 rows after identifier remapping. The rehearsal rolls back and is not a permanent recovery tool. Nonempty conflict resolution history, conflict proposals and model characterizations have not been covered by the restoration rehearsal. Full platform disaster recovery remains outstanding.

Local test commands (Python requires `requests` and `psycopg[binary]`):

```fish
psql -X -v ON_ERROR_STOP=1 'postgresql://postgres:postgres@127.0.0.1:54322/postgres' -f tests/test_project_reset.sql
python3 tests/test_reset_api.py
python3 tests/test_reset_concurrency.py
python3 scripts/restore_review_backup.py /path/to/local-backup.json
```

The API test requires local environment variables and prompts for local account passwords. The concurrency test uses temporary committed fixtures and prompts for a local service-role JWT. Never use production credentials for these tests.

## Data policy

Real review data must remain in the private Supabase environment. Synthetic development fixtures must remain separate from production data. Backups and database exports must be stored securely outside the public repository.

## Roadmap

- **Foundation:** Flutter, responsive UI, authentication and Supabase integration — implemented.
- **Review data:** bibliographic import, assignments, screening, statistics and conflict management — implemented.
- **Administration:** project-scoped roles, protected backups and audit history — implemented.
- **Production workflow:** backend and frontend deployed; final verification and dataset import remain.
- **Future development:** characterization, expanded test coverage, recovery procedures and deployment automation.

## Development principle

The application is intended for a small research team. Its design prioritizes a simple, transparent and auditable workflow while avoiding unnecessary duplication of functionality provided by external screening platforms such as Rayyan or ASReview.
