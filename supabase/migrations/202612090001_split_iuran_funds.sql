-- Split each paid Rp35,000 monthly contribution into its three dedicated funds.
-- Total remains Rp35,000: security Rp15,000 + waste Rp12,000 + RT fund Rp8,000.
-- All ledger rows are inserted atomically with the payment state change.

CREATE OR REPLACE FUNCTION public.verifikasi_iuran_atomic(
  p_iuran_id integer,
  p_diverifikasi_oleh text
)
RETURNS SETOF public.iuran_warga
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_iuran public.iuran_warga%ROWTYPE;
  v_item record;
  v_keterangan text;
  v_kas public.kas_rt%ROWTYPE;
BEGIN
  IF p_iuran_id IS NULL OR p_iuran_id <= 0 THEN
    RAISE EXCEPTION 'ID iuran tidak valid' USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_diverifikasi_oleh, ''))) = 0 THEN
    RAISE EXCEPTION 'Identitas petugas wajib diisi' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_iuran
    FROM public.iuran_warga
   WHERE id = p_iuran_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Data iuran tidak ditemukan' USING ERRCODE = 'P0002';
  END IF;

  IF v_iuran.status = 'lunas' THEN
    RETURN NEXT v_iuran;
    RETURN;
  END IF;

  IF coalesce(v_iuran.total_amount, 0) <> 35000 THEN
    RAISE EXCEPTION 'Nominal iuran tidak sesuai tarif resmi' USING ERRCODE = '22023';
  END IF;

  FOR v_item IN
    SELECT * FROM (VALUES
      ('Keamanan'::text, 15000::numeric),
      ('Sampah'::text, 12000::numeric),
      ('Kas RT'::text, 8000::numeric)
    ) AS x(kategori, jumlah)
  LOOP
    v_keterangan :=
      v_item.kategori || ' dari iuran ' ||
      coalesce(v_iuran.bulan::text, '') ||
      ' - iuran_id ' || v_iuran.id::text;

    SELECT * INTO v_kas
      FROM public.kas_rt
     WHERE keterangan = v_keterangan
     LIMIT 1
     FOR UPDATE;

    IF FOUND THEN
      IF v_kas.jenis NOT IN ('masuk', 'pemasukan')
         OR coalesce(v_kas.jumlah, 0) <> v_item.jumlah
         OR (v_kas.kategori IS NOT NULL AND v_kas.kategori <> v_item.kategori) THEN
        RAISE EXCEPTION 'Catatan kas untuk iuran ini tidak konsisten: %', v_keterangan
          USING ERRCODE = '23514';
      END IF;
      IF v_kas.kategori IS NULL THEN
        UPDATE public.kas_rt SET kategori = v_item.kategori WHERE id = v_kas.id;
      END IF;
    ELSE
      INSERT INTO public.kas_rt (tanggal, jenis, kategori, keterangan, jumlah)
      VALUES (CURRENT_DATE, 'masuk', v_item.kategori, v_keterangan, v_item.jumlah);
    END IF;
  END LOOP;

  UPDATE public.iuran_warga
     SET status = 'lunas',
         diverifikasi_at = now(),
         diverifikasi_oleh = left(btrim(p_diverifikasi_oleh), 120)
   WHERE id = p_iuran_id
   RETURNING * INTO v_iuran;

  RETURN NEXT v_iuran;
  RETURN;
END;
$$;

REVOKE ALL ON FUNCTION public.verifikasi_iuran_atomic(integer, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.verifikasi_iuran_atomic(integer, text) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.verifikasi_iuran_atomic(integer, text) TO service_role;

COMMENT ON FUNCTION public.verifikasi_iuran_atomic(integer, text)
IS 'Server-only atomic verification of one Rp35,000 iuran split into security Rp15,000, waste Rp12,000, and RT fund Rp8,000.';

-- Manual payments from residents who do not use the app also receive three
-- separate cash-ledger entries in the same transaction.
CREATE OR REPLACE FUNCTION public.catat_iuran_manual_atomic(
  p_nama_warga text, p_gang text, p_alamat text, p_bulan date,
  p_petugas_id text, p_petugas_nama text,
  p_metode_pembayaran text DEFAULT 'tunai',
  p_referensi_merchant text DEFAULT NULL
) RETURNS public.iuran_warga_manual
LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  v_manual public.iuran_warga_manual;
  v_kas_id bigint;
  v_item record;
  v_keterangan text;
  v_metode text := lower(trim(coalesce(p_metode_pembayaran, 'tunai')));
BEGIN
  IF p_nama_warga IS NULL OR length(trim(p_nama_warga)) < 2 OR length(trim(p_nama_warga)) > 120 THEN
    RAISE EXCEPTION 'Nama warga tidak valid' USING ERRCODE = '22023';
  END IF;
  IF p_bulan IS NULL OR extract(day from p_bulan) <> 1 OR p_bulan < DATE '2026-12-01' THEN
    RAISE EXCEPTION 'Bulan iuran tidak valid' USING ERRCODE = '22023';
  END IF;
  IF p_petugas_nama IS NULL OR length(trim(p_petugas_nama)) = 0 THEN
    RAISE EXCEPTION 'Nama petugas wajib diisi' USING ERRCODE = '22023';
  END IF;
  IF v_metode NOT IN ('tunai','qris') THEN
    RAISE EXCEPTION 'Metode pembayaran tidak valid' USING ERRCODE = '22023';
  END IF;
  IF v_metode = 'qris' AND (p_referensi_merchant IS NULL OR length(trim(p_referensi_merchant)) < 3) THEN
    RAISE EXCEPTION 'Referensi transaksi QRIS wajib diisi' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.iuran_warga_manual
    (nama_warga,gang,alamat,bulan,total_amount,jalur_pembayaran,metode_pembayaran,referensi_merchant,petugas_id,petugas_nama)
  VALUES (trim(p_nama_warga),NULLIF(trim(p_gang),''),NULLIF(trim(p_alamat),''),p_bulan,35000,
    CASE WHEN v_metode='qris' THEN 'qris_static_non_app_manual' ELSE 'tunai_door_to_door_manual' END,
    v_metode,NULLIF(trim(p_referensi_merchant),''),NULLIF(trim(p_petugas_id),''),trim(p_petugas_nama))
  RETURNING * INTO v_manual;

  FOR v_item IN
    SELECT * FROM (VALUES
      ('Keamanan'::text, 15000::numeric),
      ('Sampah'::text, 12000::numeric),
      ('Kas RT'::text, 8000::numeric)
    ) AS x(kategori, jumlah)
  LOOP
    v_keterangan := 'Iuran ' || v_item.kategori || ' ' ||
      CASE WHEN v_metode='qris' THEN 'QRIS' ELSE 'tunai' END ||
      ' warga non-aplikasi: ' || trim(p_nama_warga) ||
      ' · ' || to_char(p_bulan,'YYYY-MM') ||
      ' · iuran_manual_id ' || v_manual.id::text ||
      CASE WHEN v_metode='qris' THEN ' · Ref: ' || trim(p_referensi_merchant) ELSE '' END;

    INSERT INTO public.kas_rt(tanggal,jenis,keterangan,jumlah,kategori)
    VALUES(current_date,'masuk',v_keterangan,v_item.jumlah,v_item.kategori)
    RETURNING id INTO v_kas_id;
  END LOOP;

  -- Keep the legacy single FK pointing to the final (Kas RT) split row.
  UPDATE public.iuran_warga_manual
     SET kas_rt_id=v_kas_id
   WHERE id=v_manual.id
   RETURNING * INTO v_manual;

  RETURN v_manual;
END;
$$;

REVOKE ALL ON FUNCTION public.catat_iuran_manual_atomic(text,text,text,date,text,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.catat_iuran_manual_atomic(text,text,text,date,text,text,text,text) TO service_role;

NOTIFY pgrst, 'reload schema';
