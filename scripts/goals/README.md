# Memilih goal untuk ARTEX

`description` hanya label yang tampil di UI. **`goal` yang menentukan hasil**:
planner memecahnya menjadi hipotesis, lalu worker mengeksekusi. Jadi pilih goal
dengan sadar, bukan mengarang kalimat tiap sesi.

## Tabel pilihan

| Template | Cakupan | Waktu/biaya kasar | Pakai kalau | Jangan pakai kalau |
|---|---|---|---|---|
| `comprehensive.md` | 7 area dalam satu task | 30–50 menit · ~$0.3–0.5 (budget 12M) | ingin satu laporan lengkap per target | target besar; budget akan habis sebelum area terakhir |
| `quick-site.md` | **4 area** (surface/disclosure, input-validation, injection, protocol) | ~30–50 menit · **~$0.25** | situs kecil/statis tanpa akun | ada login, peran, atau data tersimpan (pakai all-rounder) |
| `all-rounder-bugbounty.md` | **13 area WSTG**, menang benchmark juice-shop 2026-12-15 (5 high-value/8 temuan, 0 low, $0,03/high) | **~2 jam · ~$1** | prompt bug bounty: prioritas severity tinggi + bukti kuat, tanpa noise | target statis/kecil (pakai `quick-site.md`) |
| `all-rounder.md` | **13 area OWASP WSTG** (134 test case), 5 tahap E2E (map → test → verify → prove → close out), bukti minimal non-destruktif | **~2 jam · ~$1** (10 area terukur task 33) | ingin satu laporan menyeluruh dan status `done` | target sangat besar; atau waktu <2 jam |
| `fact-closured.md` | 4 area, goal ditutup **fact** | 25–40 menit · ~$0.3 | ingin `done` lebih cepat dengan cakupan lebih sempit | butuh cakupan penuh |
| `per-class/input-validation.md` | 5xx dari input pengguna | 10–20 menit · ~$0.15 | target punya banyak endpoint berparameter | target hanya punya halaman statis |
| `per-class/injection.md` | SQL/NoSQL/SSTI/command/SSRF/traversal | 20–35 menit · ~$0.25 | ada parameter yang diteruskan ke query/backend | aplikasi tanpa input dinamis |
| `per-class/access-control.md` | auth, IDOR, CSRF, state change | 20–35 menit · ~$0.25 | ada akun, peran, atau objek ber-id | aplikasi anonim tanpa objek (uji jadi tidak bermakna) |
| `per-class/disclosure.md` | header, cookie, secret, config, error | 10–20 menit · ~$0.12 | selalu; termurah dan paling mudah diverifikasi | — |

Angka waktu/biaya adalah pengamatan dari run di lab ini (budget 12M, cache hit
~88%), bukan jaminan.

## Aturan yang berlaku di semua template

- Target ditulis eksplisit (`{{TARGET}}` diisi runner); server menolak goal tanpa
  target.
- Semua metode diizinkan **hanya** untuk aset milik operator. Untuk aset pihak
  lain, jangan jalankan sama sekali.
- Maksimal 2 request/detik, tanpa DoS, tanpa brute force, tanpa menghapus record
  yang bukan milikmu.
- Finding difile saat terbukti, dengan request dan response mentah.
- Bukti minimal non-destruktif: diferensial control-vs-payload, berhenti di bukti
  pertama (bukan ekstraksi penuh), maksimum tiga objek yang bukan milikmu,
  rekam ID yang tersentuh, bersihkan record yang kamu buat sendiri.
- Berhenti saat kelasnya selesai; jangan membuka area baru.

## Cara pakai

```bash
# satu task, template apa pun
ARTEX_TAILNET=1 ./scripts/artex-run.sh \
  --target https://contoh.test \
  --goal-file scripts/goals/per-class/disclosure.md \
  --name "contoh - disclosure" --timeout 1500

# suite: satu task per kelas, berurutan
ARTEX_TAILNET=1 ./scripts/artex-suite.sh \
  --target https://contoh.test --suite web-api
```

Cek template tanpa menyentuh target:

```bash
ARTEX_TAILNET=1 ./scripts/artex-run.sh --target https://contoh.test \
  --goal-file scripts/goals/per-class/disclosure.md --render-only
```

## Resep `done` yang terbukti (task 33, 2026-12-11)

```
workers              3
ARTEX_INTENT_BUDGET_TOKENS   450000
agents.run_seconds   1200      (worker menyerah tiap 20 menit, planner dapat ronde)
ARTEX_TASK_BUDGET_TOKENS     30000000
timeout              7200      (2 jam)
```

Hasil: status **done**, **10/10 goal met**, 6 temuan, 1345 request (semua ke host
target), 24,1M token, ~$1.03.

Kenapa angka itu: `reserve = 5% × 30M = 1,5M`; drain maksimum `3 × 450k = 1,35M`
< reserve, jadi hard ceiling tidak terlewati dan ronde planner terakhir tetap
jalan. (Intent budget dinaikkan 2026-12-16: 250k/16 → 400k/24 turn, lalu 2026-12-17 →
450k/30 karena di task 55 & 57–59 masih ada intent kehabisan budget saat
persiapan sebelum satu pun probe. Ditambah bagian "Aggressive coverage" di
prompt: tiap route×method×param×auth-state dicoba, variasi payload, N/A tidak
dari keyword statis.) Dengan `run_seconds=3600` (sama dengan timeout) worker tidak pernah
menyerah, planner tidak pernah dapat ronde, dan goal selalu terbuka.

## Aturan batas & regresi (ditambahkan 2026-12-16)

Benchmark task 55 (target uji) menunjukkan gap: agent menguji limit **ilegal**
(−1, 0, 999999, abc → 400) tetapi tidak pernah menguji **nilai sah di tepi**
(`limit=101..200` → 500, temuan lama task 26 masih ada). Semua template input
sekarang meminta matriks batas `min−1, min, min+1, max−1, max, max+1` termasuk
nilai sah terbesar, plus cek `list_findings` dan uji ulang sebelum membuka area
baru. Wordlist umum: `/wordlists/common.txt` (mount read-only, SecLists MIT).

## Kenapa `done` bukan kriteria satu-satunya

Di `ARTEX_SANDBOX=required`, finding tidak bisa menutup goal karena
`prove_goal` menuntut traffic binding yang tidak mungkin terekam. Kriteria
sukses lab: `timeout` + report berisi finding berbukti + audit egress hanya ke
host target. Detail di `READINESS.md`.
