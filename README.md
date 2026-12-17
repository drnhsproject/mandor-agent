# mandor-agent

Koordinator merencanakan dan mereview; worker `agy`, `claude`, `pi`, `omp`, atau `opencode` di Herdr, `tmux`, atau shell biasa yang mengerjakan.

## Butuh

- Sesi koordinator di dalam Herdr UI (`hc`), `herdr` lama, `tmux`, atau shell biasa (`bash`/`sh`/`zsh`), project git, dan plan atau spec tertulis.
- Di shell biasa tanpa Herdr/tmux: otomatis memakai sesi `tmux` terpisah jika `tmux` terpasang, atau mode headless `shell` (wajib mode `auto`, log di `.delegate/worker.log`) jika tidak ada `tmux`.
- CLI worker yang dipakai sudah terpasang dan login.

## Pasang

Claude Code:

    ln -s ~/Sites/Learning/ai-skill/mandor-agent/skills/mandor-agent ~/.claude/skills/mandor-agent

Harness lain: taut folder yang sama ke `~/.agents/skills/` (omp, Codex) atau `~/.pi/agent/skills/` (pi).

agy menolak membaca skill yang ditaut ke luar `~/.gemini` (`hardcoded system protection boundary`), jadi
**salin** foldernya, dan salin ulang setiap skill berubah:

    mkdir -p ~/.gemini/config/skills/mandor-agent
    cp -R skills/mandor-agent/. ~/.gemini/config/skills/mandor-agent/

## Pilih model

    mkdir -p ~/.config/mandor-agent
    cp config.example.json ~/.config/mandor-agent/config.json

Isi per agent: `light`, `normal`, `risky`. Tiap daftar berurutan; kalau model pertama ditolak atau kena limit,
dipakai berikutnya. Opsional: isi `"backend": "auto"` (atau paksa `"hc"`, `"herdr"`, `"tmux"`, `"shell"`). Jangan simpan key atau token di file ini. Tanpa file ini, skill bertanya.

Daftar ini dipakai untuk **Harness lain**, dan modelnya dicek ke daftar model CLI tersebut (misalnya `agy models`).

## Pakai

1. Buat plan, misalnya `/smart-plan <fitur>`.
2. `/mandor-agent <path-plan>`, atau minta `smart-implement` dengan delegasi `mandor-agent`.
3. Pilih model sekali untuk seluruh run, lalu bisa diubah per task:
   - **Tetap** (model sesi koordinator), **Turun**, **Naik**, atau **Harness lain**.
   - Rekomendasi mengikuti kesulitan: task mekanis Turun, task biasa Tetap, task berisiko Naik.

   Pilih mode: **auto** (rekomendasi) atau **accept-edits**, lalu setujui.
   Model atau mode yang sudah disebut di perintah tidak ditanyakan lagi.
4. Koordinator berhenti. `scripts/watch.sh` menunggu di background tanpa token, dan membangunkannya hanya saat
   report ada, worker tertahan izin selama 30 detik, idle 10 menit tanpa report, pane hilang, atau sudah 60 menit.
   Sesudah bangun ia memverifikasi, menggabungkan hasil, lalu menutup pane tugas yang selesai.
   Worktree dan branch tetap ada.
   **Skill hint**: brief task UI atau slicing desain menyarankan `reka-rupa`, task dokumentasi bisnis menyarankan
   `sastrakara`, hanya bila skill itu terpasang di harness worker. Aturan brief tetap menang atas skill, dan
   `smart-implement` tidak pernah disarankan ke worker. Tambah baris di tabel `### Skill hint` pada `SKILL.md`
   untuk skill lain.
5. Commit dilakukan hanya kalau kamu minta. Review dengan `/smart-qa <plan>`.

## Status pengujian

| Bagian | Status |
|---|---|
| Koordinator Claude Code | diuji di satu project, 3 task |
| Worker agy, omp, claude | berhasil |
| Worker opencode | berhasil: 1 task (FizzBuzz), 2026-12-16; dimulai tanpa `--model`, model lewat `opencode.json` |
| Worker pi | belum diuji |
| Pilihan sesudah `agent start` gagal (coba lagi, worker lain, koordinator) | belum diuji |
| Koordinator agy | diuji: 1 task, worker omp |
| Koordinator pi, omp, Codex | belum diuji |
| Task mentok, langkah lanjut di handoff, ulang saat provider error | belum diuji |
| File config model | terbaca oleh koordinator agy |
| Cek SHA report, push worker, port/data per worker | diuji live: koordinator Claude Code, worker claude dan omp, 2 task |
| Tunggu lewat `watch.sh` | diuji dengan `herdr` tiruan (`bash tests/watch_test.sh`), belum diuji live |
| Tutup pane otomatis | belum diuji |
| Pilihan model dan mode auto | belum diuji |
| Koordinator tanpa background wake | disimulasikan (kirim tanpa `--wait`), belum diuji di harness aslinya |

## Batasan

- Worker sering berhenti meminta izin; setujui di pane-nya. Koordinator bangun bila Herdr menandai worker `blocked`, atau sesudah 10 menit idle.
- Worker mengirim push `BLOCKED` atau `READY <sha>` ke pane koordinator hanya bila harness tidak bisa bangun sendiri.
  Worker yang tertahan di dialog izin tidak bisa mengirimnya, dan perintah push sendiri bisa memunculkan dialog izin.
- Push bisa tercampur dengan teks yang sedang kamu ketik di pane koordinator.
- Pengirim push tidak bisa diautentikasi. Saat worker berjalan, sebut aksinya saat menyetujui ("commit t1").
- opencode secara bawaan tidak meminta izin sebelum mengedit atau menjalankan perintah. pi tidak punya prompt izin.
- opencode menolak `--model` (`Unrecognized flag: --model`; `agent start` lalu timeout). Skill menjalankannya tanpa argumen
  dan memilih model lewat `opencode.json` di worktree (file proyek yang sudah ada tidak ditimpa; kamu ditanya). Prompt pertama bisa mengembalikan `agent_prompt_stalled` padahal teksnya sampai; jangan dikirim ulang, cukup tunggu report.
- Bila `agent start` gagal juga sesudah satu kali ulang, koordinator menampilkan error dan kamu memilih: coba lagi, worker lain,
  atau koordinator sendiri. Worker tidak diganti diam-diam; pengganti memakai worktree yang sama.
  Keduanya diberi peringatan sebelum dipakai.
- omp tidak punya mode auto; yang dipakai `--approval-mode write`, dan kamu diberi tahu.
- Mode auto membuat worker menjalankan perintah tanpa bertanya. Brief melarang perintah perusak data,
  tetapi itu hanya instruksi. Git worktree bukan sandbox.
- Hemat token hanya saat menunggu. Setiap bangun, koordinator membaca ulang konteksnya.
- Tes worker yang lulus belum berarti benar; koordinator tetap membaca diff.
- Sesi koordinator harus tetap terbuka.

## Sumber

Diadaptasi dari skill `herdr-orchestration` (workshop GDG Jakarta, `RaihanParl/gdg-jakarta-agent-orchestration`).
Repositori sumber tidak mencantumkan lisensi; minta izin sebelum dipublikasikan.
