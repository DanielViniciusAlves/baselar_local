alter table public.source_documents
  drop constraint source_documents_owner_id_content_hash_key;

alter table public.source_documents
  add constraint source_documents_owner_context_content_hash_unique
  unique (owner_id, exam_context_id, content_hash);
