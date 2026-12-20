-- Account deletion (Edge Function delete-account): auth.admin.deleteUser hard-deletes the auth.users
-- row, which must remove every row of that user in all synced tables (ON DELETE CASCADE, composite
-- NO ACTION foreign keys must not block it) and leave other users' rows intact.
-- Runs as the superuser owner. One transaction that is rolled back.
--   psql -v ON_ERROR_STOP=1 -f supabase/tests/account_deletion.sql

begin;

insert into auth.users (id, aud, role, is_anonymous) values
    ('00000000-0000-4000-8000-0000000000a9', 'authenticated', 'authenticated', false),
    ('00000000-0000-4000-8000-0000000000b9', 'authenticated', 'authenticated', false);

-- One row per synced table for each user (A = ...a9, B = ...b9).
insert into public.workspaces (id, user_id, term_language, translation_language, created_at) values
    ('0db61f29-e285-5e06-84f5-d85acfa1b5cc', '00000000-0000-4000-8000-0000000000a9', 'pl', 'ru', now()),
    ('0db61f29-e285-5e06-84f5-d85acfa1b5cc', '00000000-0000-4000-8000-0000000000b9', 'pl', 'ru', now());
insert into public.folders (id, user_id, workspace_id, name, created_at) values
    ('00000000-0000-4000-8000-0000000a09f1', '00000000-0000-4000-8000-0000000000a9',
     '0db61f29-e285-5e06-84f5-d85acfa1b5cc', 'A folder', now()),
    ('00000000-0000-4000-8000-0000000b09f1', '00000000-0000-4000-8000-0000000000b9',
     '0db61f29-e285-5e06-84f5-d85acfa1b5cc', 'B folder', now());
insert into public.words (id, user_id, workspace_id, term, translation, entered_side, created_at, due_date) values
    ('00000000-0000-4000-8000-0000000a09d1', '00000000-0000-4000-8000-0000000000a9',
     '0db61f29-e285-5e06-84f5-d85acfa1b5cc', 'kot', 'кот', 'term', now(), now()),
    ('00000000-0000-4000-8000-0000000b09d1', '00000000-0000-4000-8000-0000000000b9',
     '0db61f29-e285-5e06-84f5-d85acfa1b5cc', 'kot', 'кот', 'term', now(), now());
insert into public.word_folders (user_id, workspace_id, word_id, folder_id, created_at) values
    ('00000000-0000-4000-8000-0000000000a9', '0db61f29-e285-5e06-84f5-d85acfa1b5cc',
     '00000000-0000-4000-8000-0000000a09d1', '00000000-0000-4000-8000-0000000a09f1', now()),
    ('00000000-0000-4000-8000-0000000000b9', '0db61f29-e285-5e06-84f5-d85acfa1b5cc',
     '00000000-0000-4000-8000-0000000b09d1', '00000000-0000-4000-8000-0000000b09f1', now());
insert into public.review_logs (id, user_id, workspace_id, word_id, reviewed_at, rating, mode,
    affects_schedule, elapsed_days, interval_days_before, interval_days_after, due_before, due_after,
    state_before, state_after, stability_before, stability_after, difficulty_before, difficulty_after,
    last_reviewed_before) values
    ('00000000-0000-4000-8000-0000000a09e1', '00000000-0000-4000-8000-0000000000a9',
     '0db61f29-e285-5e06-84f5-d85acfa1b5cc', '00000000-0000-4000-8000-0000000a09d1', now(), 'good',
     'flashcards', true, 0, 0, 2, now(), now() + interval '2 days', 0, 2, 0, 2.3, 0, 6.4, null),
    ('00000000-0000-4000-8000-0000000b09e1', '00000000-0000-4000-8000-0000000000b9',
     '0db61f29-e285-5e06-84f5-d85acfa1b5cc', '00000000-0000-4000-8000-0000000b09d1', now(), 'good',
     'flashcards', true, 0, 0, 2, now(), now() + interval '2 days', 0, 2, 0, 2.3, 0, 6.4, null);
insert into public.study_days (id, user_id, day, plan_done, created_at) values
    ('00000000-0000-4000-8000-0000000a09c1', '00000000-0000-4000-8000-0000000000a9', '2026-12-04', true, now()),
    ('00000000-0000-4000-8000-0000000b09c1', '00000000-0000-4000-8000-0000000000b9', '2026-12-04', true, now());
insert into public.shared_folders (id, user_id, name, term_language, translation_language, words) values
    ('00000000-0000-4000-8000-0000000a09b1', '00000000-0000-4000-8000-0000000000a9', 'Food', 'pl', 'ru', '[1]'),
    ('00000000-0000-4000-8000-0000000b09b1', '00000000-0000-4000-8000-0000000000b9', 'Food', 'pl', 'ru', '[1]');
insert into public.app_logs (user_id, occurred_at, session_id, level, event, properties, app_version, os_version) values
    ('00000000-0000-4000-8000-0000000000a9', now(), '00000000-0000-4000-8000-0000000000aa', 'info',
     'word.added', '{"count":1}', '1.0 (1)', '18.2'),
    ('00000000-0000-4000-8000-0000000000b9', now(), '00000000-0000-4000-8000-0000000000bb', 'info',
     'word.added', '{"count":1}', '1.0 (1)', '18.2');

do $$
begin
    assert (select count(*) from public.workspaces where user_id = '00000000-0000-4000-8000-0000000000a9') = 1
       and (select count(*) from public.word_folders where user_id = '00000000-0000-4000-8000-0000000000a9') = 1,
       'setup: A has rows';
end $$;

-- What auth.admin.deleteUser does.
delete from auth.users where id = '00000000-0000-4000-8000-0000000000a9';

do $$
declare
    a constant uuid := '00000000-0000-4000-8000-0000000000a9';
    b constant uuid := '00000000-0000-4000-8000-0000000000b9';
begin
    assert (select count(*) from public.workspaces where user_id = a) = 0, 'A workspaces removed';
    assert (select count(*) from public.folders where user_id = a) = 0, 'A folders removed';
    assert (select count(*) from public.words where user_id = a) = 0, 'A words removed';
    assert (select count(*) from public.word_folders where user_id = a) = 0, 'A word_folders removed';
    assert (select count(*) from public.review_logs where user_id = a) = 0, 'A review_logs removed';
    assert (select count(*) from public.study_days where user_id = a) = 0, 'A study_days removed';
    assert (select count(*) from public.app_logs where user_id = a) = 0, 'A app_logs removed';
    assert (select count(*) from public.shared_folders where user_id = a) = 0, 'A shared_folders removed';

    assert (select count(*) from public.workspaces where user_id = b) = 1, 'B workspace stays';
    assert (select count(*) from public.folders where user_id = b) = 1, 'B folder stays';
    assert (select count(*) from public.words where user_id = b) = 1, 'B word stays';
    assert (select count(*) from public.word_folders where user_id = b) = 1, 'B word_folder stays';
    assert (select count(*) from public.review_logs where user_id = b) = 1, 'B review_log stays';
    assert (select count(*) from public.study_days where user_id = b) = 1, 'B study_day stays';
    assert (select count(*) from public.app_logs where user_id = b) = 1, 'B app_log stays';
    assert (select count(*) from public.shared_folders where user_id = b) = 1, 'B shared_folder stays';
end $$;

rollback;
