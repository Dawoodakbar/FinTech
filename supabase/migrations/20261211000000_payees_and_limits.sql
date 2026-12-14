-- =====================================================================
-- Phase 3: paying other customers
--
--   * Every account gets a public 10-digit account number.
--   * Payees: other customers' accounts a user has saved.
--   * Limits on money sent to OTHER people (per transfer + per day).
--     Moving money between your own accounts is not limited.
--   * transfer_funds() now enforces the limits, so they can't be skipped
--     by calling it directly.
-- =====================================================================

-- ---------- Account numbers ----------
create function public.generate_account_number() returns text
language plpgsql set search_path = '' as $$
declare
    v_number text;
begin
    loop
        v_number := lpad((floor(random() * 10000000000))::bigint::text, 10, '0');
        exit when not exists (select 1 from public.accounts where account_number = v_number);
    end loop;
    return v_number;
end;
$$;

alter table public.accounts add column account_number text;
update public.accounts set account_number = public.generate_account_number() where account_number is null;
alter table public.accounts
    alter column account_number set default public.generate_account_number(),
    alter column account_number set not null,
    add constraint accounts_account_number_key unique (account_number),
    add constraint accounts_account_number_format check (account_number ~ '^[0-9]{10}$');

revoke all on function public.generate_account_number() from public, anon, authenticated;

-- "Ayesha Khan" -> "A***** K***": enough to recognise the person, not enough to leak their name.
create function public.mask_name(p_name text) returns text
language sql immutable set search_path = '' as $$
    select coalesce(
        (select string_agg(left(w, 1) || repeat('*', greatest(length(w) - 1, 1)), ' ')
           from regexp_split_to_table(trim(p_name), '\s+') as w
          where w <> ''),
        'FinTech customer');
$$;

-- ---------- Limits ----------
-- A row here overrides the defaults for one customer (set by staff, never by the app).
create table public.transfer_limits (
    owner_id            uuid primary key references auth.users (id) on delete cascade,
    per_transfer_minor  bigint not null check (per_transfer_minor > 0),
    daily_minor         bigint not null check (daily_minor > 0),
    updated_at          timestamptz not null default now()
);
alter table public.transfer_limits enable row level security;
create policy "own limits: read" on public.transfer_limits for select to authenticated
    using (owner_id = (select auth.uid()));

-- Defaults: Rs 500,000 per transfer, Rs 1,000,000 per day (minor units = paisa).
create function public.effective_limits(p_user uuid,
                                        out per_transfer_minor bigint,
                                        out daily_minor bigint)
language sql stable set search_path = '' as $$
    select coalesce((select l.per_transfer_minor from public.transfer_limits l where l.owner_id = p_user), 50000000),
           coalesce((select l.daily_minor        from public.transfer_limits l where l.owner_id = p_user), 100000000);
$$;

-- What the user has sent today (Pakistan time) to accounts they don't own.
create function public.sent_to_others_today(p_user uuid) returns bigint
language sql stable set search_path = '' as $$
    select coalesce(sum(-e.amount_minor), 0)::bigint
      from public.ledger_entries e
      join public.accounts a      on a.id = e.account_id and a.owner_id = p_user
      join public.transactions t  on t.id = e.transaction_id and t.kind = 'transfer'
     where e.amount_minor < 0
       and e.created_at >= (date_trunc('day', now() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi')
       and exists (select 1
                     from public.ledger_entries e2
                     join public.accounts a2 on a2.id = e2.account_id
                    where e2.transaction_id = e.transaction_id
                      and e2.amount_minor > 0
                      and a2.owner_id <> p_user);
$$;

revoke all on function public.effective_limits(uuid) from public, anon, authenticated;
revoke all on function public.sent_to_others_today(uuid) from public, anon, authenticated;

-- For the app: the signed-in user's limits and how much is used today.
create function public.get_transfer_limits()
returns table (per_transfer_minor bigint, daily_minor bigint, used_today_minor bigint)
language plpgsql stable security definer set search_path = '' as $$
declare
    v_user uuid := auth.uid();
begin
    if v_user is null then
        raise exception 'not authenticated' using errcode = '28000';
    end if;
    return query
        select l.per_transfer_minor, l.daily_minor, public.sent_to_others_today(v_user)
          from public.effective_limits(v_user) l;
end;
$$;

-- ---------- Payees ----------
create table public.payees (
    id              uuid primary key default gen_random_uuid(),
    owner_id        uuid not null references auth.users (id) on delete cascade,
    account_id      uuid not null references public.accounts (id) on delete cascade,
    nickname        text not null check (length(trim(nickname)) between 1 and 40),
    account_number  text not null,
    holder_name     text not null,               -- masked, e.g. "A***** K***"
    created_at      timestamptz not null default now(),
    unique (owner_id, account_id)
);
create index payees_owner_idx on public.payees (owner_id);

alter table public.payees enable row level security;
create policy "own payees: read"   on public.payees for select to authenticated
    using (owner_id = (select auth.uid()));
create policy "own payees: delete" on public.payees for delete to authenticated
    using (owner_id = (select auth.uid()));
-- No insert/update policy: payees are only created through add_payee(), which checks the account exists.
grant select, delete on public.payees to authenticated;

-- Confirm an account number before saving it. Returns only the masked holder name.
create function public.lookup_account(p_account_number text)
returns table (holder_name text, currency text)
language plpgsql stable security definer set search_path = '' as $$
begin
    if auth.uid() is null then
        raise exception 'not authenticated' using errcode = '28000';
    end if;
    if p_account_number is null or p_account_number !~ '^[0-9]{10}$' then
        raise exception 'invalid account number' using errcode = '22023';
    end if;
    return query
        select public.mask_name(p.full_name), a.currency::text
          from public.accounts a
          join public.profiles p on p.id = a.owner_id
         where a.account_number = p_account_number and a.status = 'active';
    if not found then
        raise exception 'account not found' using errcode = 'P0002';
    end if;
end;
$$;

create function public.add_payee(p_nickname text, p_account_number text)
returns public.payees
language plpgsql security definer set search_path = '' as $$
declare
    v_user    uuid := auth.uid();
    v_account public.accounts%rowtype;
    v_name    text;
    v_payee   public.payees%rowtype;
begin
    if v_user is null then
        raise exception 'not authenticated' using errcode = '28000';
    end if;
    if p_account_number is null or p_account_number !~ '^[0-9]{10}$' then
        raise exception 'invalid account number' using errcode = '22023';
    end if;
    select * into v_account from public.accounts
     where account_number = p_account_number and status = 'active';
    if v_account.id is null then
        raise exception 'account not found' using errcode = 'P0002';
    end if;
    if v_account.owner_id = v_user then
        raise exception 'cannot add your own account as a payee' using errcode = '22023';
    end if;
    select full_name into v_name from public.profiles where id = v_account.owner_id;

    insert into public.payees (owner_id, account_id, nickname, account_number, holder_name)
    values (v_user, v_account.id, trim(p_nickname), v_account.account_number, public.mask_name(v_name))
    returning * into v_payee;
    return v_payee;
exception
    when unique_violation then
        raise exception 'payee already added' using errcode = '23505';
end;
$$;

-- ---------- transfer_funds(): same as before, plus limits for money sent to other people ----------
create or replace function public.transfer_funds(
    p_from_account    uuid,
    p_to_account      uuid,
    p_amount_minor    bigint,
    p_idempotency_key text,
    p_description     text default ''
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
    v_user     uuid := auth.uid();
    v_existing uuid;
    v_from     public.accounts%rowtype;
    v_to       public.accounts%rowtype;
    v_balance  bigint;
    v_limits   record;
    v_tx       uuid;
begin
    if v_user is null then
        raise exception 'not authenticated' using errcode = '28000';
    end if;
    if p_amount_minor is null or p_amount_minor <= 0 then
        raise exception 'amount must be positive' using errcode = '22023';
    end if;
    if p_from_account = p_to_account then
        raise exception 'cannot transfer to the same account' using errcode = '22023';
    end if;
    if coalesce(length(p_idempotency_key), 0) not between 8 and 100 then
        raise exception 'invalid idempotency key' using errcode = '22023';
    end if;

    -- Retry of a request we already processed: return the original result.
    select id into v_existing from public.transactions
     where created_by = v_user and idempotency_key = p_idempotency_key;
    if found then
        return v_existing;
    end if;

    -- One transfer at a time per customer, so two parallel requests can't both pass the daily limit.
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text, 0));

    -- Lock both accounts in a fixed order to avoid deadlocks.
    perform 1 from public.accounts
     where id in (p_from_account, p_to_account)
     order by id
     for update;

    select * into v_from from public.accounts where id = p_from_account;
    select * into v_to   from public.accounts where id = p_to_account;

    if v_from.id is null or v_from.owner_id <> v_user then
        raise exception 'source account not found' using errcode = '42501';
    end if;
    if v_to.id is null then
        raise exception 'destination account not found' using errcode = '22023';
    end if;
    if v_from.status <> 'active' or v_to.status <> 'active' then
        raise exception 'account is not active' using errcode = '22023';
    end if;
    if v_from.currency <> v_to.currency then
        raise exception 'currency mismatch' using errcode = '22023';
    end if;

    if v_to.owner_id <> v_user then
        select * into v_limits from public.effective_limits(v_user);
        if p_amount_minor > v_limits.per_transfer_minor then
            raise exception 'over per-transfer limit' using errcode = '22023';
        end if;
        if public.sent_to_others_today(v_user) + p_amount_minor > v_limits.daily_minor then
            raise exception 'over daily limit' using errcode = '22023';
        end if;
    end if;

    select coalesce(sum(amount_minor), 0) into v_balance
      from public.ledger_entries where account_id = p_from_account;
    if v_balance < p_amount_minor then
        raise exception 'insufficient funds' using errcode = '22023';
    end if;

    insert into public.transactions (created_by, idempotency_key, kind, description)
    values (v_user, p_idempotency_key, 'transfer', coalesce(p_description, ''))
    returning id into v_tx;

    insert into public.ledger_entries (transaction_id, account_id, amount_minor) values
        (v_tx, p_from_account, -p_amount_minor),
        (v_tx, p_to_account,    p_amount_minor);

    return v_tx;
end;
$$;

-- Pay a saved payee. The app never needs to know the other customer's internal account id.
create function public.pay_payee(
    p_payee_id        uuid,
    p_from_account    uuid,
    p_amount_minor    bigint,
    p_idempotency_key text,
    p_description     text default ''
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
    v_account uuid;
begin
    if auth.uid() is null then
        raise exception 'not authenticated' using errcode = '28000';
    end if;
    select account_id into v_account from public.payees
     where id = p_payee_id and owner_id = auth.uid();
    if v_account is null then
        raise exception 'payee not found' using errcode = 'P0002';
    end if;
    return public.transfer_funds(p_from_account, v_account, p_amount_minor, p_idempotency_key, p_description);
end;
$$;

revoke all on function public.get_transfer_limits() from public, anon;
revoke all on function public.lookup_account(text) from public, anon;
revoke all on function public.add_payee(text, text) from public, anon;
revoke all on function public.pay_payee(uuid, uuid, bigint, text, text) from public, anon;
grant execute on function public.get_transfer_limits() to authenticated;
grant execute on function public.lookup_account(text) to authenticated;
grant execute on function public.add_payee(text, text) to authenticated;
grant execute on function public.pay_payee(uuid, uuid, bigint, text, text) to authenticated;
