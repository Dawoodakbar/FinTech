# Vaultly — Project Plan

> **What we're building:** a secure mobile banking app for iPhone.
> **iOS app:** Swift + SwiftUI · **Backend:** Supabase (Postgres + Auth) · **CI/CD:** GitHub Actions
>
> **Where we are (15 Dec 2026):** Phases 0–3, the rename to **Vaultly**, Phase 4.1 (Face ID lock) and Phase 4.2
> (app PIN) are all merged into `main` (101 iOS tests + 28 database tests). The app still runs on the mock backend:
> it talks to real Supabase as soon as you paste your project URL + key into `SupabaseConfig.swift`.
>
> **Your next steps** (full list: [User flow and build order](#user-flow-and-build-order)):
> 1. [Create the Supabase project](#setting-up-the-hosted-project-phase-1-10-minutes) and run the real-backend checklist in TESTING.md.
> 2. Test the lock with TESTING.md sections 25 and 26.
> 3. Test payment confirmation with TESTING.md section 27, then **F1** (tab bar and Profile).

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
│     ├ MockBackend    │        │   • transfer_funds() function      │
│     └ SupabaseBackend│        │                                    │
└──────────────────────┘        └────────────────────────────────────┘
```

- **Without configuration** the app uses `MockBackend`, a fake server that lives inside the app. You can build and test every screen with no internet, no accounts and no cost.
- **With your Supabase URL + key** in `SupabaseConfig.swift`, it uses `SupabaseBackend`. It has the **same functions** as the mock, so screens don't change.
- **Supabase** gives us a real Postgres database plus login (Auth). We don't write or host our own server. The important banking logic lives in the **database itself**, as SQL functions and security policies.

## 2. Architecture — how the code is organised

### Repository layout

```
FinTech/  (repo folder — name unchanged)
├── ios/                          ← open ios/Vaultly.xcodeproj in Xcode
│   ├── Vaultly/                  ← app source code
│   │   ├── App/                  ← app entry point, global state, dependency container
│   │   │   ├── VaultlyApp.swift      (starts the app, shows Login or Dashboard)
│   │   │   ├── AppState.swift        (who is signed in)
│   │   │   └── AppContainer.swift    (chooses Mock or Supabase backend — ONE place)
│   │   ├── Core/                 ← shared building blocks, no UI
│   │   │   ├── Domain/               (Money, Account, Transaction, errors)
│   │   │   ├── Services/             (AuthService + BankingService protocols)
│   │   │   │   ├── Mock/             (MockBackend — fake server)
│   │   │   │   └── Supabase/         (SupabaseBackend + SupabaseConfig — real server)
│   │   │   └── Security/             (KeychainStore — secure token storage)
│   │   └── Features/             ← one folder per screen group
│   │       ├── Auth/                 (LoginView + LoginViewModel)
│   │       ├── Dashboard/            (DashboardView + DashboardViewModel)
│   │       ├── Accounts/             (AccountDetailView, TransactionFilter, TransactionDetailView)
│   │       ├── Payees/               (PayeesView, AddPayeeView, PayPayeeView)
│   │       └── Transfer/             (TransferView + ViewModel)
│   └── VaultlyTests/             ← unit tests (run with ⌘U in Xcode)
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
- **Testable:** ViewModels take a protocol, so tests pass in a fast mock (see `VaultlyTests/`).
- **Swappable:** switching Mock → Supabase is a one-line change.
- **Readable:** every feature looks the same, so you always know where code goes.

### Recipe: adding a new feature (e.g. "Payees")

1. **Model:** add `Payee` in `Core/Domain/Models.swift`.
2. **Protocol:** add `func payees() async throws -> [Payee]` to `BankingService`.
3. **Mock:** implement it in `MockBackend` with fake data.
4. **ViewModel:** add `Features/Payees/PayeesViewModel` (state + calls the service).
5. **View:** add `Features/Payees/PayeesView` (UI only).
6. **Tests:** add `VaultlyTests/PayeesViewModelTests.swift`.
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

You do these steps yourself, because they involve your accounts and secrets.

**Step 1: Create the project**
1. Go to <https://supabase.com> → **Start your project** → sign in with GitHub.
2. Click **New project**. Name it `vaultly` and pick the region closest to your users (e.g. *Mumbai* or *Singapore* for Pakistan).
3. Set a strong **database password** and save it in your password manager.
4. Wait about 2 minutes for it to finish setting up.

**Step 2: Create the tables.** Pick ONE way:
- **A. From GitHub (recommended).** Add 3 secrets in GitHub → repo → Settings → Secrets and variables → Actions:
  - `SUPABASE_ACCESS_TOKEN`: from supabase.com → your avatar → **Access Tokens** → Generate
  - `SUPABASE_DB_PASSWORD`: the password from Step 1
  - `SUPABASE_PROJECT_ID`: the `xxxx` in your project URL `https://xxxx.supabase.co`

  Then go to GitHub → **Actions** → **Supabase Deploy** → **Run workflow**.
- **B. By hand.** In Supabase → **SQL Editor** → New query, paste the whole file `supabase/migrations/20261210000000_core_banking.sql` and click **Run**.

Check it worked: Supabase → **Table Editor** should list `profiles`, `accounts`, `transactions` and `ledger_entries`.

**Step 3: Auth settings** (Supabase → Authentication)
- **Sign In / Providers → Email:** turn **Confirm email** ON.
- **Passwords:** minimum length **8**, require **letters and digits**.
- **URL Configuration → Site URL:** leave as is for now. The confirmation link still confirms the account even if the page it opens afterwards doesn't load. We'll add an in-app link in Phase 4.

**Step 4: Connect the app**
1. Supabase → **Project Settings → API** (or the **Connect** button). Copy the **Project URL** and the **anon / publishable** key.
2. In Xcode, open `ios/Vaultly/Core/Services/Supabase/SupabaseConfig.swift` and paste them:
   ```swift
   static let url = "https://xxxx.supabase.co"
   static let anonKey = "eyJ...or sb_publishable_..."
   ```
3. Run the app (⌘R). The login screen no longer shows the demo hint, which means you're on real Supabase.

To switch back to the mock at any time, add the launch argument `-useMockBackend` (Xcode → Product → Scheme → Edit Scheme → Run → Arguments).

**Security notes**
- The anon/publishable key is **meant** to be in the app, and it's fine in a public repo. It can only do what the RLS policies allow.
- **Never** put the `service_role` / secret key in the app or in git.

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
- ✅ Face ID / Touch ID to unlock the app (Vaultly PIN as fallback, or the phone passcode if no PIN is set; 5 failed tries → signed out)
- ✅ PIN stored only as a salted PBKDF2 hash in the Keychain (this device only)
- ✅ Face ID / Touch ID / PIN to confirm payments to others and new payees
- ✅ Auto-lock after 5 minutes in the background
- ⬜ Certificate pinning for Supabase [P4]
- ⬜ Jailbreak detection (basic), no sensitive data in logs [P4]

**Supabase backend**
- ✅ Row Level Security on every table
- ✅ No direct writes to money tables; only `transfer_funds()`
- ✅ Functions use `security definer` with an empty `search_path` (prevents hijacking)
- ✅ Append-only ledger, idempotency keys, row locking
- ✅ Automated database tests in CI
- ✅ Email confirmation + strong password policy: in `supabase/config.jsonc`. Set the same on the hosted project in Step 3 above.
- ✅ Password reset never reveals whether an email is registered
- ⬜ MFA / TOTP for login and new payees [P4]
- ✅ Transfer limits (daily/per-transaction), enforced in `transfer_funds()`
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

### Phase 1 — Real authentication (code done, waiting on your Supabase project)
- [ ] **You:** create hosted Supabase project, create tables, paste URL + key (see section 4)
- [x] Add `supabase-swift` package (v2.55.8+), write `SupabaseBackend`
- [x] Sign up with email confirmation ("check your inbox" message), sign in, sign out
- [x] Stay signed in: the session is restored at launch and the token refreshes automatically (stored in the Keychain by the SDK)
- [x] Forgot password (email reset link)
- [x] Friendly errors for wrong password, unconfirmed email, existing account and weak password
- [x] Automatic choice of backend: Supabase if configured, otherwise mock (`-useMockBackend` forces the mock)
- [ ] Branch protection on GitHub (CI must pass before merging into `main`)

### Phase 2 — Real accounts and history ✅ (code done; branch `feature/phase-2-history`)
- [x] Load accounts, balances and transactions from Supabase (already in `SupabaseBackend`)
- [x] Pull-to-refresh, empty states, loading and error states (with "Try again")
- [x] Transaction search (description or amount) and filters (money in/out, last 7/30/90 days)
- [x] History grouped by day; totals of what's shown
- [x] Pagination: 20 per page, older pages load as you scroll (`before` date cursor)
- [x] Transaction detail ("receipt") screen with a copyable reference
- [x] `-mockOffline` launch argument to test error screens by hand
- [x] Unit tests: `TransactionFilterTests`, `AccountDetailViewModelTests` (13 tests)

### Phase 3 — Payments ✅ (code done; branch `feature/phase-3-payees`)
- [x] Transfer between own accounts via `transfer_funds()`
- [x] Every account has a 10-digit **account number** (shown + copyable on the account screen)
- [x] **Payees**: save other customers' account numbers, verify first (shows masked holder name, e.g. "A***** K***"), delete
- [x] Send money to a payee (`pay_payee()` → `transfer_funds()`), with confirmation
- [x] Daily (Rs 1,000,000) and per-transfer (Rs 500,000) limits for money sent to others, enforced **in the database** inside `transfer_funds()`, so the app can't skip them; per-customer overrides in `transfer_limits`
- [x] Transfer receipt screen, shared as an image (PDF later if needed)
- [x] Unit tests: `PayeeBackendTests`, `PayeeViewModelTests` (28 tests), including limits at the exact edge and "lost reply → no double payment"
- Migration: `supabase/migrations/20261211000000_payees_and_limits.sql`, tests: `supabase/tests/payees_test.sql`
- Later (Phase 4): rate-limit `lookup_account` so nobody can scan account numbers

### Phase 4 — Security hardening
Done in small steps, each on its own branch and pull request. The first three need no Supabase, so they can start right away.

| Step | Branch | What you get | How it's tested |
|---|---|---|---|
| **4.1 App lock** | `feature/phase-4-app-lock` | Face ID / Touch ID when the app opens; locks again after 5 minutes in the background; balances stay hidden until unlocked. Uses Apple's `LocalAuthentication`, behind a `BiometricService` protocol so tests use a fake | Unit tests for the lock timer and "unlock failed". In the Simulator: Features → Face ID → Enrolled, then Matching / Non-matching Face |
| **4.2 App PIN** | `feature/phase-4-pin` | 6-digit PIN as a fallback when Face ID isn't available or fails. Stored only as a salted hash in the Keychain; 5 wrong tries → sign out | Unit tests for hashing, wrong tries, lock-out |
| **4.3 Confirm payments** | `feature/phase-4-confirm` | Face ID / PIN is asked again before sending money to another person and before adding a payee | View model tests: no unlock → no payment |
| **4.4 Two-factor login (TOTP)** | `feature/phase-4-mfa` | Turn on 2FA with an authenticator app (QR code), enter a 6-digit code at login. Uses Supabase MFA. Paying others needs the stronger login level (`aal2`) **in the database** | Needs your Supabase project. pgTAP test: payment without `aal2` is refused |
| **4.5 Audit log + sessions** | `feature/phase-4-audit` | `audit_log` table written by the database for sign-in, payee added/removed, payments, 2FA changes. "Security activity" screen. "Sign out everywhere" | pgTAP: clients can't edit or delete the log; iOS tests for the screen |
| **4.6 Hardening** | `feature/phase-4-hardening` | Limit `lookup_account` to e.g. 10 lookups per hour (stops number scanning); certificate pinning for Supabase; basic jailbreak check; no sensitive data in logs | pgTAP for the rate limit; manual checklist |

- [x] 4.1 Face ID / Touch ID app lock + auto-lock after 5 minutes (`AppLock`, `BiometricService`, `LockView`; 17 tests)
- [x] 4.2 App PIN, replacing the phone passcode as fallback (`PINVault`, `PINPad`, `PINSetupView`; 25 tests). Signing out removes the PIN
- [x] 4.3 Face ID / PIN to confirm payments and new payees, even with the app lock off (`AppLock.confirm`, `ConfirmPINSheet`; 11 tests)
- [ ] 4.4 Two-factor authentication (TOTP) via Supabase MFA
- [ ] 4.5 Audit log; device/session list with "sign out everywhere"
- [ ] 4.6 Rate-limit `lookup_account`, certificate pinning, jailbreak checks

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

### User flow and build order

The flow the app is heading for. It's based on a common fintech user-flow chart, with three fixes:
**new** users (not returning ones) go through the identity check, returning users **unlock** before Home,
and the identity check can be **pending or rejected**.

```mermaid
flowchart TD
    Open([Open app]) --> Splash[Splash] --> Signed{Signed in?}
    Signed -- Yes --> Unlock[Face ID / PIN] --> Home
    Signed -- No --> Onboard[Onboarding, first launch only] --> Existing{Existing user?}
    Existing -- Yes --> Login[Log in] --> Home
    Existing -- No --> Register --> KYC[Verify identity]
    KYC -- Approved --> Fund[Add money source] --> Home
    KYC -- Pending or rejected --> Wait[Status screen: can look, can't pay]
    Home[[Home tab]] --- Activity[[Activity tab]]
    Home --- Send[[Send tab]]
    Home --- Profile[[Profile tab]]
    Send --> Recipient[Choose recipient] --> Amount[Enter amount] --> Confirm[Confirm with Face ID / PIN] --> Receipt
    Profile --> Logout([Log out])
```

| Part of the flow | Status |
|---|---|
| Register, log in, log out | ✅ built (mock; real Supabase not connected yet) |
| Home: balances and accounts | ✅ built |
| Send money: recipient, amount, confirm, receipt | ✅ built, with Face ID / PIN at confirm |
| Activity | 🟡 history, search and receipts; statements are Phase 5 |
| Security and PIN | 🟡 on the dashboard; moves to Profile in F1 |
| Cards, notifications, spending insights | ⬜ Phase 5 |
| Tab bar, Profile, settings | ⬜ F1 |
| Splash, onboarding, identity check | ⬜ F2 |
| Funding sources and deposits | ⬜ F3 |
| Bills, budgets, alerts | ⬜ Phase 5 |
| Rewards, cashback, offers, referrals | not planned: a lot of work, little to learn |

**Build order**

| # | What | Branch |
|---|---|---|
| 1 | Connect the real Supabase project | — |
| 2 | 4.3 Confirm payments and new payees | `feature/phase-4-confirm` |
| 3 | **F1** Tab bar (Home, Activity, Send, Profile); move Security to Profile | `feature/flow-tabs` |
| 4 | **F2** Splash, onboarding, identity check with pending / approved / rejected | `feature/flow-onboarding` |
| 5 | **F3** Funding sources and deposits | `feature/flow-funding` |
| 6 | 4.4 – 4.6 Two-factor login, audit log, hardening | see Phase 4 |
| 7 | Phase 5: insights, budgets, notifications, cards, bills, statements | |
| 8 | Phase 6: release | |

**Rules for the new parts**
- Real identity checks, bank linking and cards need licensed partners. Build them as **simulated** providers
  behind a protocol (like `BiometricService`), so a real one could be swapped in later.
- "Only verified customers can pay" is enforced **in the database**, not just by hiding a button.
- A deposit is a ledger transaction created by a database function; the app can never write a balance.
- Each step keeps the usual rule: its own branch, tests, and a green pull request.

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

### Merging the phase branches (in order)

The phase branches are **stacked**: Phase 2 was built on top of Phase 1, and Phase 3 on top of Phase 2. So merge them **in order**, one at a time, and use a normal **merge commit** (not "Squash" or "Rebase"), so the next branch still lines up.

1. **Dependabot first (optional):** GitHub → **Pull requests** → the three "Bump …" PRs. If CI is green, merge each one.
2. **Phase 1:** GitHub → **Pull requests → New pull request** → base: `main`, compare: `feature/phase-1-auth` → **Create pull request**. Wait for the checks (iOS CI, Supabase CI) to turn green ✅ → **Merge pull request** → **Create a merge commit**.
3. **Phase 2:** new pull request, base `main`, compare `feature/phase-2-history`. Now it only shows the Phase 2 changes. Wait for green → merge.
4. **Phase 3:** the same with `feature/phase-3-payees`.
   Then the same for **`feature/rename-vaultly`** (the new name), then **`feature/phase-4-app-lock`** (Face ID lock), and then **`feature/phase-4-pin`** (app PIN). Each one is built on the one before, so keep this order.
5. **Update your Mac:**
   ```bash
   git switch main && git pull
   ```
6. **Delete the merged branches** on GitHub (button on each merged PR). They're kept in history.

If a check is red ❌: click **Details** next to it, read the red lines and send them to me. Don't merge until it's green.

### Branch protection (do this once, after step 2)

GitHub → repo → **Settings → Branches → Add branch ruleset** (or "Add rule"):
- Target: `main`
- ✅ **Require a pull request before merging**
- ✅ **Require status checks to pass** → add **iOS CI** and **Supabase CI** (they appear in the list once they've run at least once)
- ✅ **Block force pushes**

Save. From now on nothing gets into `main` without a green pull request.

**Optional — let me open pull requests for you:** run `gh auth login` once in Terminal (choose GitHub.com → HTTPS → log in with a browser). Then I can create the PRs and read CI results; you still click **Merge**.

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

**Your Mac (checked 11 Dec 2026):** Apple Silicon (arm64), **macOS 27.2**, **Xcode 27.2**, iOS 27 simulators (iOS 18 and 26 simulators are installed too).

- Xcode 27.2 can upload to the App Store, so your Mac is no longer a blocker for releases.
- We still target **iOS 17** as the minimum and wrap newer APIs in `if #available`, so the app runs on older iPhones too.
- To test on an older iOS, pick e.g. *iPhone 16 (iOS 18.x)* at the top of Xcode and press ⌘U.
- **CI uses the newest stable Xcode** on GitHub's machines, so problems with new versions show up early.
- In Phase 6, TestFlight uploads still run from CI, so releases don't depend on one Mac.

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
