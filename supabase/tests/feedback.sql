-- Checks for public.feedback and the `feedback` bucket policies as the real API roles: own rows only,
-- anon denied, shape limits, slot-based attachment limits and the pending -> complete path.
-- Runs in one rolled-back transaction against the CI storage stub (see supabase/ci/storage_stub.sql);
-- file size and MIME limits are bucket config enforced by the Storage API, so only the config is asserted.

begin;

insert into auth.users (id, aud, role, is_anonymous) values
    ('00000000-0000-4000-8000-0000000000fa', 'authenticated', 'authenticated', false),
    ('00000000-0000-4000-8000-0000000000fb', 'authenticated', 'authenticated', false);

-- Bucket configuration.
do $$
begin
    assert (select public from storage.buckets where id = 'feedback') = false, 'bucket must be private';
    assert (select file_size_limit from storage.buckets where id = 'feedback') = 15728640, 'bucket limit is 15 MB';
    assert (select array(select unnest(allowed_mime_types) order by 1) from storage.buckets where id = 'feedback')
        = array['image/heic', 'image/jpeg', 'image/png', 'video/mp4', 'video/quicktime'], 'bucket mime types';
end $$;

-- Unit parity with the app: char_length counts Unicode scalars (FeedbackDraft.messageLength).
do $$
begin
    assert char_length('кот') = 3;
    assert char_length(chr(127477) || chr(127473)) = 2, 'flag emoji is 2 scalars';
    assert char_length(chr(128104) || chr(8205) || chr(128105) || chr(8205) || chr(128103)) = 5, 'ZWJ family is 5 scalars';
    assert char_length('e' || chr(769)) = 2, 'combining accent is 2 scalars';
end $$;

-- A's own feedback (id fixed so storage paths can be built).
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000fa","role":"authenticated"}', true);
set local role authenticated;

insert into public.feedback (id, category, message, context, attachment_count)
values ('11111111-1111-4111-8111-111111111111', 'bug', 'It crashes', '{"app_version":"1.0","build":"1"}', 2);
insert into public.feedback (id, category, message, attachment_count)
values ('22222222-2222-4222-8222-222222222222', 'idea', repeat('я', 2000), 0);

do $$
declare
    affected integer;
begin
    assert (select count(*) from public.feedback) = 2, 'A sees own rows';
    assert (select user_id from public.feedback where id = '11111111-1111-4111-8111-111111111111')
        = '00000000-0000-4000-8000-0000000000fa', 'user_id filled by default';

    begin
        insert into public.feedback (id, user_id, category, message)
        values (gen_random_uuid(), '00000000-0000-4000-8000-0000000000fb', 'bug', 'x');
        raise exception 'FAIL: client set user_id';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into public.feedback (id, category, message, status)
        values (gen_random_uuid(), 'bug', 'x', 'complete');
        raise exception 'FAIL: client set status on insert';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into public.feedback (id, category, message, created_at)
        values (gen_random_uuid(), 'bug', 'x', '2000-01-01');
        raise exception 'FAIL: client set created_at';
    exception when insufficient_privilege then null;
    end;
    begin
        update public.feedback set done = true where id = '11111111-1111-4111-8111-111111111111';
        raise exception 'FAIL: client set done';
    exception when insufficient_privilege then null;
    end;

    begin
        insert into public.feedback (id, category, message) values (gen_random_uuid(), 'bug', repeat('x', 2001));
        raise exception 'FAIL: 2001 chars accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.feedback (id, category, message) values (gen_random_uuid(), 'bug', '  ' || chr(10));
        raise exception 'FAIL: blank message accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.feedback (id, category, message) values (gen_random_uuid(), 'spam', 'x');
        raise exception 'FAIL: unknown category accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.feedback (id, category, message, attachment_count)
        values (gen_random_uuid(), 'bug', 'x', 7);
        raise exception 'FAIL: attachment_count 7 accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.feedback (id, category, message, context)
        values (gen_random_uuid(), 'bug', 'x', jsonb_build_object('blob', repeat('x', 2000)));
        raise exception 'FAIL: oversized context accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.feedback (id, category, message, context) values (gen_random_uuid(), 'bug', 'x', '[1]');
        raise exception 'FAIL: non-object context accepted';
    exception when check_violation then null;
    end;

    -- Updates: only status.
    begin
        update public.feedback set message = 'edited' where id = '11111111-1111-4111-8111-111111111111';
        raise exception 'FAIL: client updated message';
    exception when insufficient_privilege then null;
    end;
    begin
        update public.feedback set status = 'complete' where id = '11111111-1111-4111-8111-111111111111';
        raise exception 'FAIL: completed with 0 of 2 objects';
    exception when raise_exception then
        -- the mismatch is P0001 (retryable); the test's own FAIL raise uses the same code, so tell them apart
        if sqlerrm like 'FAIL:%' then raise; end if;
        if sqlerrm not like 'stored attachments do not match%' then raise; end if;
    end;
    begin
        delete from public.feedback;
        raise exception 'FAIL: client deleted feedback';
    exception when insufficient_privilege then null;
    end;
end $$;

-- Objects: valid slots.
insert into storage.objects (bucket_id, name)
values ('feedback', '00000000-0000-4000-8000-0000000000fa/11111111-1111-4111-8111-111111111111/1.jpg');

do $$
declare
    base constant text := '00000000-0000-4000-8000-0000000000fa/11111111-1111-4111-8111-111111111111/';
begin
    -- Completing with 1 of 2 objects fails.
    begin
        update public.feedback set status = 'complete' where id = '11111111-1111-4111-8111-111111111111';
        raise exception 'FAIL: completed with 1 of 2 objects';
    exception when raise_exception then
        -- the mismatch is P0001 (retryable); the test's own FAIL raise uses the same code, so tell them apart
        if sqlerrm like 'FAIL:%' then raise; end if;
        if sqlerrm not like 'stored attachments do not match%' then raise; end if;
    end;

    -- Duplicate slot.
    begin
        insert into storage.objects (bucket_id, name) values ('feedback', base || '1.jpg');
        raise exception 'FAIL: duplicate slot accepted';
    exception when unique_violation then null;
    end;
    -- Slots outside the allowed names: 7th image, jpg in the video slot, png, video in an image slot.
    begin
        insert into storage.objects (bucket_id, name) values ('feedback', base || '7.jpg');
        raise exception 'FAIL: slot 7 accepted';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into storage.objects (bucket_id, name) values ('feedback', base || '6.jpg');
        raise exception 'FAIL: jpg in video slot accepted';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into storage.objects (bucket_id, name) values ('feedback', base || '1.png');
        raise exception 'FAIL: png name accepted';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into storage.objects (bucket_id, name) values ('feedback', base || '2.mp4');
        raise exception 'FAIL: video in image slot accepted';
    exception when insufficient_privilege then null;
    end;
    -- Another user's folder and a feedback id that is not A's own.
    begin
        insert into storage.objects (bucket_id, name)
        values ('feedback', '00000000-0000-4000-8000-0000000000fb/11111111-1111-4111-8111-111111111111/2.jpg');
        raise exception 'FAIL: wrote into B folder';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into storage.objects (bucket_id, name)
        values ('feedback', '00000000-0000-4000-8000-0000000000fa/99999999-9999-4999-8999-999999999999/1.jpg');
        raise exception 'FAIL: wrote for an unknown feedback id';
    exception when insufficient_privilege then null;
    end;
end $$;

insert into storage.objects (bucket_id, name)
values ('feedback', '00000000-0000-4000-8000-0000000000fa/11111111-1111-4111-8111-111111111111/6.mp4');

do $$
declare
    affected integer;
begin
    -- 1.jpg and 6.mp4 are stored: the count matches the declared 2.
    update public.feedback set status = 'complete' where id = '11111111-1111-4111-8111-111111111111';
    get diagnostics affected = row_count;
    assert affected = 1, 'completed with matching count';
    assert (select completed_at is not null from public.feedback where id = '11111111-1111-4111-8111-111111111111'),
        'completed_at set';

    -- After completion: no more uploads, no way back to pending.
    begin
        insert into storage.objects (bucket_id, name)
        values ('feedback', '00000000-0000-4000-8000-0000000000fa/11111111-1111-4111-8111-111111111111/2.jpg');
        raise exception 'FAIL: uploaded into a completed feedback';
    exception when insufficient_privilege then null;
    end;
    update public.feedback set status = 'pending' where id = '11111111-1111-4111-8111-111111111111';
    get diagnostics affected = row_count;
    assert affected = 0, 'completed row cannot be updated again';
    assert (select status from public.feedback where id = '11111111-1111-4111-8111-111111111111') = 'complete';

    -- Objects cannot be changed or removed.
    update storage.objects set name = 'x' where bucket_id = 'feedback';
    get diagnostics affected = row_count;
    assert affected = 0, 'objects are not updatable';
    delete from storage.objects where bucket_id = 'feedback';
    get diagnostics affected = row_count;
    assert affected = 0, 'objects are not deletable';
    assert (select count(*) from storage.objects) = 2, 'A sees own objects';

    -- A feedback without attachments completes at once.
    update public.feedback set status = 'complete' where id = '22222222-2222-4222-8222-222222222222';
    get diagnostics affected = row_count;
    assert affected = 1;
end $$;

-- B sees and touches nothing of A's.
reset role;
select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-4000-8000-0000000000fb","role":"authenticated"}', true);
set local role authenticated;

do $$
declare
    affected integer;
begin
    assert (select count(*) from public.feedback) = 0, 'B cannot see A feedback';
    assert (select count(*) from storage.objects) = 0, 'B cannot see A objects';
    update public.feedback set status = 'complete';
    get diagnostics affected = row_count;
    assert affected = 0, 'B cannot update A feedback';
    begin
        insert into storage.objects (bucket_id, name)
        values ('feedback', '00000000-0000-4000-8000-0000000000fa/11111111-1111-4111-8111-111111111111/3.jpg');
        raise exception 'FAIL: B wrote into A folder';
    exception when insufficient_privilege then null;
    end;
end $$;

-- anon has no access.
reset role;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;

do $$
begin
    begin
        perform count(*) from public.feedback;
        raise exception 'FAIL: anon can read feedback';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into public.feedback (id, category, message) values (gen_random_uuid(), 'bug', 'x');
        raise exception 'FAIL: anon can insert feedback';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into storage.objects (bucket_id, name)
        values ('feedback', '00000000-0000-4000-8000-0000000000fa/11111111-1111-4111-8111-111111111111/4.jpg');
        raise exception 'FAIL: anon can upload';
    exception when insufficient_privilege then null;
    end;
    assert (select count(*) from storage.objects) = 0, 'anon sees no objects';
end $$;

reset role;

-- The developer marks feedback done (dashboard role) without tripping the completion trigger.
update public.feedback set done = true where id = '11111111-1111-4111-8111-111111111111';
do $$
begin
    assert (select done from public.feedback where id = '11111111-1111-4111-8111-111111111111'), 'done set';
end $$;

select 'feedback: all assertions passed' as result;

rollback;
