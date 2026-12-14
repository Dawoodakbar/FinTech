# Testing Guide

There are three kinds of testing. Do them in this order:

| # | Type | Who runs it | Time |
|---|---|---|---|
| A | **Automated iOS unit tests** | You (⌘U) + GitHub Actions | 1 min |
| B | **Manual app testing** (checklist below) | You, in the Simulator | 10 min |
| C | **Database tests** (Supabase) | GitHub Actions (needs Docker) | automatic |

---

## A. Automated iOS unit tests

**In Xcode**
1. Open `ios/FinTech.xcodeproj`.
2. Choose an iPhone simulator at the top (e.g. *iPhone 16*).
3. Press **⌘U** (Product → Test).
4. Open the **Test navigator** (⌘6) to see every test with a ✅ or ❌.

**From Terminal**
```bash
cd ios && xcodebuild test -project FinTech.xcodeproj -scheme FinTech -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```
Expected: `** TEST SUCCEEDED **`.

**What's covered (18 tests in `ios/FinTechTests/`):**

| File | Checks |
|---|---|
| `MoneyTests` | Parsing "25.50" → 2550 paisa; rejects "abc", "-5", "1.234"; adding money; currency formatting |
| `MockBackendTests` | Wrong password rejected; data needs login; sign-up opens an account; transfers move money; **same idempotency key never charges twice**; can't overdraw; can't send 0 or to the same account; can't see another user's account |
| `ViewModelTests` | Login button disabled until input is valid; wrong-password error shown; password cleared after login; transfer form validation; successful transfer |

## B. Manual test checklist (Simulator)

Run the app: open `ios/FinTech.xcodeproj` → choose *iPhone 16* → press **⌘R**.

**Demo login:** `demo@fintech.test` / `Password123!`
The mock backend resets every time the app restarts.

Tick each one. If something fails, note **steps, expected, actual** and tell me.

### 1. Login
- [ ] **1.1** The "Sign in" button is greyed out while email/password are empty.
- [ ] **1.2** Type a password shorter than 8 characters → button stays disabled.
- [ ] **1.3** Demo email + wrong password (`WrongPass123`) → red "Email or password is incorrect."
- [ ] **1.4** Demo email + `Password123!` → spinner, then the Dashboard appears.

### 2. Sign up
- [ ] **2.1** Tap "Create a new account" → a Full name field appears.
- [ ] **2.2** Sign up with `demo@fintech.test` → "An account with this email already exists."
- [ ] **2.3** Sign up with a new email (e.g. `me@test.com`, password `Password123!`) → Dashboard shows **one** "Main Account" with balance 0.
- [ ] **2.4** With only one account, "Transfer money" is disabled.

### 3. Dashboard
- [ ] **3.1** After demo login: greeting "Hello, Demo User", total balance, and two accounts (Main Account, Savings).
- [ ] **3.2** Total = sum of both account balances.
- [ ] **3.3** Pull down to refresh → still the same balances.

### 4. Account details
- [ ] **4.1** Tap "Main Account" → history grouped by day ("Today", "Yesterday", dates), newest first, salaries in green with a +.
- [ ] **4.2** Back button returns to the Dashboard.
- More history tests are in section 13.

### 5. Transfer
- [ ] **5.1** Tap "Transfer money" → From = Main Account, To = Savings.
- [ ] **5.2** Amount `abc` or empty → "Review transfer" is disabled.
- [ ] **5.3** Set From and To to the same account → disabled.
- [ ] **5.4** Amount larger than the balance (e.g. `99999999`) → Review → Send → "Not enough balance for this transfer."
- [ ] **5.5** Amount `1000`, note `Rent` → Review → a confirmation shows the formatted amount → Send → the sheet closes.
- [ ] **5.6** Dashboard: Main Account is 1,000 lower and Savings 1,000 higher; the total is unchanged.
- [ ] **5.7** Open Savings → "Rent ← Main Account" in green at the top.

### 6. Security / privacy
- [ ] **6.1** While on the Dashboard, open the app switcher (⇧⌘H twice in the Simulator) → balances are hidden by a blank cover.
- [ ] **6.2** Tap "Sign out" → back to the Login screen.
- [ ] **6.3** Relaunch the app → you must sign in again (Phase 1 will add session restore).

### 7. Appearance
- [ ] **7.1** Dark mode (Simulator: Features → Toggle Appearance, ⇧⌘A) → everything readable.
- [ ] **7.2** Rotate to landscape (⌘→) → layout still usable.
- [ ] **7.3** Larger text (Settings → Accessibility → Larger Text) → no text cut off.

## B1. Phase 2 — transaction history (mock, no setup needed)

Run the app (⌘R), log in with the demo account, tap **Main Account**. The mock has about 3 months of history (~50 items).

### 13. History list and loading more
- [ ] **13.1** While opening the account, "Loading transactions…" shows briefly, then the list appears.
- [ ] **13.2** Rows are grouped under day headers. Each row has an icon, description, time and amount. Money in is green.
- [ ] **13.3** Scroll to the bottom → a spinner appears and older transactions load by themselves. Keep scrolling until you see **"That's all your history"** (about 3 months back).
- [ ] **13.4** Pull down to refresh → the list reloads from the newest item.

### 14. Search
- [ ] **14.1** Pull the list down a little to reveal the search bar. Type `fuel` → only "Fuel – PSO" rows remain, and the summary shows **Money in / Money out (shown)** totals.
- [ ] **14.2** Search `8450` (or `8,450`) → the grocery rows of Rs 8,450 match by amount.
- [ ] **14.3** Search `zzz` → "No Results for 'zzz'".
- [ ] **14.4** Cancel the search → the full list comes back.

### 15. Filters
- [ ] **15.1** Tap the filter icon (top right) → Show: **Money in** → only salaries and deposits. The icon becomes filled and the footer says "Filtered: Money in · Any time".
- [ ] **15.2** Show: **Money out** + Period: **Last 7 days** → only spending from the last week.
- [ ] **15.3** Show: Money in + Period: Last 7 days → probably nothing: "No matching transactions" with a **Clear filters** button. Tap it → everything is back.
- [ ] **15.4** Filters + search together: Money out + search `bill` → only bills.

### 16. Transaction details
- [ ] **16.1** Tap any row → a receipt screen shows the big amount, description, type, direction, account and date/time.
- [ ] **16.2** Tap **Copy full reference** → the button says "Copied". Paste somewhere (e.g. the search bar) to check.
- [ ] **16.3** Back returns to the same scroll position and filters.

### 17. Empty and error screens
- [ ] **17.1** Sign up a new mock user → open their Main Account → "No transactions yet" with a tray icon.
- [ ] **17.2** **Simulate being offline:** Xcode → Product → Scheme → **Edit Scheme…** → Run → **Arguments** → under "Arguments Passed On Launch" click **+** and add `-mockOffline`. Run (⌘R) and log in:
  - Dashboard → "Couldn't load your accounts" with a **Try again** button.
- [ ] **17.3** Untick `-mockOffline` (keep it in the list for later) and run again to get back to normal.

## B2. Phase 1 — testing against real Supabase

First finish the setup in [PLAN.md section 4](PLAN.md#setting-up-the-hosted-project-phase-1-10-minutes) (project, tables, auth settings, URL + key). Use a **real email inbox** you can open.

### 8. Sign up and email confirmation
- [ ] **8.1** The login screen does **not** show the "Mock mode — demo" hint, so you're on Supabase.
- [ ] **8.2** "Create a new account" → name, your email, password `abc12345` → Create → a blue message says a confirmation link was sent, and the form switches to Sign in.
- [ ] **8.3** Try to sign in **before** confirming → "Please confirm your email first…"
- [ ] **8.4** Open the email, tap **Confirm your mail**. (The page it opens may not load; that's fine.)
- [ ] **8.5** Sign in now → the Dashboard shows "Hello, <your name>" and one **Main Account** at 0.
- [ ] **8.6** Supabase → Table Editor → `profiles` and `accounts` each have a row for you (created by the sign-up trigger).

### 9. Wrong inputs
- [ ] **9.1** Wrong password → "Email or password is incorrect."
- [ ] **9.2** Sign up again with the same email → you get either "An account with this email already exists" or another "check your inbox" message. Supabase may hide whether an email exists; both are correct.
- [ ] **9.3** Sign up with password `abcdefgh` (letters only) → a weak-password error.
- [ ] **9.4** Turn on Airplane mode on your Mac (or switch Wi-Fi off) → Sign in → "Can't reach the server…"

### 10. Staying signed in
- [ ] **10.1** Sign in, stop the app in Xcode (⌘.) and run again (⌘R) → after a short "Loading…" you land **directly on the Dashboard**.
- [ ] **10.2** Tap **Sign out**, stop and run again → you land on the **Login** screen.

### 11. Forgot password
- [ ] **11.1** Empty email → "Forgot password?" → "Enter your email above first."
- [ ] **11.2** Your email → "Forgot password?" → blue "If an account exists… a reset link is on its way." → the email arrives.
- [ ] **11.3** An email that isn't registered → **the same** message. We never reveal which emails exist.

### 12. Real money flow (optional, needs test money)
New accounts start at 0 with only one account. To try transfers, give yourself a savings account and test money. In Supabase → **SQL Editor**, run this (replace the email):

```sql
-- TEST DATA ONLY: adds a Savings account and a 50,000.00 opening deposit for one user.
with u as (select id from auth.users where email = 'you@example.com'),
     sav as (insert into public.accounts (owner_id, name, type) select id, 'Savings', 'savings' from u returning id),
     main as (select a.id from public.accounts a join u on a.owner_id = u.id where a.type = 'checking' limit 1),
     tx as (insert into public.transactions (idempotency_key, kind, description)
            values ('test-deposit-' || gen_random_uuid(), 'deposit', 'Test deposit') returning id)
insert into public.ledger_entries (transaction_id, account_id, amount_minor)
select tx.id, main.id, 5000000 from tx, main;
```

- [ ] **12.1** Pull to refresh on the Dashboard → Main Account shows 50,000.00 and Savings shows 0.
- [ ] **12.2** Transfer 1,000 Main → Savings → balances update, and Savings history shows the transfer.
- [ ] **12.3** Transfer more than the balance → "Not enough balance for this transfer."
- [ ] **12.4** Supabase → Table Editor → `ledger_entries`: each transfer has two rows, −100000 and +100000.

## C. Database tests (Supabase)

`supabase/tests/core_banking_test.sql` has 13 checks:

- sign-up creates a profile and an account
- RLS: a user sees only their own accounts and balances
- a transfer moves money, and retrying with the same key doesn't charge twice
- no overdraft, and no spending from someone else's account
- clients can't write the ledger directly
- the ledger can't be edited, even by the database owner

These run automatically on GitHub (**Supabase CI** workflow) whenever `supabase/` changes.

To run them on your Mac you need Docker Desktop, then:
```bash
supabase start      # first time downloads images (~2 GB)
supabase test db
supabase stop
```

## Reporting a bug

```
Test: 5.4
Steps: Transfer 99999999 from Main to Savings, tap Send
Expected: "Not enough balance" error
Actual: app froze / no message
Simulator: iPhone 16, iOS 18.x
```
