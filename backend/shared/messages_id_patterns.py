"""Bahasa Indonesia templates for API messages that carry dynamic values (PRD §13.2).

Each entry is (regex over the full English message, Indonesian template using regex groups). Dynamic values such as
codes, counts, statuses and titles are kept as they are.
"""
from __future__ import annotations

import re

_RAW: list[tuple[str, str]] = [
    # Dynamic HTTP errors (f-strings in routers)
    (r"Annotation project is (\S+)", r"Project anotasi berstatus \1"),
    (r"Shortlist entry (\S+) is not in a recruitable state", r"Entri shortlist \1 tidak dalam status yang dapat direkrut"),
    (r"File exceeds the (\S+) byte upload limit", r"File melebihi batas upload \1 byte"),
    (r"File extension must match (\S+) \((\.\S*)\)", r"Ekstensi file harus sesuai \1 (\2)"),
    (r"Upload session is (\S+)", r"Sesi upload berstatus \1"),
    (r"Invalid inquiry status transition: (\S+) -> (\S+)", r"Transisi status inquiry tidak valid: \1 -> \2"),
    (r"(\S+) evidence must reference an id", r"Bukti \1 harus merujuk ke sebuah id"),
    (r"Only technically validated files that are not already in review can be submitted \((\S+) not eligible\)",
     r"Hanya file yang lolos validasi teknis dan belum direview yang dapat diajukan (\1 tidak memenuhi syarat)"),
    (r"Choose finalized items decided as (\S+)", r"Pilih item final dengan keputusan \1"),
    (r"Cannot move a (\S+) session to (\S+)", r"Sesi \1 tidak dapat dipindahkan ke \2"),
    (r"This organization's billing region is (\S+) \((\S+), (\S+)\)\. (.*)", r"Wilayah penagihan organisasi ini adalah \1 (\2, \3). \4"),
    (r"(\S+) is not configured for the (\S+) region; no payment was created\.", r"\1 belum dikonfigurasi untuk wilayah \2; tidak ada pembayaran yang dibuat."),
    (r"No freelancer-borne fee policy is configured for (\S+)\. (.*)", r"Belum ada kebijakan fee yang ditanggung freelancer untuk \1. \2"),
    (r"This organization transacts in the (\S+) region; offers must be in (\S+)\.", r"Organisasi ini bertransaksi di wilayah \1; penawaran harus dalam \2."),
    (r"Only the (.+) can (\S+) this offer", r"Hanya \1 yang dapat melakukan \2 pada penawaran ini"),
    (r"Proposed terms are invalid: (.*)", r"Ketentuan yang diusulkan tidak valid: \1"),
    # Database guard messages surfaced as conflicts
    (r"invalid (.+) transition (\S+) -> (\S+)", r"transisi \1 tidak valid: \2 -> \3"),
    (r"invalid media status transition (\S+) -> (\S+)", r"transisi status media tidak valid: \1 -> \2"),
    (r"rights gate: (\d+) packaged file\(s\) lost verified rights or QA acceptance", r"rights gate: \1 file dalam paket kehilangan hak terverifikasi atau penerimaan QA"),
    (r"(\d+) file\(s\) skipped: (.*)", r"\1 file dilewati: \2"),
    # Notification bodies
    (r"A freelancer applied to (.+)\.", r"Seorang freelancer melamar ke \1."),
    (r"A freelancer withdrew their application to (.+)\.", r"Seorang freelancer menarik lamarannya ke \1."),
    (r"A (.+) dispute was opened on (\S+)\.", r"Sengketa \1 dibuka pada \2."),
    (r"A (\S+) change was proposed for (\S+)\.", r"Perubahan \1 diusulkan untuk \2."),
    (r"Freelancer (\S+) the invitation\.", r"Freelancer \1 undangan tersebut."),
    (r"Outcome: (.+)\.", r"Hasil: \1."),
    (r"The candidate viewed your offer for (.+)\.", r"Kandidat telah melihat penawaran Anda untuk \1."),
    (r"The offer was (\S+)\.", r"Penawaran telah \1."),
    (r"Topic: (.+)\.", r"Topik: \1."),
    (r"Version (\d+) of a task in (.+) was submitted\.", r"Versi \1 dari tugas di \2 telah dikirim."),
    (r"Work Order (\S+) was created \((.+)\)\.", r"Work Order \1 telah dibuat (\2)."),
    (r"You have been invited to (.+)\.", r"Anda diundang ke \1."),
    (r"You were assigned a review batch on (\S+)\.", r"Anda ditugaskan batch review pada \1."),
    (r"Your application is now (\S+)\.", r"Lamaran Anda sekarang berstatus \1."),
    (r"Your project is now (\S+)\.", r"Project Anda sekarang berstatus \1."),
    (r"(\d+) task\(s\) in (.+) were assigned to you\.", r"\1 tugas di \2 telah ditugaskan kepada Anda."),
    (r"(.+) v(\d+) \((\d+) files\) is ready for acceptance\.", r"\1 v\2 (\3 file) siap untuk diterima."),
    (r"You can download (.+) v(\d+) for (\d+) day\(s\)\.", r"Anda dapat mengunduh \1 v\2 selama \3 hari."),
    (r"(\d+) dataset package\(s\) contain a file whose rights were revoked; it cannot be delivered or accepted\.",
     r"\1 paket dataset memuat file yang haknya dicabut; file tersebut tidak dapat dikirim atau diterima."),
    (r"Reason: (.+)", r"Alasan: \1"),
    (r"(\S+) was created from contract (\S+)\.", r"\1 dibuat dari kontrak \2."),
    (r"(\S+) · (.+): (\d+) per (\S+)\. Non-binding capacity confirmation\.", r"\1 · \2: \3 per \4. Konfirmasi kapasitas tidak mengikat."),
    (r"Your allocation was (\S+)\.", r"Alokasi Anda telah \1."),
    (r"(\S+): milestone (\d+) \((.+)\) is ready for review\.", r"\1: milestone \2 (\3) siap ditinjau."),
    (r"milestone gate is ready only when its (\d+) linked work package\(s\) are completed", r"milestone gate siap hanya jika \1 work package terkait selesai"),
    (r"Cannot move a (\S+) request to (\S+) manually", r"Permintaan \1 tidak dapat dipindahkan ke \2 secara manual"),
    (r"(\S+) submitted an enterprise data request\.", r"\1 mengajukan permintaan data enterprise."),
    (r"(\S+): requirement version (\d+) was confirmed\.", r"\1: versi requirement \2 telah dikonfirmasi."),
    (r"(\S+): requirement version (\d+) needs your confirmation\.", r"\1: versi requirement \2 memerlukan konfirmasi Anda."),
    (r"(\S+): proposal v(\d+) is ready for your decision\.", r"\1: proposal v\2 siap untuk keputusan Anda."),
    (r"(\S+): proposal v(\d+)(.*)", r"\1: proposal v\2\3"),
    (r"(\S+) is now (.+)\.", r"\1 sekarang berstatus \2."),
    (r"(\S+): add billing and procurement details before the contract is sent for signature\.", r"\1: tambahkan detail penagihan dan procurement sebelum kontrak dikirim untuk ditandatangani."),
    (r"(\S+) is ready for signature\.", r"\1 siap ditandatangani."),
    (r"Proposed outcome: (\S+)\. Accept or appeal once\.", r"Usulan hasil: \1. Terima atau ajukan banding satu kali."),
]
PATTERNS_ID: list[tuple[re.Pattern[str], str]] = [(re.compile("^" + rx + "$", re.S), tpl) for rx, tpl in _RAW]
