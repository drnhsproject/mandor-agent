# herdr-delegate

Claude Code merencanakan dan mereview; worker `agy`, `claude`, `pi`, `omp`, atau `opencode` di Herdr yang mengerjakan.

## Butuh

- Sesi koordinator di dalam Herdr, project git, dan plan atau spec tertulis.
- CLI worker yang dipakai sudah terpasang dan login.

## Pasang

Claude Code:

    ln -s ~/Sites/Learning/ai-skill/herdr-delegate/skills/herdr-delegate ~/.claude/skills/herdr-delegate

Harness lain: taut folder yang sama ke `~/.agents/skills/` (omp, Codex) atau `~/.pi/agent/skills/` (pi).

agy menolak membaca skill yang ditaut ke luar `~/.gemini` (`hardcoded system protection boundary`), jadi
**salin** foldernya, dan salin ulang setiap skill berubah:

    mkdir -p ~/.gemini/config/skills/herdr-delegate
    cp skills/herdr-delegate/SKILL.md ~/.gemini/config/skills/herdr-delegate/

## Pilih model

    mkdir -p ~/.config/herdr-delegate
    cp config.example.json ~/.config/herdr-delegate/config.json

Isi per agent: `light`, `normal`, `risky`. Tiap daftar berurutan; kalau model pertama ditolak atau kena limit,
dipakai berikutnya. Jangan simpan key atau token di file ini. Tanpa file ini, skill bertanya.

## Pakai

1. Buat plan, misalnya `/smart-plan <fitur>`.
2. `/herdr-delegate <path-plan>`, atau minta `smart-implement` dengan delegasi `herdr-delegate`.
3. Pilih agent tiap task, pilih mode izin, lalu setujui.
4. Koordinator berhenti, bangun saat worker selesai, memverifikasi, dan menggabungkan hasil.
5. Commit dilakukan hanya kalau kamu minta. Review dengan `/smart-qa <plan>`.

## Status pengujian

| Bagian | Status |
|---|---|
| Koordinator Claude Code | diuji di satu project, 3 task |
| Worker agy, omp, claude | berhasil |
| Worker pi, opencode | belum diuji |
| Koordinator agy | diuji: 1 task, worker omp |
| Koordinator pi, omp, Codex | belum diuji |
| Task mentok, langkah lanjut di handoff, ulang saat provider error | belum diuji |
| File config model | terbaca oleh koordinator agy |
| Cek SHA report, push worker, port/data per worker | diuji live: koordinator Claude Code, worker claude dan omp, 2 task |
| Koordinator tanpa background wake | disimulasikan (kirim tanpa `--wait`), belum diuji di harness aslinya |

## Batasan

- Worker sering berhenti meminta izin; setujui di pane-nya. Koordinator tidak selalu bangun saat worker tertahan.
- Worker mengirim push `BLOCKED` ke pane koordinator, juga `READY <sha>` bila harness tidak bisa bangun sendiri. Worker yang tertahan di dialog izin tidak bisa mengirimnya,
  dan perintah push sendiri bisa memunculkan dialog izin.
- Push bisa tercampur dengan teks yang sedang kamu ketik di pane koordinator.
- Pengirim push tidak bisa diautentikasi. Saat worker berjalan, sebut aksinya saat menyetujui ("commit t1").
- opencode secara bawaan tidak meminta izin sebelum mengedit atau menjalankan perintah.
- Hemat token hanya saat menunggu. Setiap bangun, koordinator membaca ulang konteksnya.
- Tes worker yang lulus belum berarti benar; koordinator tetap membaca diff.
- Sesi koordinator harus tetap terbuka.

## Sumber

Diadaptasi dari skill `herdr-orchestration` (workshop GDG Jakarta, `RaihanParl/gdg-jakarta-agent-orchestration`).
Repositori sumber tidak mencantumkan lisensi; minta izin sebelum dipublikasikan.
