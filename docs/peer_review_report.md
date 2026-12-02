# Peer Review Report

## 1. Identitas
| Item | Keterangan |
|---|---|
| Tim Pengembang (Auditee) | Kelompok 2 |
| Tim Penguji (Auditor) | Kelompok 3 |
| Fokus uji | Chaos & Failover |
| Tanggal pengujian | [isi] |
| IP / repo target | [isi] |
| Penguji | [nama anggota] |

## 2. Hasil Uji Replikasi
- Lingkungan: [OS dan versi VM bersih]
- Perintah yang dijalankan: [isi]
- Durasi run 1 / run 2: [isi] / [isi]
- Exit code run 1 / run 2: [isi] / [isi]
- Intervensi manual yang diperlukan: [isi, atau "tidak ada"]
- Bukti: [screenshot / replication_audit_*.log]

## 3. Matriks Pemindaian Nmap
Perintah: `nmap -p- -sV -T4 <IP>`

| Port | Status | Layanan | Sesuai kebijakan zero-trust? |
|---|---|---|---|
| [isi] | [isi] | [isi] | [ya/tidak] |

Bukti: [screenshot]

## 4. Hasil Uji Beban ApacheBench
Perintah: `ab -n 5000 -c 100 http://<IP>/`

| Metrik | Hasil | Target |
|---|---|---|
| Requests per second | [isi] | > 500 |
| Time per request | [isi] | < 50 ms |
| Failed requests | [isi] | 0 |
| Latency p99 | [isi] | - |

## 5. Hasil Chaos Fault Injection
| Skenario | Perintah | Hasil | Waktu pemulihan |
|---|---|---|---|
| Kill paksa backend | `kill -9 <PID>` | [isi] | [isi] |
| Kill paksa database | `pkill -9 mariadbd` | [isi] | [isi] |
| File sementara dihapus | [isi] | [isi] | [isi] |

## 6. Temuan Vulnerability dan Bug
Keparahan: **CRITICAL/HIGH** (port DB 3306 terbuka publik, password hardcoded di git, SELinux disabled), **MEDIUM** (service tidak auto-restart dalam 10 detik, izin file 777).

| No | Temuan | Keparahan | Bukti | Rekomendasi remidiasi |
|---|---|---|---|---|
| 1 | [isi] | [isi] | [screenshot] | [solusi teknis konkret] |

## 7. Rekomendasi Remidiasi
[Ringkasan solusi teknis yang diusulkan untuk setiap temuan.]
