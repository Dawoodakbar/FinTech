-- Phase 3: account numbers, payees and transfer limits.  Run with:  supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select plan(15);

-- ---------- Arrange: Carol (sender) and Dave (receiver) ----------
insert into auth.users (id, email, raw_user_meta_data) values
    ('33333333-3333-3333-3333-333333333333', 'carol@test.local', '{"full_name":"Carol Jones"}'),
    ('44444444-4444-4444-4444-444444444444', 'dave@test.local',  '{"full_name":"Dave"}');

create temp table ids as
select (select id             from public.accounts where owner_id = '33333333-3333-3333-3333-333333333333') as carol_acct,
       (select account_number from public.accounts where owner_id = '33333333-3333-3333-3333-333333333333') as carol_number,
       (select id             from public.accounts where owner_id = '44444444-4444-4444-4444-444444444444') as dave_acct,
       (select account_number from public.accounts where owner_id = '44444444-4444-4444-4444-444444444444') as dave_number;
grant select on ids to authenticated;

-- Give Carol Rs 2,000,000 so balance is never the problem in these tests.
with tx as (
    insert into public.transactions (created_by, idempotency_key, kind, description)
    values (null, 'seed-deposit-carol', 'deposit', 'Opening deposit') returning id
)
insert into public.ledger_entries (transaction_id, account_id, amount_minor)
select tx.id, ids.carol_acct, 200000000 from tx, ids;

select matches((select carol_number from ids), '^[0-9]{10}$', 'new accounts get a 10-digit account number');
select is(public.mask_name('Carol Jones'), 'C**** J****', 'mask_name hides most of the name');

-- ---------- Act as Carol ----------
set local role authenticated;
set local request.jwt.claims = '{"sub":"33333333-3333-3333-3333-333333333333","role":"authenticated"}';

select is((select holder_name from public.lookup_account((select dave_number from ids))), 'D***',
          'lookup shows only the masked holder name');
select throws_ok($$ select * from public.lookup_account('12345') $$,
                 '22023', 'invalid account number', 'malformed account numbers are rejected');
select throws_ok($$ select public.add_payee('Me', (select carol_number from ids)) $$,
                 '22023', 'cannot add your own account as a payee', 'cannot add yourself as a payee');
select lives_ok($$ select public.add_payee('Dave', (select dave_number from ids)) $$,
                'Carol can save Dave as a payee');
select throws_ok($$ select public.add_payee('Dave again', (select dave_number from ids)) $$,
                 '23505', 'payee already added', 'the same account cannot be added twice');
select throws_ok($$ insert into public.payees (owner_id, account_id, nickname, account_number, holder_name)
                    select '33333333-3333-3333-3333-333333333333', dave_acct, 'x', dave_number, 'x' from ids $$,
                 '42501', null, 'clients cannot insert payees directly');

-- Rs 400,000 — under both limits.
select lives_ok($$ select public.pay_payee((select id from public.payees limit 1), (select carol_acct from ids),
                                           40000000, 'pay-key-00001', 'Rent') $$,
                'Carol can pay Dave');
select is((select used_today_minor from public.get_transfer_limits()), 40000000::bigint,
          'the payment counts toward today''s limit');
select throws_ok($$ select public.pay_payee((select id from public.payees limit 1), (select carol_acct from ids),
                                            60000000, 'pay-key-00002') $$,
                 '22023', 'over per-transfer limit', 'Rs 600,000 in one go is over the per-transfer limit');
select lives_ok($$ select public.pay_payee((select id from public.payees limit 1), (select carol_acct from ids),
                                           40000000, 'pay-key-00003') $$,
                'a second Rs 400,000 is still within the daily limit (800k used)');
select throws_ok($$ select public.pay_payee((select id from public.payees limit 1), (select carol_acct from ids),
                                            30000000, 'pay-key-00004') $$,
                 '22023', 'over daily limit', 'Rs 300,000 more would pass the Rs 1,000,000 daily limit');
select throws_ok($$ select public.transfer_funds((select carol_acct from ids), (select dave_acct from ids),
                                                 30000000, 'pay-key-00005') $$,
                 '22023', 'over daily limit', 'limits also apply when calling transfer_funds directly');

-- ---------- Act as Dave ----------
reset role;
create temp table carol_payee as select id from public.payees;
grant select on carol_payee to authenticated;
set local role authenticated;
set local request.jwt.claims = '{"sub":"44444444-4444-4444-4444-444444444444","role":"authenticated"}';

select throws_ok($$ select public.pay_payee((select id from carol_payee), (select dave_acct from ids), 100, 'pay-key-00006') $$,
                 'P0002', 'payee not found', 'Dave cannot use Carol''s payee');

select * from finish();
rollback;
