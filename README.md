# mandor-agent

Koordinator merencanakan dan mereview; worker `agy`, `claude`, `pi`, `omp`, atau `opencode` di Herdr, `tmux`, atau shell biasa yang mengerjakan dalam git worktree terisolasi.

## Butuh

- Sesi koordinator di dalam Herdr UI (`hc`), `herdr` lama, `tmux`, atau shell biasa (`bash`/`sh`/`zsh`), project git, dan plan atau spec tertulis.
- Di shell biasa tanpa Herdr/tmux: otomatis memakai sesi `tmux` terpisah jika `tmux` terpasang, atau mode headless `shell` (wajib mode `auto`, log di `.delegate/worker.log`) jika tidak ada `tmux`.
- CLI worker yang dipakai sudah terpasang dan login.

## Pasang

Cara tercepat (Skills CLI):

```bash
npx skills add drnhsproject/mandor-agent
```

Atau pasang manual dari hasil clone repo ini:

- Claude Code:

  ```bash
  ln -s "$(pwd)/skills/mandor-agent" ~/.claude/skills/mandor-agent
  ```

- Harness lain: tautkan `skills/mandor-agent` ke `~/.agents/skills/mandor-agent` (omp, Codex) atau `~/.pi/agent/skills/mandor-agent` (pi).

- `agy` menolak membaca skill yang ditautkan ke luar `~/.gemini` (`hardcoded system protection boundary`), jadi **salin** foldernya, dan salin ulang setiap skill berubah:

  ```bash
  mkdir -p ~/.gemini/config/skills/mandor-agent
  cp -R skills/mandor-agent/. ~/.gemini/config/skills/mandor-agent/
  ```

## Konfigurasi model & backend

```bash
mkdir -p ~/.config/mandor-agent
cp config.example.json ~/.config/mandor-agent/config.json
```

Isi per agent: `light`, `normal`, `risky`. Tiap daftar berurutan; kalau model pertama ditolak atau kena limit, dipakai berikutnya. Opsional: isi `"backend": "auto"` (atau paksa `"hc"`, `"herdr"`, `"tmux"`, `"shell"`). Jangan simpan key atau token di file ini. Tanpa file ini, skill bertanya.

Daftar ini dipakai untuk **Harness lain**, dan modelnya dicek ke daftar model CLI tersebut (misalnya `agy models`). ID model pada `config.example.json` hanya placeholder contoh; ganti dengan ID nyata dari output CLI.

## Backend yang didukung

Urutan deteksi otomatis saat `"backend": "auto"`:

| Prioritas | Backend | Keterangan |
|---|---|---|
| 1 | `hc` | Herdr UI (`HC_TERMINAL_SOCKET` / sesi aktif) |
| 2 | `herdr` | Herdr CLI lama (`HERDR_ENV=1`) |
| 3 | `tmux` | Sesi `tmux` aktif, atau sesi `tmux` detached baru jika `tmux` terpasang |
| 4 | `shell` | Mode headless tanpa pane (wajib mode `auto`, log di `.delegate/worker.log`) |

Override sementara bisa lewat env `DELEGATE_BACKEND=hc|herdr|tmux|shell`.

## Pakai

1. Buat plan, misalnya `/smart-plan <fitur>`.
2. Jalankan `/mandor-agent <path-plan>`, atau minta `smart-implement` dengan delegasi `mandor-agent`.
3. Pilih model sekali untuk seluruh run, lalu bisa diubah per task:
   - **Tetap** (model sesi koordinator), **Turun**, **Naik**, atau **Harness lain**.
   - Rekomendasi mengikuti kesulitan: task mekanis Turun, task biasa Tetap, task berisiko Naik.
   - Pilih mode: **auto** (rekomendasi) atau **accept-edits**, lalu setujui. Model atau mode yang sudah disebut di perintah tidak ditanyakan lagi.
4. Koordinator berhenti. `scripts/watch.sh` menunggu di background tanpa token, dan membangunkannya hanya saat report ada, worker tertahan izin selama 30 detik, idle 10 menit tanpa report, pane/proses hilang, atau sudah 60 menit. Sesudah bangun ia memverifikasi, menggabungkan hasil, lalu menutup pane/proses tugas yang selesai. Worktree dan branch tetap ada.
   - **Skill hint**: brief task UI atau slicing desain menyarankan `reka-rupa`, task dokumentasi bisnis menyarankan `sastrakara`, hanya bila skill itu terpasang di harness worker. Aturan brief tetap menang atas skill, dan `smart-implement` tidak pernah disarankan ke worker. Tambah baris di tabel `## Skill hint` pada `references/brief-template.md` untuk skill lain.
5. Commit dilakukan hanya kalau kamu minta. Review dengan `/smart-qa <plan>`.
6. Bersihkan worktree & state `delegate/*` secara aman dengan `scripts/cleanup.sh`:

   ```bash
   bash skills/mandor-agent/scripts/cleanup.sh --slug <slug>                # dry-run (default)
   bash skills/mandor-agent/scripts/cleanup.sh --slug <slug> --apply        # hapus worktree bersih + state
   bash skills/mandor-agent/scripts/cleanup.sh --slug <slug> --apply --delete-branches  # hapus juga branch yang sudah ter-merge
   ```

   Detail referensi skill dipisah di `skills/mandor-agent/references/`:
   - `models-and-backends.md` — daftar model, konfigurasi lokal, mode izin, dan quirk worker.
   - `brief-template.md` — checklist brief, aturan push fallback, dan tabel `Skill hint`.
   - `collect-recovery.md` — penanganan `BLOCKED`/`STUCK`/`PROMPT_FAILED`, retry, dan cleanup.

## Batasan

- Pada mode interaktif (`accept-edits`), worker bisa berhenti meminta izin; setujui di pane-nya. Koordinator bangun bila Herdr menandai worker `blocked`, atau sesudah 10 menit idle.
- Mode headless `shell` menolak `accept-edits` dan mewajibkan mode `auto` karena tidak ada pane interaktif untuk menyetujui izin.
- Worker mengirim push `BLOCKED` atau `READY <sha>` ke pane koordinator hanya bila harness tidak bisa bangun sendiri. Worker yang tertahan di dialog izin tidak bisa mengirimnya, dan perintah push sendiri bisa memunculkan dialog izin.
- Push bisa tercampur dengan teks yang sedang kamu ketik di pane koordinator, dan pengirim push tidak bisa diautentikasi. Saat worker berjalan, sebut aksinya saat menyetujui (misalnya `"commit t1"`).
- `opencode` secara bawaan tidak meminta izin sebelum mengedit atau menjalankan perintah; `pi` tidak punya prompt izin.
- `opencode` menolak `--model` (`Unrecognized flag: --model`). Skill menjalankannya tanpa argumen dan memilih model lewat `opencode.json` di worktree (file proyek yang sudah ada tidak ditimpa; kamu ditanya). Prompt pertama bisa mengembalikan `agent_prompt_stalled` padahal teksnya sampai; jangan dikirim ulang, cukup tunggu report.
- Bila start worker gagal sesudah satu kali ulang, koordinator menampilkan error dan kamu memilih: coba lagi, worker lain, atau koordinator sendiri. Worker tidak diganti diam-diam; pengganti memakai worktree yang sama.
- `omp` tidak punya mode `auto`; yang dipakai `--approval-mode write`, dan kamu diberi tahu.
- Mode `auto` membuat worker menjalankan perintah tanpa bertanya. Brief melarang perintah perusak data, tetapi itu hanya instruksi. Git worktree bukan sandbox.
- Hemat token hanya saat menunggu. Setiap bangun, koordinator membaca ulang konteksnya.
- Tes worker yang lulus belum berarti benar; koordinator tetap membaca diff.
- Sesi koordinator harus tetap terbuka selama menunggu worker.

## Lisensi & Kredit

Dirilis di bawah lisensi [MIT](LICENSE).

Terinspirasi dari konsep orkestrasi pada `herdr-orchestration` (workshop GDG Jakarta, `RaihanParl/gdg-jakarta-agent-orchestration`).
