-- Fix private chat inserts when profiles RLS hides the recipient's profile.
-- The recipient_id foreign key already guarantees that the recipient exists in auth.users.
drop policy if exists "Signed in users send chat messages" on public.chat_messages;

create policy "Signed in users send chat messages"
on public.chat_messages
for insert
to authenticated
with check (
  sender_id = auth.uid()
  and (
    recipient_id is null
    or recipient_id <> auth.uid()
  )
);
