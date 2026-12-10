-- The completion trigger guards the client's only writable column; marking `done` must not trip it.
drop trigger feedback_before_complete on public.feedback;
create trigger feedback_before_complete
    before update of status on public.feedback
    for each row execute function private.feedback_before_complete();
