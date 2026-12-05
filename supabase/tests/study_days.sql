-- Checks for migration study_days: owner scoping under RLS (USING and WITH CHECK), no anon access, no
-- delete, the exact client upsert, the monotonic merge trigger (plan_done OR, counters greatest, pinned
-- id/user_id/day), soft delete, CHECK constraints, the unique day and the privileges of the merge function.
-- One transaction that is rolled back: no data is left behind.
--
--   psql -v ON_ERROR_STOP=1 -f supabase/tests/study_days.sql

begin;

insert into auth.users (id, aud, role, is_anonymous) values
    ('00000000-0000-4000-8000-0000000000a5', 'authenticated', 'authenticated', false),
    ('00000000-0000-4000-8000-0000000000b5', 'authenticated', 'authenticated', false);

-- The merge function is not callable through the API (superuser check).
do $$
begin
    assert not has_function_privilege('anon', 'private.study_days_merge()', 'execute'),
        'anon must not execute private.study_days_merge';
    assert not has_function_privilege('authenticated', 'private.study_days_merge()', 'execute'),
        'authenticated must not execute private.study_days_merge';
end $$;

-- ---------------------------------------------------------------- user A
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000a5","role":"authenticated","is_anonymous":false}', true);
set local role authenticated;

-- user_id defaults to auth.uid(); updated_at is server time with ms precision.
insert into public.study_days (id, day, plan_done, new_words, reviewed_words, games_finished, created_at) values
    ('00000000-0000-4000-8000-0000000a05d1', '2026-12-04', false, 2, 3, 0, now()),
    ('00000000-0000-4000-8000-0000000a05d2', '2026-12-05', false, 1, 0, 0, now());

do $$
declare
    stamp timestamptz;
begin
    select updated_at into stamp from public.study_days where id = '00000000-0000-4000-8000-0000000a05d1';
    assert stamp = date_trunc('milliseconds', stamp), 'updated_at has ms precision';
    assert (select user_id from public.study_days where id = '00000000-0000-4000-8000-0000000a05d1')
           = '00000000-0000-4000-8000-0000000000a5', 'user_id defaults to auth.uid()';
    assert (select count(*) from public.study_days) = 2, 'A sees its rows';
end $$;

-- The exact client upsert (SupabaseSyncRemote.upsertStudyDays): raising values, then a push of lower values.
-- plan_done stays true and the counters keep the greatest value (monotonic merge).
do $$
declare
    row_ public.study_days;
    first_stamp timestamptz;
begin
    insert into public.study_days as t (id, user_id, day, plan_done, new_words, reviewed_words, games_finished,
                                         created_at, deleted_at)
    values ('00000000-0000-4000-8000-0000000a05d1', '00000000-0000-4000-8000-0000000000a5', '2026-12-04',
            true, 5, 3, 1, now(), null)
    on conflict (user_id, id) do update set
        id = excluded.id, user_id = excluded.user_id, day = excluded.day, plan_done = excluded.plan_done,
        new_words = excluded.new_words, reviewed_words = excluded.reviewed_words,
        games_finished = excluded.games_finished, created_at = excluded.created_at,
        deleted_at = excluded.deleted_at
    returning * into row_;
    assert row_.plan_done and row_.new_words = 5 and row_.reviewed_words = 3 and row_.games_finished = 1,
        'upsert returns the merged row';
    first_stamp := row_.updated_at;

    insert into public.study_days as t (id, user_id, day, plan_done, new_words, reviewed_words, games_finished,
                                         created_at, deleted_at)
    values ('00000000-0000-4000-8000-0000000a05d1', '00000000-0000-4000-8000-0000000000a5', '2026-12-04',
            false, 1, 9, 0, now(), null)
    on conflict (user_id, id) do update set
        id = excluded.id, user_id = excluded.user_id, day = excluded.day, plan_done = excluded.plan_done,
        new_words = excluded.new_words, reviewed_words = excluded.reviewed_words,
        games_finished = excluded.games_finished, created_at = excluded.created_at,
        deleted_at = excluded.deleted_at
    returning * into row_;
    assert row_.plan_done, 'plan_done is never cleared';
    assert row_.new_words = 5, 'new_words keeps the greater value';
    assert row_.reviewed_words = 9, 'reviewed_words takes the greater value';
    assert row_.games_finished = 1, 'games_finished keeps the greater value';
    assert row_.updated_at > first_stamp, 'update bumps updated_at';
end $$;

-- id, user_id and day are pinned on update.
update public.study_days set day = '2026-01-01', user_id = '00000000-0000-4000-8000-0000000000b5'
where id = '00000000-0000-4000-8000-0000000a05d1';
do $$
begin
    assert (select day from public.study_days where id = '00000000-0000-4000-8000-0000000a05d1') = '2026-12-04',
        'day is pinned';
    assert (select user_id from public.study_days where id = '00000000-0000-4000-8000-0000000a05d1')
           = '00000000-0000-4000-8000-0000000000a5', 'user_id is pinned';
end $$;

-- Soft delete and revival through deleted_at.
update public.study_days set deleted_at = now() where id = '00000000-0000-4000-8000-0000000a05d2';
do $$
begin
    assert (select deleted_at from public.study_days where id = '00000000-0000-4000-8000-0000000a05d2') is not null,
        'soft delete sets deleted_at';
end $$;
update public.study_days set deleted_at = null where id = '00000000-0000-4000-8000-0000000a05d2';
do $$
begin
    assert (select deleted_at from public.study_days where id = '00000000-0000-4000-8000-0000000a05d2') is null,
        'revival clears deleted_at';
end $$;

-- One row per day: another id for the same day is rejected.
do $$
begin
    begin
        insert into public.study_days (id, day, created_at)
        values ('00000000-0000-4000-8000-0000000a05d9', '2026-12-04', now());
        raise exception 'FAIL: second row for the same day accepted';
    exception when unique_violation then null;
    end;
end $$;

-- CHECK constraints.
do $$
begin
    begin
        insert into public.study_days (id, day, new_words, created_at)
        values ('00000000-0000-4000-8000-0000000a05e1', '2026-12-06', -1, now());
        raise exception 'FAIL: negative new_words accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.study_days (id, day, reviewed_words, created_at)
        values ('00000000-0000-4000-8000-0000000a05e2', '2026-12-06', 100001, now());
        raise exception 'FAIL: huge reviewed_words accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.study_days (id, day, games_finished, created_at)
        values ('00000000-0000-4000-8000-0000000a05e3', '2026-12-06', 10001, now());
        raise exception 'FAIL: huge games_finished accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.study_days (id, day, created_at)
        values ('00000000-0000-4000-8000-0000000a05e4', '2019-12-31', now());
        raise exception 'FAIL: day before 2020 accepted';
    exception when check_violation then null;
    end;
end $$;

-- No delete.
do $$
begin
    begin
        delete from public.study_days;
        raise exception 'FAIL: delete accepted';
    exception when insufficient_privilege then null;
    end;
end $$;

-- ---------------------------------------------------------------- user B
reset role;
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000b5","role":"authenticated","is_anonymous":false}', true);
set local role authenticated;

insert into public.study_days (id, day, plan_done, created_at)
values ('00000000-0000-4000-8000-0000000b05d1', '2026-12-04', true, now());

do $$
declare
    affected integer;
begin
    assert (select count(*) from public.study_days) = 1, 'B sees only its row';
    assert (select count(*) from public.study_days where user_id = '00000000-0000-4000-8000-0000000000a5') = 0,
        'B cannot read A rows';

    -- WITH CHECK: B cannot insert a row for A.
    begin
        insert into public.study_days (id, user_id, day, created_at)
        values ('00000000-0000-4000-8000-0000000b05d2', '00000000-0000-4000-8000-0000000000a5', '2026-12-07', now());
        raise exception 'FAIL: insert for another user accepted';
    exception when insufficient_privilege then null;
    end;

    -- USING: B updates none of A's rows.
    update public.study_days set plan_done = true, new_words = 9
    where id = '00000000-0000-4000-8000-0000000a05d2';
    get diagnostics affected = row_count;
    assert affected = 0, 'B cannot update A rows';

    -- The upsert onto A's id for B is rejected (it would conflict only on B's own key, so it inserts a new row
    -- owned by B; the user_id column is checked against auth.uid()).
    begin
        insert into public.study_days (id, user_id, day, created_at)
        values ('00000000-0000-4000-8000-0000000a05d2', '00000000-0000-4000-8000-0000000000a5', '2026-12-05', now())
        on conflict (user_id, id) do update set plan_done = true;
        raise exception 'FAIL: upsert onto another user row accepted';
    exception when insufficient_privilege then null;
    end;
end $$;

-- ---------------------------------------------------------------- anon
reset role;
set local role anon;
do $$
begin
    begin
        perform count(*) from public.study_days;
        raise exception 'FAIL: anon select accepted';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into public.study_days (id, user_id, day, created_at)
        values ('00000000-0000-4000-8000-0000000c05d1', '00000000-0000-4000-8000-0000000000a5', '2026-12-08', now());
        raise exception 'FAIL: anon insert accepted';
    exception when insufficient_privilege then null;
    end;
end $$;

-- ---------------------------------------------------------------- owner: A's data is intact, cascade works
reset role;
do $$
begin
    assert (select plan_done from public.study_days where id = '00000000-0000-4000-8000-0000000a05d2') = false,
        'A row untouched by B';
    assert (select count(*) from pg_indexes where tablename = 'study_days'
                and indexname = 'study_days_user_id_updated_at_id_idx') = 1, 'keyset index exists';
end $$;
delete from auth.users where id = '00000000-0000-4000-8000-0000000000a5';
do $$
begin
    assert (select count(*) from public.study_days where user_id = '00000000-0000-4000-8000-0000000000a5') = 0,
        'A rows removed with the account';
    assert (select count(*) from public.study_days) = 1, 'B row stays';
end $$;

rollback;
