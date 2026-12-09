-- Allow a collective gang receipt to identify the gang leader and gang by manually entered names.
ALTER TABLE public.penerimaan_tunai_ketua_gang
  ALTER COLUMN petugas_id DROP NOT NULL;

CREATE OR REPLACE FUNCTION public.catat_setoran_iuran_kolektif_gang_manual_atomic(
  p_bulan date,
  p_petugas_nama text,
  p_gang text,
  p_jumlah_kk integer,
  p_dicatat_oleh_id bigint,
  p_dicatat_oleh_nama text,
  p_dicatat_oleh_role text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_receipt public.penerimaan_tunai_ketua_gang%ROWTYPE;
  v_total integer;
  v_nama text := left(btrim(coalesce(p_petugas_nama,'')),120);
  v_gang text := left(btrim(coalesce(p_gang,'')),120);
BEGIN
  IF p_bulan IS NULL OR extract(day FROM p_bulan) <> 1
     OR p_bulan < DATE '2026-12-01'
     OR p_jumlah_kk IS NULL OR p_jumlah_kk < 1 OR p_jumlah_kk > 1000
     OR v_nama = '' OR v_gang = ''
     OR length(btrim(coalesce(p_dicatat_oleh_nama,''))) = 0
     OR p_dicatat_oleh_role NOT IN ('admin','bendahara','sekretaris') THEN
    RAISE EXCEPTION 'Nama Ketua Gang, nama Gang, bulan, jumlah KK, dan petugas pencatat wajib valid' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    lower(v_gang) || ':' || p_bulan::text || ':kolektif', 0
  ));

  IF EXISTS (
    SELECT 1 FROM public.penerimaan_tunai_ketua_gang r
    WHERE r.jenis_penerimaan = 'kolektif'
      AND lower(btrim(r.gang)) = lower(v_gang)
      AND r.bulan = p_bulan
  ) THEN
    RAISE EXCEPTION 'Setoran kolektif gang untuk bulan ini sudah tercatat. Periksa riwayat agar tidak terjadi pencatatan ganda.' USING ERRCODE = '23505';
  END IF;

  v_total := p_jumlah_kk * 35000;

  INSERT INTO public.penerimaan_tunai_ketua_gang
    (warga_id, keluarga_id, nama_warga, gang, alamat, bulan, total_amount,
     status, petugas_id, petugas_nama, iuran_id, dicatat_oleh_id,
     dicatat_oleh_nama, dicatat_oleh_role, jumlah_kk, jenis_penerimaan,
     disetorkan_at)
  VALUES
    (NULL, NULL, 'Setoran Kolektif - ' || p_jumlah_kk::text || ' KK', v_gang, NULL, 
     p_bulan, v_total, 'disetorkan', NULL, v_nama, NULL, p_dicatat_oleh_id,
     left(btrim(p_dicatat_oleh_nama),120), p_dicatat_oleh_role,
     p_jumlah_kk, 'kolektif', now())
  RETURNING * INTO v_receipt;

  INSERT INTO public.kas_rt (tanggal, jenis, kategori, keterangan, jumlah)
  VALUES
    (CURRENT_DATE, 'masuk', 'Keamanan', 'Setoran kolektif ' || v_gang || ' - ' || p_jumlah_kk || ' KK - penerimaan_id ' || v_receipt.id, p_jumlah_kk * 15000),
    (CURRENT_DATE, 'masuk', 'Sampah', 'Setoran kolektif ' || v_gang || ' - ' || p_jumlah_kk || ' KK - penerimaan_id ' || v_receipt.id, p_jumlah_kk * 12000),
    (CURRENT_DATE, 'masuk', 'Kas RT', 'Setoran kolektif ' || v_gang || ' - ' || p_jumlah_kk || ' KK - penerimaan_id ' || v_receipt.id, p_jumlah_kk * 8000);

  RETURN jsonb_build_object(
    'id', v_receipt.id, 'nama_warga', v_receipt.nama_warga,
    'gang', v_receipt.gang, 'bulan', to_char(v_receipt.bulan,'YYYY-MM'),
    'jumlah_kk', v_receipt.jumlah_kk, 'jenis_penerimaan', v_receipt.jenis_penerimaan,
    'total_amount', v_receipt.total_amount, 'status', v_receipt.status,
    'petugas_nama', v_receipt.petugas_nama,
    'dicatat_oleh_nama', v_receipt.dicatat_oleh_nama,
    'diterima_at', v_receipt.diterima_at, 'disetorkan_at', v_receipt.disetorkan_at
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.catat_setoran_iuran_kolektif_gang_manual_atomic(date,text,text,integer,bigint,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.catat_setoran_iuran_kolektif_gang_manual_atomic(date,text,text,integer,bigint,text,text) TO service_role;
