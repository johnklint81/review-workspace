begin;
alter table public.articles
  add column abstract text,
  add column pmid text,
  add column journal text,
  add column volume text,
  add column issue text,
  add column source_databases text;
-- Exact normalized payload identity protects against retrying the same import.
-- It is not a scientific deduplication rule.
create or replace function public.import_bibliographic_articles(p_project_id uuid, p_rows jsonb)
returns integer
language plpgsql security invoker set search_path = ''
as $$
declare n integer;
begin
  if not private.is_project_admin(p_project_id) then
    raise exception 'Project administrator access required' using errcode = '42501';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) > 100 then
    raise exception 'Expected an array of at most 100 records';
  end if;
  insert into public.articles
    (project_id, source, source_record_id, title, abstract, doi, pmid, authors,
     publication_year, journal, volume, issue, source_databases)
  select p_project_id, 'manual', 'bibliographic-v1:' || encode(sha256(convert_to(r::text, 'UTF8')), 'hex'),
    btrim(r->>'title'), r->>'abstract', r->>'doi', r->>'pmid', r->>'authors',
    (r->>'publication_year')::integer, r->>'journal', r->>'volume', r->>'issue', r->>'source_databases'
  from jsonb_array_elements(p_rows) as t(r)
  on conflict (project_id, source, source_record_id) where source_record_id is not null do nothing;
  get diagnostics n = row_count;
  return n;
end;
$$;
revoke all on function public.import_bibliographic_articles(uuid,jsonb) from public;
grant execute on function public.import_bibliographic_articles(uuid,jsonb) to authenticated;
commit;
