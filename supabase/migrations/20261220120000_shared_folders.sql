-- shared_folders: immutable snapshot of a user's folder (name, language pair, word texts) that the owner
-- shares as a link. The id is client-generated (UUID v4, 122 random bits) and is the unguessable share token.
--
-- Security model:
-- * Signed-in users (`authenticated`) may INSERT their own rows only (RLS WITH CHECK on
--   (select auth.uid()) = user_id). No SELECT, UPDATE or DELETE grant or policy: nobody can list shares
--   or read them through the API. The Edge Function `shared-folder` reads one snapshot by id with the
--   service role, after validating the caller's JWT.
-- * A snapshot is removed only with the account (on delete cascade from auth.users). `anon` has no privileges.
-- * The snapshot holds word texts only: no ids, SRS data, dates or user data.
-- * No SECURITY DEFINER functions.

begin;

create table public.shared_folders (
    id uuid primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    name text not null
        constraint shared_folders_name_length check (char_length(name) between 1 and 200),
    term_language text not null
        constraint shared_folders_term_language_code check (term_language ~ '^[a-z]{2,3}$'),
    translation_language text not null
        constraint shared_folders_translation_language_code check (translation_language ~ '^[a-z]{2,3}$'),
    words jsonb not null
        constraint shared_folders_words_shape check (
            jsonb_typeof(words) = 'array'
            and jsonb_array_length(words) between 1 and 2000
            and octet_length(words::text) <= 1048576),
    created_at timestamptz not null default now(),
    constraint shared_folders_languages_differ check (translation_language <> term_language)
);

comment on table public.shared_folders is 'Immutable shared folder snapshots; read only by the shared-folder Edge Function.';

create index shared_folders_user_id_idx on public.shared_folders (user_id);

alter table public.shared_folders enable row level security;

revoke all on table public.shared_folders from anon, authenticated;
grant insert (id, name, term_language, translation_language, words) on table public.shared_folders to authenticated;

create policy shared_folders_insert_own on public.shared_folders
    for insert to authenticated
    with check ((select auth.uid()) = user_id);

commit;
