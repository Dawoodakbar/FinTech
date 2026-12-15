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
1. Open `ios/Vaultly.xcodeproj`.
2. At the top of the window, choose an iPhone simulator, e.g. **iPhone 17 (iOS 27)**.
3. Press **⌘U** (Product → Test). The first run takes a minute while it builds.
4. Open the **Test navigator** (⌘6, the diamond icon in the left sidebar). Every test has a ✅ or ❌.
5. To run **one** test or one file: hover over it in the Test navigator (or click the diamond next to `@Test` in the code) and press the ▶ button.

**From Terminal**
```bash
cd ios && xcodebuild test -project Vaultly.xcodeproj -scheme Vaultly -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' -parallel-testing-enabled NO
```
Expected: `** TEST SUCCEEDED **`. You need `OS=27.0` because you have several "iPhone 17" simulators with different iOS versions.

### What's covered (112 tests in `ios/VaultlyTests/`)

| File | Phase | Checks |
|---|---|---|
| `MoneyTests` | 0 | Parsing "25.50" → 2550 paisa; rejects "abc", "-5", "1.234"; adding money; currency formatting |
| `MockBackendTests` | 0–1 | Wrong password rejected; data needs login; sign-up opens an account; transfers move money; **same idempotency key never charges twice**; can't overdraw; can't send 0 or to the same account; can't see another user's account |
| `ViewModelTests` | 0–1 | Login button disabled until input is valid; wrong-password error shown; password cleared after login; transfer form validation; successful transfer |
| `TransactionFilterTests` | 2 | Money in/out; last 7/30/90 days (just inside and just outside each limit); search by text (any case) and by amount ("8450", "8,450"); all filters together; grouping by day, newest first |
| `AccountDetailViewModelTests` | 2 | First page = 20 newest; scrolling loads every older page **with no duplicates**; error + "Try again" on first load; an error on an older page keeps the list visible; totals follow the filter; "salary" finds exactly the 3 salaries (Rs 750,000) |
| `PayeeBackendTests` | 3 | Name masking ("Ayesha Khan" → "A***** K***"); account-number checks; look up / add / delete payees; can't add yourself or the same payee twice; nickname 1–40 characters; payees are private per customer; paying moves money to the other customer; **same key never pays twice**; no overdraft; **per-transfer limit is exactly Rs 500,000**; **daily limit adds up all payments today**; own-account transfers have no limit |
| `PayeeViewModelTests` | 3 | Payee list + delete; Add payee must verify before saving; changing the number means verify again; friendly "not found" message; Pay screen checks limits and balance as you type; receipt content; **if the reply is lost and you tap Send again, you're charged only once**; a second payment is a new payment |
| `AppLockTests` | 4.1 | Reopening with a saved session is locked; password sign-in isn't; locks only after 5 minutes away (tested at 30 s, 4 min 59 s, exactly 5 min, 1 h); no lock on a phone without a passcode; the on/off switch is remembered; Face ID unlocks; closing the prompt isn't a failed try; "4 tries left"; **5 failures sign you out**; sign-out clears the lock. Uses a fake Face ID and a fake clock, so no real prompt and no waiting |
| `PINTests` | 4.2 | PIN stored only as a salted hash; wrong PIN counts; **5 failures sign you out**, even after a restart; sign-out removes the PIN; another customer never inherits it; create/change/remove; which Face ID errors count |
| `ConfirmTests` | 4.3 | **No yes, no payment and no new payee**; Face ID, PIN or passcode; turning the app lock off doesn't skip it; 5 wrong PINs sign you out |
| `TestBanking` | — | Not a test. A helper that wraps the mock and can make chosen calls fail (offline, lost reply) |

### Reading the results

**All ✅:** the logic works. Next, do the manual checklist in section B, because unit tests don't look at the screens.

**A ❌ appears:**
1. Click the failed test. Xcode jumps to the red line and shows what it expected and what it got, e.g. `Expectation failed: (model.transactions.count → 19) == 20`.
2. Decide which one is wrong:
   - **The app is wrong** (the test describes the correct rule): fix the app code, not the test.
   - **The rule changed on purpose** (e.g. you raised the daily limit): update the test **and** the matching rule in the database (`supabase/migrations/`) and its pgTAP test, so all three agree.
3. Press ⌘U again until everything is ✅. Never commit with a ❌, because CI will block the merge.
4. If you can't tell why it fails, copy the red message and send it to me.

**"Failed to create a bundle instance" / "encountered an error" with 0 tests run:** this is a simulator problem, not your code. Run Product → Clean Build Folder (⇧⌘K) and test again, or use `-parallel-testing-enabled NO` from Terminal.

### Make the tests better

- **Every bug gets a test.** When you find a bug in section B, first write a test that fails because of it, then fix the bug. It can never come back unnoticed.
- **Test the edges.** For limits and amounts, test the exact limit, one paisa over, zero and negative. `perTransferLimitIsExactlyRs500000` is an example.
- **Test failures, not only success.** Use `TestBanking.setFailures(...)` to make calls fail and check that the screen shows an error and that "Try again" works.
- **Mock = database.** Each rule in `PayeeBackendTests` / `MockBackendTests` should have a matching check in `supabase/tests/`. When you add one, add the other.
- **Code coverage:** Product → Scheme → Edit Scheme → Test → Options → tick **Code Coverage**. Run ⌘U, then open the Report navigator (⌘9) → latest Test → **Coverage**. Look for ViewModels below about 80% and add tests for the lines that never ran.

## B. Manual test checklist (Simulator)

Run the app: open `ios/Vaultly.xcodeproj` → choose *iPhone 17 (iOS 27)* → press **⌘R**.

**Demo login:** `demo@vaultly.test` / `Password123!`
The mock backend resets every time the app restarts.

Tick each one. If something fails, note **steps, expected, actual** and tell me.

### 1. Login
- [ ] **1.1** The "Sign in" button is greyed out while email/password are empty.
- [ ] **1.2** Type a password shorter than 8 characters → button stays disabled.
- [ ] **1.3** Demo email + wrong password (`WrongPass123`) → red "Email or password is incorrect."
- [ ] **1.4** Demo email + `Password123!` → spinner, then the Dashboard appears.

### 2. Sign up
- [ ] **2.1** Tap "Create a new account" → a Full name field appears.
- [ ] **2.2** Sign up with `demo@vaultly.test` → "An account with this email already exists."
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

## B1b. Phase 3 — paying other people (mock, no setup needed)

The mock has two other customers you can pay:

| Name | Account number |
|---|---|
| Ayesha Khan | `1002003004` (already saved as "Ayesha (sister)") |
| Bilal Ahmed | `2003004005` |

Your own demo accounts are `1000000001` (Main) and `1000000002` (Savings).
Limits for money sent to **other people**: **Rs 500,000 per transfer** and **Rs 1,000,000 per day**. Moving money between your own accounts has no limit.

### 18. Account numbers
- [ ] **18.1** Dashboard rows show "Checking · •••• 0001" and "Savings · •••• 0002".
- [ ] **18.2** Open Main Account. The top shows **Account number 1000000001**. Tap the copy icon → it turns into a ✓.

### 19. Payees list
- [ ] **19.1** Dashboard → **Send money → Pay someone** → "Ayesha (sister)" with `A***** K*** · •••• 3004`.
- [ ] **19.2** Swipe the row left → **Delete** → a confirmation appears → **Delete payee** → the list shows "No payees yet" with an **Add payee** button.

### 20. Add a payee
- [ ] **20.1** Tap **+**. "Verify account" stays greyed out until you've typed exactly 10 digits.
- [ ] **20.2** Type `9999999999` → Verify → "No Vaultly account has this number…".
- [ ] **20.3** Type `1000000001` (your own) → Verify → it shows `D*** U***` (your own masked name). Add a nickname → Save → "That's your own account…". (Verifying works on purpose, but saving yourself is blocked.)
- [ ] **20.4** Type `2003004005` → Verify → a green ✓ `B**** A****` appears and the cursor jumps to Nickname. Type `Bilal` → **Save** → Bilal is in the list.
- [ ] **20.5** Add `2003004005` again → "You've already saved this account as a payee."
- [ ] **20.6** Verify a number, then change one digit → the green name disappears and you must verify again.

### 21. Send money to a payee
- [ ] **21.1** Tap **Bilal**. "From" defaults to Main Account. The footer shows "Up to Rs 500,000 per transfer. Rs 1,000,000 of your Rs 1,000,000 daily limit left today."
- [ ] **21.2** Type `600000` → a red "Max per transfer is Rs 500,000" and Review is greyed out.
- [ ] **21.3** Type an amount bigger than Main Account's balance (shown in the From picker) but under 500,000, e.g. `499000` → "Not enough balance. Available: …".
- [ ] **21.4** Back to Main Account. Type `5000` with the note `Dinner` → **Review payment** → "Send Rs 5,000 to Bilal?" → **Send now**.
- [ ] **21.5** The receipt sheet shows a green ✓, the amount, To (Bilal + masked name/number), From, Note, Date and Reference.
- [ ] **21.6** Tap **Share receipt** → the share sheet shows a picture of the receipt. Save it to Photos (or AirDrop) and check that it looks right.
- [ ] **21.7** Tap **Done** → you're back on the payee list. Go back to the Dashboard → Main Account is Rs 5,000 lower. Its history shows "Dinner → Bilal Ahmed".

### 22. Daily limit
- [ ] **22.1** Open Bilal, set **From: Savings** (it has a Rs 1.5m "Plot sale" deposit), and pay `500000`. Then pay `400000` the same way. Open Bilal again → the footer says **Rs 95,000** left today (1,000,000 − 5,000 − 500,000 − 400,000).
- [ ] **22.2** Type `100000` → "You can send Rs 95,000 more today."
- [ ] **22.3** Transfers **between your own accounts** still work for any amount you have (Dashboard → Between my accounts).

### 23. Own-account transfer receipt
- [ ] **23.1** Dashboard → **Between my accounts** → Main → Savings, `1000` → Review → Send → the receipt screen appears (To: Savings, "Your account · •••• 0002"). **Done** closes it, and the balances are updated.

### 24. Offline
- [ ] **24.1** With `-mockOffline` on (see 17.2), you can't get past the dashboard. Turn it off again.

## B1c. Phase 4.1 — Face ID app lock (mock, no setup needed)

**Set up Face ID in the Simulator first:** menu bar → **Features → Face ID → Enrolled** (tick it). Without this the simulator has no Face ID and no passcode, so the lock can't work there (see 25.6).
To answer a Face ID prompt: **Features → Face ID → Matching Face** (unlocks) or **Non-matching Face** (fails).

### 25. App lock
- [ ] **25.1** Sign in with the demo account → you go straight to the Dashboard (no Face ID: you just typed your password).
- [ ] **25.2** Scroll down → a **Security** section with **Lock with Face ID** switched on, and a **Lock now** button.
- [ ] **25.3** Tap **Lock now** → the "Vaultly is locked" screen, and the Face ID prompt opens by itself. Choose **Matching Face** → the Dashboard is back.
- [ ] **25.4** Lock now → **Non-matching Face** → iOS says "Face Not Recognized" → tap **Not now** → you stay on the lock screen, with no red error, and the prompt does **not** keep reopening. Tap **Unlock with Face ID** → Matching Face → unlocked.
- [ ] **25.5** Lock now → tap **Sign out** on the lock screen → the Login screen.
- [ ] **25.6** Turn **Lock with Face ID** off → Lock now disappears. Stop and run the app again, sign in → it's still off. Turn it back on.
- [ ] **25.7** **Background timer (fast version):** Xcode → Product → Scheme → Edit Scheme → Run → Arguments → add `-appLockTimeout` and `10` (two separate lines). Run, sign in, go to the Home screen (⇧⌘H), wait **15 seconds**, open Vaultly → locked. Do it again but come back after **5 seconds** → not locked. Untick the two arguments afterwards (the real timer is 5 minutes).
- [ ] **25.8** While locked, open the app switcher (⇧⌘H twice) → no balances visible.
- [ ] **25.9** With Face ID **not** enrolled (Features → Face ID → untick Enrolled) the Security section says to set up Face ID or a passcode, and the app never locks.

On a **real iPhone** the lock also opens when you reopen the app after it was closed, as long as you were signed in to real Supabase (the mock forgets your session when the app closes).

## B1d. Phase 4.2 — app PIN (mock, no setup needed)

Keep Face ID enrolled (Features → Face ID → Enrolled).

### 26. Vaultly PIN
- [ ] **26.1** Dashboard → Security → **Set up a Vaultly PIN** → try `123456` → "too easy to guess".
- [ ] **26.2** Enter `482913`, then a different PIN → "didn't match", start again. Enter `482913` twice → the sheet closes and **Change PIN** / **Remove PIN** appear.
- [ ] **26.3** **Lock now** → Face ID opens → Non-matching Face → **Not now** → the number pad is on the lock screen.
- [ ] **26.4** Type a wrong PIN → "Wrong PIN. 4 tries left." Type `482913` → unlocked.
- [ ] **26.5** **Change PIN** → it asks for the current PIN first. **Remove PIN** → also asks for it.
- [ ] **26.6** Lock now → 5 wrong PINs → you're signed out. Sign in again → the PIN is gone.
- [ ] **26.7** Set a PIN again, then untick Face ID **Enrolled** → Lock now → only the number pad, no Face ID button.

## B1e. Phase 4.3 — confirming payments (mock, no setup needed)

### 27. Confirm payments and new payees
- [ ] **27.1** Face ID enrolled: Pay someone → Ayesha → 100 → Review → Send now → Face ID opens → Matching Face → receipt.
- [ ] **27.2** Again, but **Non-matching Face** → Not now → with a PIN set, the PIN pad appears; **Cancel** → nothing is sent and the balance is unchanged.
- [ ] **27.3** Add payee → account `2003004005` → Verify → nickname → **Save** → it asks before saving.
- [ ] **27.4** Turn the app lock **off** → paying still asks.
- [ ] **27.5** Face ID not enrolled and no PIN → Send now → "Set up a Vaultly PIN…", nothing is sent.
- [ ] **27.6** 5 wrong PINs on the confirm pad → signed out.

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

`supabase/tests/core_banking_test.sql` has 13 checks and `supabase/tests/payees_test.sql` has 15 (payees, limits, name masking). Core banking checks:

- sign-up creates a profile and an account
- RLS: a user sees only their own accounts and balances
- a transfer moves money, and retrying with the same key doesn't charge twice
- no overdraft, and no spending from someone else's account
- clients can't write the ledger directly
- the ledger can't be edited, even by the database owner

These run automatically on GitHub (**Supabase CI** workflow) whenever `supabase/` changes.

To run them on your Mac you need Docker Desktop (running) and the Supabase CLI (`brew install supabase/tap/supabase`), then, from the project folder:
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
Simulator: iPhone 17, iOS 27.0
```
