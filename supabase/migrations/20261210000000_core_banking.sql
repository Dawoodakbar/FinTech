-- =====================================================================
-- Core banking schema for Supabase (Postgres)
--
-- Rules:
--   * Money is BIGINT minor units (cents/paisa). Never float.
--   * Balances are DERIVED from an append-only double-entry ledger.
--   * Clients can only READ their own rows (Row Level Security).
--   * Money only moves through the transfer_funds() function.
-- =====================================================================

-- ---------- Profiles (1:1 with auth.users) ----------
create table public.profiles (
    id          uuid primary key references auth.users (id) on delete cascade,
    full_name   text not null default '',
    created_at  timestamptz not null default now()
);

-- ---------- Accounts ----------
create table public.accounts (
    id          uuid primary key default gen_random_uuid(),
    owner_id    uuid not null references auth.users (id) on delete restrict,
    name        text not null,
    currency    char(3) not null default 'PKR',
    type        text not null check (type in ('checking', 'savings')),
    status      text not null default 'active' check (status in ('active', 'frozen', 'closed')),
    created_at  timestamptz not null default now()
);
create index accounts_owner_idx on public.accounts (owner_id);

-- ---------- Ledger ----------
-- One row per business event (transfer, deposit, fee...).
create table public.transactions (
    id               uuid primary key default gen_random_uuid(),
    created_by       uuid references auth.users (id),
    idempotency_key  text not null,
    kind             text not null check (kind in ('transfer', 'deposit', 'withdrawal', 'fee', 'reversal')),
    description      text not null default '',
    created_at       timestamptz not null default now(),
    unique (created_by, idempotency_key)
);

-- Double entry: the entries of one transaction always sum to zero.
create table public.ledger_entries (
    id              uuid primary key default gen_random_uuid(),
    transaction_id  uuid not null references public.transactions (id),
    account_id      uuid not null references public.accounts (id),
    amount_minor    bigint not null check (amount_minor <> 0),   -- + credit, - debit
    created_at      timestamptz not null default now()
);
create index ledger_entries_account_idx on public.ledger_entries (account_id, created_at desc);
create index ledger_entries_transaction_idx on public.ledger_entries (transaction_id);

-- Ledger is append-only: corrections are new 'reversal' transactions.
create function public.prevent_ledger_mutation() returns trigger
language plpgsql as $$
begin
    raise exception 'ledger is append-only (% on %)', tg_op, tg_table_name;
end;
$$;

create trigger transactions_append_only before update or delete on public.transactions
    for each row execute function public.prevent_ledger_mutation();
create trigger ledger_entries_append_only before update or delete on public.ledger_entries
    for each row execute function public.prevent_ledger_mutation();

-- ---------- Balances (derived, respects RLS of the caller) ----------
create view public.account_balances with (security_invoker = true) as
select a.id as account_id,
       a.owner_id,
       a.currency,
       coalesce(sum(e.amount_minor), 0)::bigint as balance_minor
from public.accounts a
left join public.ledger_entries e on e.account_id = a.id
group by a.id;

-- ---------- Row Level Security ----------
alter table public.profiles       enable row level security;
alter table public.accounts       enable row level security;
alter table public.transactions   enable row level security;
alter table public.ledger_entries enable row level security;

create policy "own profile: read"   on public.profiles for select to authenticated using (id = (select auth.uid()));
create policy "own profile: update" on public.profiles for update to authenticated
    using (id = (select auth.uid())) with check (id = (select auth.uid()));

create policy "own accounts: read" on public.accounts for select to authenticated
    using (owner_id = (select auth.uid()));

create policy "own entries: read" on public.ledger_entries for select to authenticated
    using (exists (select 1 from public.accounts a
                   where a.id = ledger_entries.account_id and a.owner_id = (select auth.uid())));

create policy "own transactions: read" on public.transactions for select to authenticated
    using (exists (select 1 from public.ledger_entries e
                   join public.accounts a on a.id = e.account_id
                   where e.transaction_id = transactions.id and a.owner_id = (select auth.uid())));

-- No insert/update/delete policies: clients can never write money tables directly.

-- ---------- New user -> profile + first checking account ----------
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    insert into public.profiles (id, full_name)
    values (new.id, coalesce(new.raw_user_meta_data ->> 'full_name', ''));
    insert into public.accounts (owner_id, name, type)
    values (new.id, 'Main Account', 'checking');
    return new;
end;
$$;

create trigger on_auth_user_created after insert on auth.users
    for each row execute function public.handle_new_user();

-- ---------- Money movement ----------
-- Atomic, idempotent transfer between two accounts. Caller must own the source account.
create function public.transfer_funds(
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

revoke all on function public.transfer_funds(uuid, uuid, bigint, text, text) from public, anon;
grant execute on function public.transfer_funds(uuid, uuid, bigint, text, text) to authenticated;
revoke all on function public.handle_new_user() from public, anon, authenticated;
