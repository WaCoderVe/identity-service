# ADR-018: Skripte nach Einsatzort ordnen

- **Status:** Vorgeschlagen
- **Datum:** 2026-12-23

## Kontext

Unter `scripts/` lagen 44 Dateien, 31 davon direkt nebeneinander:
Server-Skripte, CI-Schritte, lokale Werkzeuge und Tests. Am Namen war nicht zu
erkennen, wo ein Skript läuft. Das ist sicherheitsrelevant: Server-Skripte
laufen zum Teil als root und werden von Hand installiert, CI-Skripte wirken
sofort nach dem Merge.

Randbedingungen:

- Am Server liegen Einstiege und `lib/` gemeinsam unter
  `/usr/local/lib/identity-service/` (E-5-117). Jeder Einstieg sucht seine
  Bibliothek neben sich, nie über eine Umgebungsvariable.
- Drei Prüfskripte laufen auf dem Server und in der CI, weil beide dieselben
  Regeln anwenden sollen (E-5-116, E-5-171).
- `publish*.yml` und `release-staging.yml` laufen erst nach dem Merge. Ein
  falscher Pfad fällt dort zu spät auf.

## Entscheidung

Wir ordnen Skripte nach ihrem Einsatzort: `server/` (mit `lib/` und
`systemd/`), `ci/`, `local/` und `tests/`.

| Code | Entscheidung |
|---|---|
| E-5-218 | Ordner nach Einsatzort; `scripts/README.md` ist der Wegweiser; `scripts/tests/test-script-layout.sh` erzwingt Ordner, Kopf, README-Eintrag, CI-Aufruf der Tests und gültige Pfade im Pflicht-Job `Container & nginx` |
| E-5-219 | `lib/` liegt in `server/`: Der Ordner hat dieselbe Aufteilung wie die Installation am Server. Skripte in `ci/` laden sie über `../server/lib/` |

Läuft ein Skript auf dem Server **und** in der CI, gehört es nach `server/`.

## Betrachtete Alternativen

1. **Flach lassen, nur README und feste Namen** (so ähnlich Kubernetes `hack/`):
   weniger Aufwand. Der Unterschied zwischen Server und CI stünde aber nur in
   der README.
2. **Nach Thema** (`deploy/`, `certificates/`): Zusammengehöriges läge
   beieinander, der Einsatzort bliebe unklar.
3. **`lib/` neben `server/` und `ci/`:** Die Bibliothek wirkte neutraler. Die
   Einstiege müssten dann `../lib/` laden, und die Installation am Server
   müsste sich ändern.

## Begründung

- Der Einsatzort bestimmt Rechte, Installation und den Zeitpunkt, an dem eine
  Änderung wirkt. Er ist deshalb die wichtigste Eigenschaft.
- Eine Norm für genau diese Ordner gibt es nicht. Belegt sind einzelne
  Bausteine: `lib/`, README und feste Namen bei Kubernetes, eine Trennung nach
  Zweck in `eng/` bei ASP.NET Core.
- Ein Pflicht-Check wirkt immer. Regeldateien und Skills können übersehen
  werden (E-H-13).
- Open/Closed: Ein neues Skript kommt in einen vorhandenen Ordner und bekommt
  eine Zeile in der README. Bestehendes bleibt unverändert.

## Konsequenzen

**Positiv**

- Der Ordner sagt, wo ein Skript läuft.
- Tote `scripts/`-Pfade in Workflows werden schon im Pull Request rot.
- Am Server ist keine Neuinstallation nötig: Die Aufteilung dort bleibt
  gleich.

**Negativ**

- Skripte in `ci/` hängen an `../server/lib/`.
- Die Dateien am Server haben bis zur nächsten Installation andere Prüfsummen
  als im Repository. Geändert haben sich Pfade in Kommentaren und in
  `verify-package-private.sh` der Suchpfad für `compose.scan.yaml`. Diesen Weg
  nutzt der Server nicht, er übergibt das Vergleichspaket (E-5-171).
- Ältere ADRs und Sitzungsberichte nennen die alten Pfade. Sie bleiben
  unverändert, weil sie den damaligen Stand beschreiben.
- Der Merge ändert die Pfadfilter und erzeugt deshalb einmalig neue Images und
  eine neue Freigabe.

**Neue Pflichten**

- Jedes neue Skript braucht Kopf, README-Zeile und den passenden Ordner; jeder
  neue Test einen Aufruf in `ci.yml`.
