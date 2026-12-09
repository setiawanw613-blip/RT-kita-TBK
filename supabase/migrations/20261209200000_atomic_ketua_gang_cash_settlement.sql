-- Atomically record cash received by a Ketua Gang and settle the resident's monthly iuran.
-- Uses the live schema's text warga_id/keluarga_id columns in iuran_warga.
-- The existing verifikasi_iuran_atomic function books the split:
-- Keamanan 15000, Sampah 12000, Kas RT 8000.

ALTER TABLE public.penerimaan_tunai_ketua_gang
  DROP CONSTRAINT IF EXISTS penerimaan_tunai_dicatat_oleh_role_check;

ALTER TABLE public.penerimaan_tunai_ketua_gang
  ADD CONSTRAINT penerimaan_tunai_dicatat_oleh_role_check
  CHECK (dicatat_oleh_role IS NULL OR dicatat_oleh_role IN ('admin','bendahara','sekretaris','ketua_gang'));

CREATE OR REPLACE FUNCTION public.catat_penerimaan_tunai_ketua_gang_atomic(
  p_warga_id bigint,
  p_bulan date,
  p_petugas_id bigint,
  p_petugas_nama text,
  p_dicatat_oleh_id bigint,
  p_dicatat_oleh_nama text,
  p_dicatat_oleh_role text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_warga public.warga%ROWTYPE;
  v_petugas public.petugas_rt%ROWTYPE;
  v_iuran public.iuran_warga%ROWTYPE;
  v_receipt public.penerimaan_tunai_ketua_gang%ROWTYPE;
  v_keluarga_id text;
BEGIN
  IF p_warga_id IS NULL OR p_warga_id <= 0
     OR p_petugas_id IS NULL OR p_petugas_id <= 0
     OR p_bulan IS NULL OR extract(day FROM p_bulan) <> 1
     OR p_bulan < DATE '2026-12-01'
     OR length(btrim(coalesce(p_petugas_nama,''))) = 0
     OR length(btrim(coalesce(p_dicatat_oleh_nama,''))) = 0
     OR p_dicatat_oleh_role NOT IN ('admin','bendahara','sekretaris','ketua_gang') THEN
    RAISE EXCEPTION 'Data penerimaan tunai tidak valid' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_warga
  FROM public.warga
  WHERE id = p_warga_id
  FOR UPDATE;

  IF NOT FOUND OR lower(coalesce(v_warga.status_warga,'')) <> 'aktif' THEN
    RAISE EXCEPTION 'Warga aktif tidak ditemukan' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO v_petugas
  FROM public.petugas_rt
  WHERE id = p_petugas_id
    AND role = 'ketua_gang'
    AND status = 'aktif'
  FOR SHARE;

  IF NOT FOUND OR length(btrim(coalesce(v_petugas.gang,''))) = 0
     OR lower(btrim(v_petugas.gang)) <> lower(btrim(coalesce(v_warga.gang,''))) THEN
    RAISE EXCEPTION 'Ketua Gang aktif dan wilayah warga tidak cocok' USING ERRCODE = '42501';
  END IF;

  v_keluarga_id := NULLIF(v_warga.keluarga_id::text,'');

  PERFORM pg_advisory_xact_lock(hashtextextended(
    coalesce(v_keluarga_id, 'warga:' || p_warga_id::text) || ':' || p_bulan::text, 0
  ));

  -- Check both the current family key and the resident key to cover older
  -- individual records created before the resident was linked to a KK.
  IF EXISTS (
    SELECT 1 FROM public.iuran_warga iw
    WHERE iw.bulan = p_bulan
      AND (
        iw.warga_id = p_warga_id::text
        OR (v_keluarga_id IS NOT NULL AND iw.keluarga_id = v_keluarga_id)
      )
  ) THEN
    RAISE EXCEPTION 'Iuran warga/keluarga untuk bulan tersebut sudah tercatat' USING ERRCODE = '23505';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.penerimaan_tunai_ketua_gang r
    WHERE r.bulan = p_bulan
      AND (
        r.warga_id = p_warga_id
        OR (v_keluarga_id IS NOT NULL AND r.keluarga_id = v_keluarga_id)
      )
  ) THEN
    RAISE EXCEPTION 'Penerimaan warga/keluarga untuk bulan tersebut sudah tercatat' USING ERRCODE = '23505';
  END IF;

  INSERT INTO public.iuran_warga
    (warga_id, keluarga_id, bulan, status, total_amount, jalur_pembayaran,
     disetorkan_oleh_id, disetorkan_oleh_nama)
  VALUES
    (p_warga_id::text, v_keluarga_id, p_bulan, 'menunggu_verifikasi', 35000,
     'tunai_door_to_door', p_petugas_id, left(btrim(p_petugas_nama),120))
  RETURNING * INTO v_iuran;

  -- Existing DB function locks this iuran, marks it paid, and inserts
  -- the three ledger entries in this same PostgreSQL transaction.
  SELECT * INTO v_iuran
  FROM public.verifikasi_iuran_atomic(v_iuran.id, p_dicatat_oleh_nama);

  IF v_iuran.status <> 'lunas' THEN
    RAISE EXCEPTION 'Iuran gagal dilunasi' USING ERRCODE = '23514';
  END IF;

  INSERT INTO public.penerimaan_tunai_ketua_gang
    (warga_id, keluarga_id, nama_warga, gang, alamat, bulan, total_amount,
     status, petugas_id, petugas_nama, iuran_id, dicatat_oleh_id,
     dicatat_oleh_nama, dicatat_oleh_role)
  VALUES
    (v_warga.id, v_keluarga_id, v_warga.nama_lengkap, v_warga.gang,
     coalesce(v_warga.alamat,''), p_bulan, 35000, 'diterima',
     p_petugas_id, left(btrim(p_petugas_nama),120), v_iuran.id,
     p_dicatat_oleh_id, left(btrim(p_dicatat_oleh_nama),120), p_dicatat_oleh_role)
  RETURNING * INTO v_receipt;

  RETURN jsonb_build_object(
    'id', v_receipt.id,
    'iuran_id', v_iuran.id,
    'warga_id', v_receipt.warga_id,
    'nama_warga', v_receipt.nama_warga,
    'gang', v_receipt.gang,
    'alamat', v_receipt.alamat,
    'bulan', to_char(v_receipt.bulan,'YYYY-MM'),
    'total_amount', v_receipt.total_amount,
    'status', 'lunas',
    'petugas_nama', v_receipt.petugas_nama,
    'dicatat_oleh_nama', v_receipt.dicatat_oleh_nama,
    'diterima_at', v_receipt.diterima_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.catat_penerimaan_tunai_ketua_gang_atomic(bigint,date,bigint,text,bigint,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.catat_penerimaan_tunai_ketua_gang_atomic(bigint,date,bigint,text,bigint,text,text) TO service_role;
NOTIFY pgrst, 'reload schema';
