## Bab 3. Clean VM Replication

### 3.1 Tujuan
Membuktikan seluruh sistem dapat direplikasi dari VM AlmaLinux bersih dengan satu perintah, tanpa prompt, exit code 0, dan selesai di bawah 5 menit.

### 3.2 Prasyarat
| Item | Nilai |
|---|---|
| OS | AlmaLinux (instalasi minimal, bersih) |
| Akses | user dengan sudo, koneksi internet |
| Snapshot | `clean-base` (diambil sebelum repo di-clone) |
| Paket awal | `git` |

### 3.3 Prosedur
1. Kembalikan VM ke snapshot `clean-base`.
2. Install git dan clone repo:
   ```bash
   sudo dnf install -y git
   git clone https://github.com/octafitriaaziza/uk5-milestone2-deploy.git
   cd uk5-milestone2-deploy
   ```
3. Deploy dengan satu perintah (tanpa prompt password):
   ```bash
   time sudo ./scripts/deploy_all.sh --env=production
   echo "exit code: $?"
   ```
4. Verifikasi kesehatan:
   ```bash
   sudo ./tests/verify_health.sh
   echo "exit code: $?"
   ```

### 3.4 Kriteria Lulus
| Kriteria | Target | Hasil |
|---|---|---|
| Prompt interaktif | Nol | |
| Exit code deploy_all.sh | 0 | |
| Exit code verify_health.sh | 0 | |
| Durasi deploy | < 5 menit | |

### 3.5 Catatan Teknis
- `deploy_all.sh` adalah wrapper `deploy.sh`; `verify_health.sh` adalah wrapper `health_check.sh`, sehingga perintah di slide dan repo sama.
- Wrapper memakai `</dev/null` agar tidak ada yang menunggu input, dan `trap` untuk menghapus file log sementara walau skrip gagal atau diinterupsi.
- Rilis ditandai `v1.0.0-final` (lihat `scripts/release.sh`).

### 3.6 Troubleshooting
| Gejala | Diagnosis |
|---|---|
| `jalankan dengan sudo` | Skrip dijalankan tanpa root; gunakan `sudo`. |
| Durasi > 5 menit | Cek koneksi/mirror dnf: `journalctl -xe`. |
| verify_health gagal | `systemctl status <service>`, `journalctl -xe`, `ss -tulpn`. |
