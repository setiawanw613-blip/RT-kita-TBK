-- Allow RT staff to record a cash receipt when no resident identity is available.
-- Such a record updates the cash ledger but does not mark any resident iuran as paid.
ALTER TABLE public.penerimaan_tunai_ketua_gang
  ALTER COLUMN warga_id DROP NOT NULL;

CREATE OR REPLACE FUNCTION public.catat_penerimaan_tunai_ketua_gang_manual_atomic(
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
  v_petugas public.petugas_rt%ROWTYPE;
  v_receipt public.penerimaan_tunai_ketua_gang%ROWTYPE;
  v_item record;
BEGIN
  IF p_petugas_id IS NULL OR p_petugas_id <= 0
     OR p_bulan IS NULL OR extract(day FROM p_bulan) <> 1
     OR p_bulan < DATE '2026-12-01'
     OR length(btrim(coalesce(p_petugas_nama,''))) = 0
     OR length(btrim(coalesce(p_dicatat_oleh_nama,''))) = 0
     OR p_dicatat_oleh_role NOT IN ('admin','bendahara','sekretaris') THEN
    RAISE EXCEPTION 'Data penerimaan manual tidak valid' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_petugas
  FROM public.petugas_rt
  WHERE id = p_petugas_id
    AND role = 'ketua_gang'
    AND status = 'aktif'
  FOR SHARE;

  IF NOT FOUND OR length(btrim(coalesce(v_petugas.gang,''))) = 0 THEN
    RAISE EXCEPTION 'Ketua Gang aktif dan wilayah tugas wajib dipilih' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.penerimaan_tunai_ketua_gang
    (warga_id, keluarga_id, nama_warga, gang, alamat, bulan, total_amount,
     status, petugas_id, petugas_nama, iuran_id, dicatat_oleh_id,
     dicatat_oleh_nama, dicatat_oleh_role)
  VALUES
    (NULL, NULL, 'Tanpa nama warga (manual)', btrim(v_petugas.gang), NULL,
     p_bulan, 35000, 'diterima', p_petugas_id,
     left(btrim(p_petugas_nama),120), NULL, p_dicatat_oleh_id,
     left(btrim(p_dicatat_oleh_nama),120), p_dicatat_oleh_role)
  RETURNING * INTO v_receipt;

  FOR v_item IN
    SELECT * FROM (VALUES
      ('Keamanan'::text, 15000::numeric),
      ('Sampah'::text, 12000::numeric),
      ('Kas RT'::text, 8000::numeric)
    ) AS x(kategori, jumlah)
  LOOP
    INSERT INTO public.kas_rt (tanggal, jenis, kategori, keterangan, jumlah)
    VALUES (
      CURRENT_DATE, 'masuk', v_item.kategori,
      v_item.kategori || ' dari penerimaan manual Ketua Gang - penerimaan_id ' || v_receipt.id::text,
      v_item.jumlah
    );
  END LOOP;

  RETURN jsonb_build_object(
    'id', v_receipt.id,
    'warga_id', NULL,
    'nama_warga', v_receipt.nama_warga,
    'gang', v_receipt.gang,
    'alamat', NULL,
    'bulan', to_char(v_receipt.bulan,'YYYY-MM'),
    'total_amount', v_receipt.total_amount,
    'status', 'diterima',
    'manual', true,
    'petugas_nama', v_receipt.petugas_nama,
    'dicatat_oleh_nama', v_receipt.dicatat_oleh_nama,
    'diterima_at', v_receipt.diterima_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.catat_penerimaan_tunai_ketua_gang_manual_atomic(date,bigint,text,bigint,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.catat_penerimaan_tunai_ketua_gang_manual_atomic(date,bigint,text,bigint,text,text) TO service_role;
NOTIFY pgrst, 'reload schema';
