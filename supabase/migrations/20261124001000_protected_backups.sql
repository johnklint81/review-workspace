begin;
update storage.buckets set public = false where id = 'review-backups';
-- Restrictive policies also override any permissive policies added elsewhere.
create policy review_backups_no_client_access on storage.objects
as restrictive for all to anon, authenticated
using (bucket_id <> 'review-backups')
with check (bucket_id <> 'review-backups');
commit;
