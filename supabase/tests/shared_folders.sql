-- Checks for migration shared_folders: insert-only RLS (WITH CHECK), no select/update/delete for any API role,
-- no anon access, CHECK constraints and the cascade on account deletion.
-- One transaction that is rolled back: no data is left behind.
--
--   psql -v ON_ERROR_STOP=1 -f supabase/tests/shared_folders.sql

begin;

insert into auth.users (id, aud, role, is_anonymous) values
    ('00000000-0000-4000-8000-0000000000a6', 'authenticated', 'authenticated', false),
    ('00000000-0000-4000-8000-0000000000b6', 'authenticated', 'authenticated', false);

do $$
begin
    assert not has_table_privilege('anon', 'public.shared_folders', 'select')
       and not has_table_privilege('anon', 'public.shared_folders', 'insert'), 'anon has no privilege';
    assert not has_table_privilege('authenticated', 'public.shared_folders', 'select'), 'no select grant';
    assert not has_table_privilege('authenticated', 'public.shared_folders', 'update'), 'no update grant';
    assert not has_table_privilege('authenticated', 'public.shared_folders', 'delete'), 'no delete grant';
end $$;

-- ---------------------------------------------------------------- user A
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000a6","role":"authenticated","is_anonymous":false}', true);
set local role authenticated;

insert into public.shared_folders (id, name, term_language, translation_language, words) values
    ('00000000-0000-4000-8000-0000000a06f1', 'Food', 'pl', 'ru', '[{"term":"chleb","translation":"хлеб"}]');

do $$
begin
    begin
        perform count(*) from public.shared_folders;
        assert false, 'owner must not select';
    exception when insufficient_privilege then null;
    end;
    begin
        update public.shared_folders set name = 'x';
        assert false, 'update must be denied';
    exception when insufficient_privilege then null;
    end;
    begin
        delete from public.shared_folders;
        assert false, 'delete must be denied';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into public.shared_folders (id, user_id, name, term_language, translation_language, words) values
            ('00000000-0000-4000-8000-0000000a06f2', '00000000-0000-4000-8000-0000000000b6', 'x', 'pl', 'ru', '[1]');
        assert false, 'WITH CHECK must reject another user_id';
    exception when insufficient_privilege then null;
    end;
end $$;

-- CHECK constraints (each statement must fail).
do $$
declare
    bad text[] := array[
        $q$('00000000-0000-4000-8000-0000000a06c1', '', 'pl', 'ru', '[1]')$q$,
        $q$('00000000-0000-4000-8000-0000000a06c2', repeat('a', 201), 'pl', 'ru', '[1]')$q$,
        $q$('00000000-0000-4000-8000-0000000a06c3', 'x', 'PL', 'ru', '[1]')$q$,
        $q$('00000000-0000-4000-8000-0000000a06c4', 'x', 'pl', 'r', '[1]')$q$,
        $q$('00000000-0000-4000-8000-0000000a06c5', 'x', 'pl', 'pl', '[1]')$q$,
        $q$('00000000-0000-4000-8000-0000000a06c6', 'x', 'pl', 'ru', '{"a":1}')$q$,
        $q$('00000000-0000-4000-8000-0000000a06c7', 'x', 'pl', 'ru', '[]')$q$,
        $q$('00000000-0000-4000-8000-0000000a06c8', 'x', 'pl', 'ru', (select jsonb_agg(1) from generate_series(1, 2001)))$q$
    ];
    stmt text;
begin
    foreach stmt in array bad loop
        begin
            execute 'insert into public.shared_folders (id, name, term_language, translation_language, words) values ' || stmt;
            assert false, 'CHECK must reject: ' || stmt;
        exception when check_violation then null;
        end;
    end loop;
end $$;

-- ---------------------------------------------------------------- user B and anon
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000b6","role":"authenticated","is_anonymous":false}', true);
do $$
begin
    begin
        perform count(*) from public.shared_folders;
        assert false, 'B must not select';
    exception when insufficient_privilege then null;
    end;
end $$;

reset role;
set local role anon;
do $$
begin
    begin
        perform count(*) from public.shared_folders;
        assert false, 'anon must not select';
    exception when insufficient_privilege then null;
    end;
end $$;

-- ---------------------------------------------------------------- cascade
reset role;
do $$
begin
    assert (select count(*) from public.shared_folders) = 1, 'setup: one snapshot';
    delete from auth.users where id = '00000000-0000-4000-8000-0000000000a6';
    assert (select count(*) from public.shared_folders) = 0, 'snapshot cascades with the account';
end $$;

rollback;
