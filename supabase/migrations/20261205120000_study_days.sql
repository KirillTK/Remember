-- study_days: one row per user and local calendar day the user studied (plan done flag, new /
-- reviewed word counts, finished games). Source of the streak calendar in Account; synced
-- offline-first so the history survives a reinstall.
--
-- Security model:
-- * Signed-in users (`authenticated`) may SELECT, INSERT and UPDATE their own rows only (RLS scoped
--   by (select auth.uid()) = user_id, WITH CHECK on INSERT and UPDATE).
-- * No DELETE grant or policy: a day is removed only with the account (on delete cascade from
--   auth.users) or marked with `deleted_at` (soft delete). `anon` has no privileges.
-- * user_id defaults to auth.uid(). updated_at is server-assigned (trigger, like words).
-- * Concurrent devices must never lose a studied day: the BEFORE UPDATE trigger
--   private.study_days_merge() makes every update monotonic (plan_done OR, counters greatest,
--   created_at least) and pins id, user_id and day. The client pushes its merged values and reads the
--   merged row back. `deleted_at` comes from the new row (the client controls tombstone and revival).
-- * The upper bound of `day` (today + 2) is enforced by the client validator only: CHECK constraints
--   cannot use current_date.
-- * No SECURITY DEFINER functions.

begin;

create table public.study_days (
    id uuid not null,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    day date not null
        constraint study_days_day_plausible check (day >= '2020-01-01'),
    plan_done boolean not null default false,
    new_words integer not null default 0
        constraint study_days_new_words_range check (new_words between 0 and 100000),
    reviewed_words integer not null default 0
        constraint study_days_reviewed_words_range check (reviewed_words between 0 and 100000),
    games_finished integer not null default 0
        constraint study_days_games_finished_range check (games_finished between 0 and 10000),
    created_at timestamptz not null,
    updated_at timestamptz not null default now(),
    deleted_at timestamptz,
    primary key (user_id, id),
    constraint study_days_user_day_key unique (user_id, day)
);

comment on table public.study_days is 'One row per user and local calendar day studied; monotonic merge on update.';
comment on column public.study_days.day is 'The device calendar''s local date when the study was recorded.';

create function private.study_days_merge() returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
    new.id := old.id;
    new.user_id := old.user_id;
    new.day := old.day;
    new.plan_done := old.plan_done or new.plan_done;
    new.new_words := greatest(old.new_words, new.new_words);
    new.reviewed_words := greatest(old.reviewed_words, new.reviewed_words);
    new.games_finished := greatest(old.games_finished, new.games_finished);
    new.created_at := least(old.created_at, new.created_at);
    return new;
end
$$;
revoke all on function private.study_days_merge() from public, anon, authenticated;

-- Fires before study_days_set_server_updated_at (trigger names are ordered alphabetically).
create trigger study_days_merge
    before update on public.study_days
    for each row execute function private.study_days_merge();

create trigger study_days_set_server_updated_at
    before insert or update on public.study_days
    for each row execute function private.set_server_updated_at();

-- Keyset pull: where user_id = $1 and (updated_at, id) after the cursor, ordered.
create index study_days_user_id_updated_at_id_idx on public.study_days (user_id, updated_at, id);

alter table public.study_days enable row level security;

revoke all on table public.study_days from anon, authenticated;
grant select, insert, update on table public.study_days to authenticated;

create policy study_days_select_own on public.study_days
    for select to authenticated
    using ((select auth.uid()) = user_id);

create policy study_days_insert_own on public.study_days
    for insert to authenticated
    with check ((select auth.uid()) = user_id);

create policy study_days_update_own on public.study_days
    for update to authenticated
    using ((select auth.uid()) = user_id)
    with check ((select auth.uid()) = user_id);

commit;
