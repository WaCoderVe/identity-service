---
paths:
  - "scripts/**"
  - ".claude/hooks/**"
---

# Skripte – Regeln für diese Pfade

Gilt zusätzlich zu `CLAUDE.md`. Skripte und Hooks sind CODEOWNERS-pflichtig.

- Reines ASCII, Umlaute als ae/oe/ue: PowerShell 5.1 liest Dateien ohne BOM in der ANSI-Codepage und zerstört Umlaute.
- Ordner nach Einsatzort (ADR-018): `server/`, `ci/`, `local/`, `tests/`; Wegweiser ist `scripts/README.md`. Jedes neue Skript bekommt dort eine Zeile, jeder Test einen Aufruf in `ci.yml`.
- Kopf in jedem Skript: Zweck, Aufruf, Warum, Exit-Codes. Jede Funktion in `server/lib/` hat einen Kommentar zu Zweck, Parametern und Rückgabe; andere Funktionen, wenn sie nicht kurz und offensichtlich sind. Kommentare erklären das **Warum**.
- Lokale Werkzeuge in PowerShell 5.1; Bash für Schritte auf dem Runner und auf dem Server. Bash-Skripte mit unterscheidbaren Exit-Codes, nach jeder Änderung `bash -n`.
- Erfolg nur am Exit-Code (`$LASTEXITCODE`) messen, nie an `stderr`.
- Melden statt reparieren: Ein Skript stellt fest und berichtet, es ändert nicht still den Zustand.
- Niemals Inhalte von Schlüsseln oder Zertifikaten ausgeben.
