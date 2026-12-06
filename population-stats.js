"use strict";

function normalizeNoKk(value) {
  return String(value || "").replace(/\D/g, "");
}

function buildPopulationStats(rows, familyRows) {
  const residents = Array.isArray(rows) ? rows : [];
  const families = Array.isArray(familyRows) ? familyRows : [];
  const active = residents.filter(row => String(row?.status_warga || "").trim().toLowerCase() === "aktif");
  let menetap = 0;
  let kontrak = 0;
  let statusHunianBelumDiisi = 0;
  let statusHunianLainnya = 0;
  let tanpaNik = 0;
  let tanpaKk = 0;

  for (const row of active) {
    const status = String(row?.status_hunian || "").trim().toLowerCase();
    if (!status) statusHunianBelumDiisi++;
    else if (status === "warga tetap" || status === "menetap" || status === "tetap") menetap++;
    else if (["warga kontrak", "kontrak", "mengontrak", "kontrak/ngontrak", "warga kontrak/ngontrak"].includes(status)) kontrak++;
    else statusHunianLainnya++;

    if (!String(row?.nik || "").trim()) tanpaNik++;
    if (!normalizeNoKk(row?.no_kk)) tanpaKk++;
  }

  // Hitung nomor KK unik dari Arsip Keluarga dan Data Warga, bukan jumlah anggota.
  // Penggabungan kedua sumber menghindari KK yang belum tersinkron hilang dari statistik.
  const nomorKkUnik = new Set();
  for (const row of families) {
    const noKk = normalizeNoKk(row?.no_kk);
    if (noKk) nomorKkUnik.add(noKk);
  }
  for (const row of active) {
    const noKk = normalizeNoKk(row?.no_kk);
    if (noKk) nomorKkUnik.add(noKk);
  }

  return {
    totalWarga: active.length,
    jumlahKK: nomorKkUnik.size,
    wargaDenganKK: active.length - tanpaKk,
    wargaTanpaKK: tanpaKk,
    wargaMenetap: menetap,
    wargaKontrak: kontrak,
    statusHunianBelumDiisi,
    statusHunianLainnya,
    belumAdaNik: tanpaNik,
    // Jumlah rumah sengaja tidak ditebak dari jumlah KK/alamat.
    rumah: { total: null, status: "pendataan_diperlukan" }
  };
}

module.exports = { buildPopulationStats };
