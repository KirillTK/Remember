-- Feedback triage: `done` marks feedback the developer has handled (set in the SQL editor / dashboard).
-- `status` stays the upload state (pending -> complete). Clients have column-level grants only, so they
-- can neither insert nor update `done`; RLS policies are unchanged.

alter table public.feedback add column done boolean not null default false;
