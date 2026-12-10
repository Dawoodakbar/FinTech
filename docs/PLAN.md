# FinTech — Project Plan

> **What we're building:** a secure mobile banking app for iPhone.
> **iOS app:** Swift + SwiftUI · **Backend:** Supabase (Postgres + Auth) · **CI/CD:** GitHub Actions
>
> **Where we are (10 Dec 2026):** Phase 0 done. The app runs on a **mock backend** (fake data in memory),
> and the real Supabase database schema and tests are ready. **Next: Phase 1 — connect real login to Supabase.**

---

## Contents
1. [The big picture](#1-the-big-picture)
2. [Architecture — how the code is organised](#2-architecture--how-the-code-is-organised)
3. [The pattern we follow (and why)](#3-the-pattern-we-follow-and-why)
4. [Backend: Supabase](#4-backend-supabase)
5. [Money rules](#5-money-rules-non-negotiable)
6. [Security checklist](#6-security-checklist)
7. [Feature list and phases](#7-feature-list-and-phases)
8. [How we work together](#8-how-we-work-together)
9. [Git and GitHub](#9-git-and-github)
10. [Workflows (CI/CD)](#10-workflows-cicd)
11. [Your Mac and Xcode versions](#11-your-mac-and-xcode-versions)
12. [Glossary](#12-glossary)

Testing instructions live in **[TESTING.md](TESTING.md)**.

---

## 1. The big picture

```
┌──────────────────────┐        ┌────────────────────────────────────┐
│   iPhone app         │        │   Supabase (hosted)                │
│   SwiftUI screens    │ HTTPS  │   • Auth  – sign up / login / JWT  │
│        │             │───────▶│   • Postgres – accounts, ledger    │
│   Services (protocol)│        │   • Row Level Security (RLS)       │
│     ├ MockBackend ◀── today   │   • transfer_funds() function      │
│     └ SupabaseBackend ◀ Phase 1                                   │
└──────────────────────┘        └────────────────────────────────────┘
```

- **Today** the app uses `MockBackend`, a fake server that lives inside the app. You can build and test every screen with no internet, no accounts and no cost.
- **In Phase 1** we add `SupabaseBackend`. It has the **same functions** as the mock, so screens don't change. We just switch which one the app uses.
- **Supabase** gives us a real Postgres database plus login (Auth). We don't write or host our own server. The important banking logic lives in the **database itself**, as SQL functions and security policies.

## 2. Architecture — how the code is organised

### Repository layout

```
FinTech/
├── ios/                          ← open ios/FinTech.xcodeproj in Xcode
│   ├── FinTech/                  ← app source code
│   │   ├── App/                  ← app entry point, global state, dependency container
│   │   │   ├── FinTechApp.swift      (starts the app, shows Login or Dashboard)
│   │   │   ├── AppState.swift        (who is signed in)
│   │   │   └── AppContainer.swift    (chooses Mock or Supabase backend — ONE place)
│   │   ├── Core/                 ← shared building blocks, no UI
│   │   │   ├── Domain/               (Money, Account, Transaction, errors)
│   │   │   ├── Services/             (AuthService + BankingService protocols)
│   │   │   │   └── Mock/             (MockBackend — fake server)
│   │   │   └── Security/             (KeychainStore — secure token storage)
│   │   └── Features/             ← one folder per screen group
│   │       ├── Auth/                 (LoginView + LoginViewModel)
│   │       ├── Dashboard/            (DashboardView + DashboardViewModel)
│   │       ├── Accounts/             (AccountDetailView + ViewModel)
│   │       └── Transfer/             (TransferView + ViewModel)
│   └── FinTechTests/             ← unit tests (run with ⌘U in Xcode)
├── supabase/
│   ├── config.jsonc              ← local Supabase settings (created by `supabase init`)
│   ├── migrations/               ← database changes, as numbered SQL files
│   └── tests/                    ← database tests (pgTAP)
├── docs/                         ← this plan + TESTING.md
└── .github/workflows/            ← CI/CD (runs automatically on GitHub)
```

### How a screen gets its data (one example: the dashboard)

```
DashboardView  ──asks──▶  DashboardViewModel  ──calls──▶  BankingService (protocol)
   (draws UI)              (state + logic)                    │
                                                              ├─ MockBackend      (today)
                                                              └─ SupabaseBackend  (Phase 1)
```

## 3. The pattern we follow (and why)

We use **MVVM + Services (protocol-based dependency injection)**. Every new feature follows the same recipe.

| Layer | What it does | Rule | Example |
|---|---|---|---|
| **View** (SwiftUI) | Draws the screen, forwards taps | No business logic, no network calls | `TransferView` |
| **ViewModel** (`@Observable`, `@MainActor`) | Holds screen state, validates input, calls services | No SwiftUI drawing code; must be unit-testable | `TransferViewModel.canSend`, `send()` |
| **Service protocol** | Describes *what* the backend can do | The app only knows protocols | `BankingService.transfer(...)` |
| **Service implementation** | *How* it's done (Mock or Supabase) | Mock and real must follow the same rules | `MockBackend`, later `SupabaseBackend` |
| **Domain models** | Plain data: `Money`, `Account`, `Transaction` | No UI, no networking | `Money.parse("25.50")` |
| **AppContainer** | Picks which implementation to use | The only place that knows Mock vs Supabase | `AppContainer.live` |

**Why this pattern:**
- **Testable:** ViewModels take a protocol, so tests pass in a fast mock (see `FinTechTests/`).
- **Swappable:** switching Mock → Supabase is a one-line change.
- **Readable:** every feature looks the same, so you always know where code goes.

### Recipe: adding a new feature (e.g. "Payees")

1. **Model:** add `Payee` in `Core/Domain/Models.swift`.
2. **Protocol:** add `func payees() async throws -> [Payee]` to `BankingService`.
3. **Mock:** implement it in `MockBackend` with fake data.
4. **ViewModel:** add `Features/Payees/PayeesViewModel` (state + calls the service).
5. **View:** add `Features/Payees/PayeesView` (UI only).
6. **Tests:** add `FinTechTests/PayeesViewModelTests.swift`.
7. **Database:** add a new migration in `supabase/migrations/` (table + RLS policies) and a pgTAP test.
8. **Real backend:** implement it in `SupabaseBackend`.

Naming: `XxxView`, `XxxViewModel`, `XxxService`, tests `XxxTests`. One type per file where reasonable.

## 4. Backend: Supabase

**What Supabase gives us:**
- **Auth:** email/password sign-up and login, secure JWT tokens, refresh, password reset, and MFA (two-factor) later.
- **Postgres:** a real relational database with transactions, which banking needs.
- **Row Level Security (RLS):** the database itself enforces "you can only see your own data", even if the app has a bug.
- **Database functions (RPC):** money-moving logic runs *inside* the database, atomically.
- **Edge Functions (later):** small TypeScript functions for things like push notifications or webhooks.

### Database tables (`supabase/migrations/20261210000000_core_banking.sql`)

| Table / object | Purpose | Who can access it |
|---|---|---|
| `profiles` | Name etc., 1 row per user | User reads/updates **own** row |
| `accounts` | Checking/Savings accounts | User reads **own** accounts |
| `transactions` | One row per money event (transfer, deposit…) | User reads transactions touching own accounts |
| `ledger_entries` | Debit/credit lines (double entry) | User reads entries on own accounts |
| `account_balances` (view) | Balance = sum of ledger entries | Same as accounts (RLS applies) |
| `transfer_funds()` (function) | The **only** way to move money | Signed-in users, own source account only |
| `handle_new_user()` (trigger) | On sign-up: creates profile + "Main Account" | Runs automatically |

Clients can **never** insert, update or delete money rows directly; there are no write policies. The ledger is **append-only**: a trigger blocks every UPDATE and DELETE.

### Setting up the hosted project (Phase 1, ~10 minutes)

1. Create a free project at <https://supabase.com> and save the **database password**.
2. Note the **Project URL** and **anon (publishable) key**: Project Settings → API.
3. Push the schema, either through the `Supabase Deploy` workflow (section 10) or from your Mac:
   ```bash
   brew install supabase/tap/supabase
   supabase login
   supabase link --project-ref <your-project-ref>
   supabase db push
   ```
4. In Xcode, add the package `https://github.com/supabase/supabase-swift` and we'll write `SupabaseBackend`.

**Never** put the `service_role` key in the app. Only the anon key goes in the app; RLS protects the data.

## 5. Money rules (non-negotiable)

1. **Integers only.** Amounts are stored as **minor units** (paisa/cents) in `Int64` / `BIGINT`. Never `Double` or `Float`: 0.1 + 0.2 ≠ 0.3 in floating point.
2. **Double-entry ledger.** Every transfer writes two entries, −X from one account and +X to the other, so they always sum to zero.
3. **Balances are calculated, not stored.** Balance = sum of the ledger, so it can't drift out of sync.
4. **Idempotency.** Every transfer carries a unique key. If the network retries, the same key returns the same result and you're never charged twice.
5. **Locking.** `transfer_funds()` locks both accounts so two transfers at once can't overdraw.
6. **Append-only.** Mistakes are fixed with a new *reversal* transaction, never by editing history.

## 6. Security checklist

✅ = done · ⬜ = planned (phase in brackets)

**iOS app**
- ✅ Tokens stored in the **Keychain** (`WhenUnlockedThisDeviceOnly`), never in UserDefaults
- ✅ Privacy cover hides balances in the app switcher
- ✅ Password cleared from memory after login
- ✅ Transfer needs a confirmation step
- ⬜ Face ID / Touch ID to unlock the app and confirm transfers [P4]
- ⬜ Auto-lock after 5 minutes in the background [P4]
- ⬜ Certificate pinning for Supabase [P4]
- ⬜ Jailbreak detection (basic), no sensitive data in logs [P4]

**Supabase backend**
- ✅ Row Level Security on every table
- ✅ No direct writes to money tables; only `transfer_funds()`
- ✅ Functions use `security definer` with an empty `search_path` (prevents hijacking)
- ✅ Append-only ledger, idempotency keys, row locking
- ✅ Automated database tests in CI
- ⬜ Email confirmation + strong password policy (Auth settings) [P1]
- ⬜ MFA / TOTP for login and new payees [P4]
- ⬜ Transfer limits (daily/per-transaction) [P3]
- ⬜ Audit log table for sensitive actions [P4]
- ⬜ Rate limiting (Supabase Auth has built-in limits; tune them) [P4]

**Process**
- ✅ Secrets never in git (`.gitignore`), only in GitHub Secrets
- ✅ Dependabot keeps GitHub Actions up to date
- ⬜ Branch protection on `main`: CI must pass before merging [P1]

## 7. Feature list and phases

Each phase ends with something you can **run and test**. Details on how to test each one are in [TESTING.md](TESTING.md).

### Phase 0 — Foundation ✅ (done)
- [x] Project structure (ios / supabase / docs / workflows)
- [x] MVVM + service architecture with `MockBackend`
- [x] Mock **login / sign-up** screen
- [x] **Dashboard**: total balance + account list
- [x] **Account detail**: transaction history
- [x] **Transfer** between own accounts (with confirmation + idempotency)
- [x] Supabase schema: profiles, accounts, double-entry ledger, RLS, `transfer_funds()`
- [x] 18 iOS unit tests + 13 database tests
- [x] CI workflows for iOS and Supabase

### Phase 1 — Real authentication
- [ ] Create hosted Supabase project, push migrations
- [ ] Add `supabase-swift` package, write `SupabaseBackend` (auth part)
- [ ] Sign up with email confirmation, sign in, sign out
- [ ] Keep user signed in (session restore from Keychain), auto token refresh
- [ ] Forgot password (email reset)
- [ ] Branch protection on GitHub

### Phase 2 — Real accounts and history
- [ ] Load accounts, balances and transactions from Supabase
- [ ] Pull-to-refresh, empty states, loading and error states
- [ ] Transaction search and filter (date, type)
- [ ] Pagination for long histories

### Phase 3 — Payments
- [ ] Transfer between own accounts via `transfer_funds()`
- [ ] **Payees**: save other customers' account numbers
- [ ] Send money to a payee
- [ ] Daily and per-transfer limits
- [ ] Transfer receipt screen (share as image/PDF)

### Phase 4 — Security hardening
- [ ] Face ID / Touch ID app lock and transfer confirmation
- [ ] App PIN as fallback, auto-lock
- [ ] Two-factor authentication (TOTP) via Supabase MFA
- [ ] Audit log; device/session list with "sign out everywhere"
- [ ] Certificate pinning, jailbreak checks

### Phase 5 — Nice-to-have
- [ ] Spending insights (charts by category)
- [ ] Push notifications for incoming money (Edge Function + APNs)
- [ ] Monthly statements (PDF)
- [ ] Virtual cards (mock), freeze/unfreeze card
- [ ] Dark mode polish, accessibility (VoiceOver, Dynamic Type), Urdu localisation

### Phase 6 — Release
- [ ] App icon, launch screen, App Store screenshots
- [ ] Signing + TestFlight upload **from CI** (see section 11)
- [ ] Separate staging and production Supabase projects
- [ ] Privacy policy, App Store privacy labels

**Out of scope** (needs a licensed banking partner): real card issuing, real bank rails (IBFT/RAAST/SWIFT), real KYC. We'll put mocks behind protocols so a partner can be plugged in later.

## 8. How we work together

**For every feature:**

1. **You** tell me the feature, e.g. "Phase 1: sign-up with email confirmation".
2. **I** create a branch `feature/<name>`, write the code (DB migration + iOS + tests) and run all tests locally.
3. **I** commit with your name and email and push. GitHub Actions then runs the checks.
4. **You** test it using the steps in `TESTING.md` (Simulator + checklist).
5. **You** merge the Pull Request on GitHub when CI is green ✅ and you're happy.
6. Repeat.

**Rules:** small PRs (one feature each), CI must be green before merge, never commit secrets, and every money/security change gets a test.

## 9. Git and GitHub

- `main` is the stable branch. Work happens on `feature/...` branches and is merged via Pull Request.
- Commits use **your** git identity (`git config user.name` / `user.email`) — no AI co-author lines.
- Repo hosted on GitHub; see the README for the push commands.

Everyday commands:

```bash
git status                         # what changed
git switch -c feature/login        # start a new feature branch
git add -A && git commit -m "Add login screen"
git push -u origin feature/login   # then open a Pull Request on GitHub
git switch main && git pull        # get the latest main
```

## 10. Workflows (CI/CD)

Workflows are YAML files in `.github/workflows/`. GitHub runs them automatically on its own computers when you push. You'll see the results in the repo's **Actions** tab and on each Pull Request.

| Workflow | When it runs | What it does | Needs secrets? |
|---|---|---|---|
| **iOS CI** (`ios-ci.yml`) | Push/PR touching `ios/` | Installs the **newest Xcode**, builds the app, runs all unit tests on an iPhone simulator | No |
| **Supabase CI** (`supabase-ci.yml`) | Push/PR touching `supabase/` | Starts a throw-away Supabase in Docker, applies all migrations, lints SQL, runs pgTAP tests | No |
| **Supabase Deploy** (`supabase-deploy.yml`) | Push to `main` touching `supabase/migrations/`, or manually | Pushes new migrations to your **hosted** Supabase project | Yes (3, see below) |
| **Dependabot** (`dependabot.yml`) | Weekly | Opens PRs to update GitHub Actions versions | No |

**Secrets for deploy:** GitHub repo → Settings → Secrets and variables → Actions → New repository secret:
- `SUPABASE_ACCESS_TOKEN`: from supabase.com → Account → Access Tokens
- `SUPABASE_DB_PASSWORD`: your project's database password
- `SUPABASE_PROJECT_ID`: the `xxxx` in `https://xxxx.supabase.co`

Until these are set, the deploy workflow skips itself safely.

**How to read a workflow file:**

```yaml
on:            # WHEN to run (push, pull_request, manual "workflow_dispatch")
jobs:
  build:       # a job = a fresh virtual machine
    runs-on: macos-latest     # which machine
    steps:
      - uses: actions/checkout@v4   # a ready-made step ("action")
      - run: xcodebuild test ...    # a shell command
```

**Planned workflows:**
- `ios-release.yml` (Phase 6): on a tag like `v1.0.0`, sign the app with certificates stored in GitHub Secrets and upload it to **TestFlight**.
- `codeql.yml`: security code scanning (free for public repos).

## 11. Your Mac and Xcode versions

**Your Mac:** Intel, macOS Sequoia 15.7, Xcode 16.4.

| Xcode | Runs on your Mac? | Can upload to App Store? |
|---|---|---|
| 16.4 (installed) | ✅ | ❌ No. Since 28 Apr 2026 Apple requires Xcode 26+ |
| **26.0 – 26.3** | ✅ Yes (needs macOS 15.6+) | ✅ Yes, until Apple requires the iOS 27 SDK (expected ~Apr 2027) |
| 27 | ❌ Needs macOS Tahoe 26.6+ | ✅ |

**Our approach:**
1. **Install Xcode 26.3** from <https://developer.apple.com/download/all/> (search "Xcode 26.3", download the `.xip`, double-click it, then move it to Applications). You can keep 16.4 alongside it.
2. **Keep the code compatible.** We target iOS 17 and wrap any newer API in `if #available`, so the app builds on Xcode 16.4, 26 and 27.
3. **CI uses the newest Xcode.** GitHub's macOS machines always have the latest version, so we catch problems early.
4. **Release from CI.** In Phase 6, TestFlight/App Store uploads happen on GitHub's machines, so your Mac's Xcode version no longer blocks releases.

## 12. Glossary

| Term | Meaning |
|---|---|
| **MVVM** | Model–View–ViewModel: separates UI (View) from logic (ViewModel) and data (Model) |
| **Protocol** | Swift "contract": a list of functions a type promises to provide |
| **Mock** | A fake implementation used for development and tests |
| **Supabase** | Hosted Postgres database + login + APIs, so we don't run our own server |
| **RLS** | Row Level Security: database rules that decide which rows each user can see |
| **Migration** | A SQL file that changes the database; applied in order, never edited after merge |
| **pgTAP** | Testing framework for Postgres (our database tests) |
| **Idempotency key** | A unique ID per action so retries don't repeat it |
| **Double-entry** | Every money movement = one debit + one credit that sum to zero |
| **CI/CD** | Continuous Integration/Delivery: automatic build, test and deploy on every push |
| **Keychain** | iOS's encrypted storage for secrets |
