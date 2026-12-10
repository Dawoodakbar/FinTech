-- Run with:  supabase test db
-- Each test file runs inside a transaction that is rolled back, so nothing persists.
begin;
create extension if not exists pgtap with schema extensions;
select plan(13);

-- ---------- Arrange: two customers (signup trigger gives each a profile + account) ----------
insert into auth.users (id, email, raw_user_meta_data) values
    ('11111111-1111-1111-1111-111111111111', 'alice@test.local', '{"full_name":"Alice"}'),
    ('22222222-2222-2222-2222-222222222222', 'bob@test.local',   '{"full_name":"Bob"}');

create temp table ids as
select (select id from public.accounts where owner_id = '11111111-1111-1111-1111-111111111111') as alice_acct,
       (select id from public.accounts where owner_id = '22222222-2222-2222-2222-222222222222') as bob_acct;
grant select on ids to authenticated;

-- Seed Alice with 100.00 (10000 minor units) — as the database owner, like a bank deposit job would.
with tx as (
    insert into public.transactions (created_by, idempotency_key, kind, description)
    values (null, 'seed-deposit-0001', 'deposit', 'Opening deposit') returning id
)
insert into public.ledger_entries (transaction_id, account_id, amount_minor)
select tx.id, ids.alice_acct, 10000 from tx, ids;

select is((select full_name from public.profiles where id = '11111111-1111-1111-1111-111111111111'),
          'Alice', 'signup creates a profile');
select isnt((select alice_acct from ids), null, 'signup opens a checking account');

-- ---------- Act as Alice ----------
set local role authenticated;
set local request.jwt.claims = '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}';

select is((select count(*)::int from public.accounts), 1, 'RLS: Alice sees only her own account');
select is((select count(*)::int from public.account_balances), 1, 'RLS: Alice sees only her own balance');
select is((select balance_minor from public.account_balances), 10000::bigint, 'opening balance is 100.00');

select lives_ok(
    $$ select public.transfer_funds((select alice_acct from ids), (select bob_acct from ids), 2500, 'transfer-key-0001', 'Lunch') $$,
    'Alice can send 25.00 to Bob');

select is((select balance_minor from public.account_balances), 7500::bigint, 'Alice balance is 75.00 after transfer');

select is(
    public.transfer_funds((select alice_acct from ids), (select bob_acct from ids), 2500, 'transfer-key-0001', 'Lunch'),
    (select id from public.transactions where idempotency_key = 'transfer-key-0001'),
    'retrying with the same idempotency key returns the original transaction');

select is((select balance_minor from public.account_balances), 7500::bigint, 'retry did not charge twice');

select throws_ok(
    $$ select public.transfer_funds((select alice_acct from ids), (select bob_acct from ids), 999999, 'transfer-key-0002') $$,
    '22023', 'insufficient funds', 'cannot overdraw');

select throws_ok(
    $$ select public.transfer_funds((select bob_acct from ids), (select alice_acct from ids), 100, 'transfer-key-0003') $$,
    '42501', 'source account not found', 'cannot spend from someone else''s account');

select throws_ok(
    $$ insert into public.ledger_entries (transaction_id, account_id, amount_minor)
       select id, (select alice_acct from ids), 1000000 from public.transactions limit 1 $$,
    '42501', null, 'clients cannot write ledger entries directly');

-- ---------- Back to database owner ----------
reset role;
select throws_ok(
    $$ update public.ledger_entries set amount_minor = 1 $$,
    'P0001', null, 'ledger is append-only, even for the owner');

select * from finish();
rollback;
