set local lock_timeout = '4s';
-- Snapshot existing orders once. Later edits and deliveries keep their original term.
alter table public.orders add column term smallint not null default 1 check (term in (1,2));
alter table public.orders alter column term set default 2;

-- Keep separately priced duplicates in the second term, preserving both IDs.
lock table public.books in share row exclusive mode;
update public.books as b
set term = 1
where b.term = 2 and not exists (
  select 1 from public.books as old
  where old.term = 1 and lower(trim(old.name)) = lower(trim(b.name))
);
notify pgrst, 'reload schema';
