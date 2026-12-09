-- Keep the identity of the Ketua RT who entered a receipt separately
-- from the Ketua Gang who physically received the resident's cash.
-- Additive only: existing receipts remain valid and untouched.
alter table public.penerimaan_tunai_ketua_gang
  add column if not exists dicatat_oleh_id bigint,
  add column if not exists dicatat_oleh_nama text,
  add column if not exists dicatat_oleh_role text;

alter table public.penerimaan_tunai_ketua_gang
  add constraint penerimaan_tunai_dicatat_oleh_role_check
  check (dicatat_oleh_role is null or dicatat_oleh_role in ('admin', 'ketua_gang'));
