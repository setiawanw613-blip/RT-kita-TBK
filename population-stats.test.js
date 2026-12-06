"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { buildPopulationStats } = require("./population-stats");

test("menghitung warga aktif, KK unik, kontrak, dan warga tanpa KK secara terpisah", () => {
  const stats = buildPopulationStats([
    { status_warga: "aktif", status_hunian: "Warga Tetap", nik: "123", no_kk: "1111" },
    { status_warga: "Aktif", status_hunian: "Warga Kontrak", nik: "456", no_kk: "1111" },
    { status_warga: "aktif", status_hunian: null, nik: "", no_kk: null },
    { status_warga: "nonaktif", status_hunian: "Warga Tetap", nik: "789", no_kk: "2222" }
  ], [
    { no_kk: "1111" },
    { no_kk: "11-11" },
    { no_kk: "3333" }
  ]);
  assert.deepEqual(stats, {
    totalWarga: 3,
    jumlahKK: 2,
    wargaDenganKK: 2,
    wargaTanpaKK: 1,
    wargaMenetap: 1,
    wargaKontrak: 1,
    statusHunianBelumDiisi: 1,
    statusHunianLainnya: 0,
    belumAdaNik: 1,
    rumah: { total: null, status: "pendataan_diperlukan" }
  });
});

test("nomor KK dari Data Warga ikut terhitung bila belum ada di arsip keluarga", () => {
  const stats = buildPopulationStats([
    { status_warga: "aktif", no_kk: "1234567890123456", status_hunian: "Warga Tetap" }
  ], []);
  assert.equal(stats.jumlahKK, 1);
});

test("status hunian Kos tidak salah dihitung sebagai data kosong", () => {
  const stats = buildPopulationStats([
    { status_warga: "aktif", status_hunian: "Kos", nik: "1" },
    { status_warga: "aktif", status_hunian: null, nik: "2" }
  ]);
  assert.equal(stats.statusHunianBelumDiisi, 1);
  assert.equal(stats.statusHunianLainnya, 1);
  assert.equal(stats.wargaKontrak, 0);
});
