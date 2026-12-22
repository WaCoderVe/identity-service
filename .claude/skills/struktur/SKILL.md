---
name: struktur
description: Bestimmt im IdentityService-Projekt den richtigen Ort und Aufbau für neue oder verschobene Dateien, Ordner, Skripte, Klassen und Projekte. Verwenden, bevor etwas davon angelegt, verschoben oder aufgeteilt wird, und wenn der Nutzer fragt, wohin etwas gehört.
---

# Struktur: Wo gehört das hin?

Ziel: Jede Datei liegt dort, wo man sie zuerst sucht.

## Ablauf

1. **Suchen:** Gibt es das schon? Erst erweitern, dann neu anlegen.
2. **Ort bestimmen** (Tabelle).
3. **Vorschlagen:** Pfad, Begründung, eine Alternative. Anlegen erst nach Freigabe (CLAUDE.md Abschnitt 1).
4. **Verweise mitziehen:** Workflows samt Pfadfiltern, `CODEOWNERS`, `.claude/` (auch `paths:` der Regeldateien), Compose, README. Ein Filter ohne Treffer meldet keinen Fehler, er wirkt nur nicht mehr. Zusätzlich:
   - **C#-Projekt:** `IdentityService.slnx`. Wird es ausgeliefert, auch `Dockerfile` (`COPY` von `.csproj` und `packages.lock.json`) und `.dockerignore` (Erlaubnisliste).
   - **Skript in `scripts/server/`:** `ExecStart` in den systemd-Units, Aufrufe in anderen Server-Skripten und die Installation am Server von Hand. Kein Test sieht die Pfade am Server.
5. **Prüfen:** bei Skripten `bash scripts/tests/test-script-layout.sh`, bei C#-Code die Architekturtests. Ein neues Testprojekt muss in der Ausgabe von `dotnet test` erscheinen: Fehlt es in der `.slnx`, läuft es nie, und die CI bleibt grün.

## Ort

| Was | Wohin |
|---|---|
| Skript auf dem Server, auch wenn die CI es mitnutzt | `scripts/server/` |
| Gemeinsame Bash-Funktionen und Werte | `scripts/server/lib/` |
| Skript nur in GitHub Actions | `scripts/ci/` |
| Werkzeug für den eigenen Rechner | `scripts/local/` |
| Test eines Skripts | `scripts/tests/` |
| Fachregel, Entität, Wertobjekt | `src/IdentityService.Domain/<Fachthema>/` |
| Use Case und sein Port | `src/IdentityService.Application/<Fachthema>/` |
| Adapter (Datenbank, Mail) | `src/IdentityService.Infrastructure/<Fachthema>/` |
| Endpunkt | `src/IdentityService.Api/<Fachthema>/` |
| Test für C#-Code | passendes Testprojekt unter `tests/`, gleiches `<Fachthema>/` |
| Entscheidung | `docs/adr/` (Skill `adr`) |

## Regeln

- Erst Schicht, dann Fachthema, zum Beispiel `Application/Registration/`. Keine Sammelordner wie `Services`, `Helpers` oder `Utils`.
- Keine leeren Ordner auf Vorrat, höchstens drei Ebenen je Bereich.
- Gemeinsames erst auslagern, wenn es zwei echte Nutzer hat.
- Neue Bash-Logik über 100 Codezeilen begründen oder aufteilen. Bestehende, getestete Skripte nicht allein deshalb umschreiben.
- Ein neuer Ordner auf oberster Ebene oder eine neue Kategorie unter `scripts/` ist eine Architekturentscheidung (ADR).

## Grenzen

- Ein Schichtverstoß wird nie durch Anpassen der Architekturtests gelöst.
- Umzüge und Verhaltensänderungen gehören in getrennte PRs.
