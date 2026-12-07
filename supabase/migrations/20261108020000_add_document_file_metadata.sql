alter table public.source_documents
  add column filename text not null default 'unknown'
    check (length(trim(filename)) > 0),
  add column mime_type text not null default 'application/octet-stream'
    check (length(trim(mime_type)) > 0),
  add column file_size bigint not null default 1
    check (file_size > 0);
