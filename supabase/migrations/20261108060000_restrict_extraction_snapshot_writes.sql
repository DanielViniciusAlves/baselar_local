-- Only the atomic RPC may publish snapshot rows. Nuxt retains read access.
revoke insert on public.extraction_snapshots, public.extraction_pages, public.study_blocks from service_role;
grant select on public.extraction_snapshots, public.extraction_pages, public.study_blocks to service_role;

-- Every ordered study block must be traceable to at least one PDF geometry anchor.
alter table public.study_blocks
  alter column geometry drop default,
  add constraint study_blocks_geometry_anchor_required
    check (jsonb_typeof(geometry) = 'array' and jsonb_array_length(geometry) >= 1);
