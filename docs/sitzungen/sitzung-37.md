# Sitzungsbericht Sitzung 37

**Datum:** 23.12.2026
**Phase:** Schritt 5 (CD), Übergang zu Phase 5. Diese Sitzung galt der Ordnung
im Projekt: Skripte nach Einsatzort, Skill `/struktur`. Fachlich ist Phase 5
unverändert auf dem Stand von Bericht 36: Threat Modeling vorgestellt, noch
nichts entschieden.
**Vorgänger:** sitzung-36.md (abgeschlossen 22.12.2026)

**Lehrstoff:** [Lehrstoff: Projektstruktur und sicherer Umbau](https://claude.ai/artifact/Cu8ujNwmQyQznrx9Q6vuhy)
(privat, nur für die Ownerin sichtbar; vier Stufen mit Praxisaufgaben,
Geschichten, Karteikarten, Bausteinen, Quiz und Glossar)

---

## 1. Erledigt

### 1.1 Kritik am Projekt nachgemessen

Auslöser war eine Kritikliste der Ownerin. Alle fünf Punkte stimmen im Kern:

| Kritik | Messung (vor dem Umbau) |
|---|---|
| Ungleichgewicht | 10.144 Zeilen Skripte und Workflows, davon 3.761 Tests; 89 Zeilen C# |
| Viel eigenes Bash | `deploy-staging.sh`: 543 Zeilen, davon 308 Code |
| `scripts/` unübersichtlich | 31 von 44 Dateien direkt nebeneinander |
| Doku hinkt hinterher | acht ADRs auf „Vorgeschlagen“ statt der genannten zwei; in der `.slnx` fehlen viele Dateien |
| SDK-Pin blockiert den Build | verlangt `10.0.404`, installiert `10.0.303`, `10.0.405`, `11.0.101` |

### 1.2 Recherche zur Ordnung

Geprüft wurden unter anderem Google Shell Style Guide, Kubernetes `hack/`,
ASP.NET Core `eng/`, eShop, Microsoft Learn, Jimmy Bogard und die
Claude-Code-Dokumentation. Eine Norm für `server/`, `ci/`, `local/` wurde nicht
gefunden. Diese Aufteilung ist eine eigene Ableitung (ADR-018).

### 1.3 PR #203: Skripte nach Einsatzort (E-5-218, E-5-219)

`refactor(scripts): group scripts by where they run`, Squash `0923213`.

- 44 Dateien verschoben nach `server/` (mit `lib/` und `systemd/`), `ci/`,
  `local/` und `tests/`. Pfade in Workflows, Compose-Dateien, Skripten und
  `.claude/` angepasst.
- `scripts/README.md` (neu) ist der Wegweiser.
- `scripts/tests/test-script-layout.sh` (neu) läuft im Pflicht-Job
  `Container & nginx`. Er prüft Ordner, Kopf, README-Eintrag, CI-Aufruf jedes
  Tests und tote `scripts/`-Pfade, auch in Workflows, die erst nach dem Merge
  laufen.
- `test-attestation-rules.sh` hätte nach dem Umzug in leeren Ordnern gesucht
  und trotzdem „ok“ gemeldet. Er bricht jetzt ab, wenn er nichts durchsuchen
  kann.
- ADR-018 geschrieben, Status „Vorgeschlagen“.

| Prüfung | Ergebnis |
|---|---|
| `test-deploy-staging` | 236 ok, so viele wie vor dem Umzug |
| acht weitere Bash-Testreihen | 297 ok, 6 lokal übersprungen |
| `Test-DoraMetrics.ps1` | je 72 ok in PowerShell 5.1 und 7 |
| Rot-Beweise an Kopien | 7 eingebaute Fehler, alle gefunden |
| Code- und Security-Review | keine wichtigen Befunde |
| CI | grün, kein Fall übersprungen |
| Sechs Workflows nach dem Merge | grün, auch Release Staging |

### 1.4 PR #204: Skill `/struktur` und Karte (E-5-220)

`docs(claude): add structure skill and update repository map`, Squash `d00223a`.

- `.claude/skills/struktur/SKILL.md` (neu): Ablauf, Ortstabelle, Regeln.
- `.claude/rules/skripte.md`: Ordner, Pflichtangaben im Kopf, Kommentare an
  Bibliotheksfunktionen. Bash auf dem Server ist jetzt ausdrücklich erlaubt,
  ein offener Punkt seit Sitzung 26.
- `.claude/rules/dotnet-und-tests.md`: erst Schicht, dann Fachthema.
- `CLAUDE.md`: Punkt „Ort vor Datei“ und vollständige Karte, 130 Zeilen.

Das Code-Review fand zwei Lücken im Skill, beide behoben: Bei neuen
C#-Projekten fehlten `.slnx`, `Dockerfile` und `.dockerignore`, bei
Server-Skripten die systemd-Units und die Installation von Hand.
Security-Review ohne Befund, CI grün.

### 1.5 Architekturfrage besprochen

Frage der Ownerin: eine neue Architektur, die für Menschen, KI und Produkt am
besten ist? Empfehlung: nichts Neues erfinden, bei „erst Schicht, dann
Fachthema“ bleiben und nach der Registrierung prüfen: Sind alle Dateien ohne
Hilfe zu finden? Wie viele Dateien fasst eine kleine Änderung an? Hat die KI
etwas am falschen Ort angelegt?

### 1.6 Aufgeräumt

Die gemergten lokalen Branches `docs/sitzung-36`, `refactor/scripts-layout` und
`docs/structure-skill` sind gelöscht, jeder nach Vergleich mit seinem PR.

## 2. Gelernt

- Kritik ist eine Vermutung, bis sie gemessen ist. Es waren acht veraltete
  ADR-Status, nicht zwei.
- Bei einem Umbau zählt nicht nur, ob alle Tests grün sind, sondern auch, ob es
  noch gleich viele sind.
- „Nichts gefunden“ kann „nicht gesucht“ heißen. Suchen brauchen eine Prüfung,
  dass sie überhaupt etwas durchsucht haben.
- Pfadfilter in Workflows und `paths:` in Regeldateien hören nach einem Umzug
  ohne Meldung auf zu wirken. Ein falscher Aufruf dagegen bricht laut ab.
- Regeldateien und Skills kann man übersehen. Was nie verletzt werden darf,
  gehört in einen Hook oder Pflicht-Check.
- Auch Anleitungen brauchen ein Review. Der Skill hätte ein neues Testprojekt
  unbemerkt aus der CI fallen lassen.
- Ein Push überträgt Commits, keine geänderten Dateien.
- Eine Empfehlung aus einer bekannten Quelle ist ein Argument, keine Norm.

## 3. Entscheidungen (ADR-Kandidaten)

| Code | Entscheidung | Kernbegründung |
|---|---|---|
| **E-5-218** | Skripte liegen in Ordnern nach Einsatzort, ein Pflicht-Check erzwingt es. | Der Einsatzort bestimmt Rechte, Installation und den Zeitpunkt der Wirkung. Steht in ADR-018. |
| **E-5-219** | `lib/` liegt in `server/`, `ci/` lädt über `../server/lib/`. | Gleiche Aufteilung wie am Server (E-5-117). Steht in ADR-018. |
| **E-5-220** (ADR-Kandidat) | C#-Code wird erst nach Schicht, dann nach Fachthema geordnet, zum Beispiel `Application/Registration/`. Keine Sammelordner. | Compiler und Architekturtests schützen die Schichten, der gleiche Name macht ein Thema auffindbar. Vertical Slices widersprächen den Architekturtests. |
| **E-5-221** (ADR-Kandidat) | ShellCheck kommt als eigener PR in die CI, nach dem Umzug der Skripte. | Es findet typische Bash-Fehler, ist aber ein neues Werkzeug. Vor der Aufnahme sind Bezugsquelle, Version und Pin zu prüfen. |

Angewendet, nicht neu entschieden: E-H-13 (Abläufe gehören in Skills), E-5-116
und E-5-171 (gleiche Regeln am Server und in der CI).

## 4. Offene Punkte

**Aus dieser Sitzung**

- **SDK-Pin blockiert lokal jeden `dotnet`-Befehl im Projekt.** `global.json`
  verlangt `10.0.404`, installiert ist es nicht. Pin und Digest der Build-Stage
  gehören in einen PR (ADR-008). Die Ownerin hat die Prüfung auf eine spätere
  Sitzung verschoben.
- **Rollout nach #203 nicht geprüft.** Release Staging war grün. Ob der Server
  die Freigabe ausgerollt hat, wurde nicht nachgesehen.
- **`scripts/local/New-LocalDevCertificates.ps1` nach der Pfadänderung nicht
  ausgeführt.** Der Standardpfad zeigt laut Code wieder auf den bisherigen
  Ordner in der Wurzel.
- **Rückfrage-Regeln unvollständig:** `CLAUDE.md` Abschnitt 6 und die
  `ask`-Regeln in `.claude/settings.json` nennen `deploy/`, `docker/`, `nginx/`,
  `compose.staging.yaml`, `compose.scan.yaml` und `nginx.staging.conf` nicht, in
  `CODEOWNERS` stehen sie. Eigener PR, Text vorher zur Freigabe.
- **Bestand erfüllt die neue Kommentarregel nicht ganz:** ohne Kommentar direkt
  darüber sind `attest_set_counter_predicate_type`,
  `release_state_valid_commit` und `release_state_valid_bundle`. „Exit-Codes“
  fehlt im Kopf von `new-throwaway-certificates.sh` und
  `renew-api-certificate.sh`. Bei Dateien in `server/` ändert das die Prüfsumme.
- **Neun ADRs stehen auf „Vorgeschlagen“:** 006, 008 und 012 bis 018. Welche
  gelten, entscheidet die Ownerin.
- **`.slnx`** zeigt viele Dateien nicht an. Das betrifft nur die Ansicht in
  Visual Studio, nicht den Build.
- **Ordnung im C#-Code prüft kein Test.** Er lohnt sich mit den ersten Klassen
  in Phase 5.
- **Security-Review zu #204** lief vor den beiden Korrekturen am Skill.
- **Bewusst akzeptiert:** Die Skripte am Server haben bis zur nächsten
  Installation andere Prüfsummen als im Repository (ADR-018).

**Weiter offen aus Bericht 36**

- Threat Modeling: Ablauf A oder B? Jeder oder nur eingeladene Personen?
- Zertifikatserneuerung in der Nacht zum 23.12. gegen 01:00 Ortszeit: noch nicht
  geprüft
- Webroot-Weg unbelegt, frühestens ab etwa 31.01.2027
- Kopierweg für das Ereignisprotokoll und erste echte DORA-Auswertung
- alte Pakete löschen, nur mit ausdrücklicher Freigabe
- 7 statt 5 Pflicht-Checks in `CLAUDE.md` und
  `.claude/rules/lieferkette-und-ci.md`
- Kandidaten aus Bericht 35 (Selbstheilung, `ignore` für SDK-Hauptversionen,
  Test für `STAGING_LEGO_RUN_ARGS`)

**Ablageort der Entscheidungen**

- E-5-220: eigenes ADR zur Ordnung im C#-Code, spätestens mit dem ersten
  Use Case
- E-5-221: ADR zur Aufnahme von ShellCheck, im selben PR wie das Werkzeug
- E-5-209 bis E-5-217: wie in Bericht 36, Abschnitt 4

## 5. Phasen-Status und Gates

Unverändert gegenüber Bericht 36: Phase 4 läuft im Betrieb, offen sind DAST und
ADRs. Phase 5 beginnt mit dem Threat Modeling.

| Thema (CLAUDE.md 8) | Stand |
|---|---|
| DAST (OWASP ZAP) | ausgelöst, Frist nach E-5-217: vor Abschluss der Registrierung |
| Resilienz | rückt nah: Mailversand wäre der erste ausgehende Aufruf |
| Feature Flags | rückt näher, falls Teile der Registrierung unfertig gemergt werden |
| Contract Testing, mTLS, Mutation Testing, Last-Tests | nicht ausgelöst |
| LLM-Gate 6.4, Agentic-Gate 6.5 | nicht ausgelöst |

## 6. Technische Referenz (für Folgesitzungen)

### 6.1 Stände (23.12.2026)

| Gegenstand | Wert |
|---|---|
| `main` | `d00223a5efdac74f40babce4d3affec96ca1a27e` |
| Neueste Freigabe | Run `51197940769`, Commit `0923213b3f1533805a84dea10f0000d10b6e1b13` |
| Zuletzt belegter Stand am Server | Commit `d47af5f` (Bericht 36, 6.1) |
| Installierte Server-Skripte | unverändert wie Bericht 36, 6.1 |
| Nächste freie Nummern | E-5-222, ADR-019 |

### 6.2 Neue Orte

| Vorher | Jetzt |
|---|---|
| `scripts/deploy-staging.sh` und andere Server-Skripte | `scripts/server/` |
| `scripts/lib/`, `scripts/systemd/` | `scripts/server/lib/`, `scripts/server/systemd/` |
| Skripte, die nur in der CI laufen | `scripts/ci/` |
| `scripts/Measure-DoraMetrics.ps1`, `scripts/New-LocalDevCertificates.ps1` | `scripts/local/` |
| `scripts/test-*.sh`, `scripts/Test-*.ps1` | `scripts/tests/` |

Ältere Berichte und ADRs nennen die alten Pfade. Das ist Absicht.

### 6.3 Läufe als Belege

- Nach #203: CI `51197940823`, CodeQL `51197940813`, Release Staging
  `51197940769`, Publish `51197940986`, Publish nginx `51197940842`, Publish
  lego `51197940810`
- Nach #204: CI `51202284020`, CodeQL `51202283894`, Publish `51202283970`,
  Publish nginx `51202284075`

### 6.4 Fallstricke, die Zeit gekostet haben

- Der Schutz-Hook stoppt Befehle, in denen der Name des Zertifikatsordners
  vorkommt, auch harmlose. Nicht umgehen: den Namen weglassen oder nachfragen.
- `grep -P` mit `LC_ALL=C` brach bei der ASCII-Prüfung ab. Ein Abbruch ist kein
  „nichts gefunden“, die Prüfung wurde mit Python wiederholt.
- Der Branch wurde einmal vor dem Commit gepusht und war leer. Ein zweiter Push
  nach dem Commit genügt.

## 7. Lernbeilage

Die ausführliche Fassung steht im Lehrstoff.

| Schritt | Warum | Prinzip | Szenarien |
|---|---|---|---|
| Kritik zuerst messen | Die Messung zeigte mehr als die Behauptung. | Messung vor Umbau | Profiler vor der Optimierung, Diagnose vor der Behandlung |
| Nach Einsatzort ordnen | Davon hängen Rechte und Installation ab. | Nach der Eigenschaft mit den größten Folgen ordnen | Konfiguration nach Umgebung, Schlüssel nach Tür |
| Repository wie den Server aufbauen | Skripte finden ihre Bibliothek an beiden Orten gleich. | Gleiche Form spart Sonderfälle | Testumgebung wie Produktion |
| Tests vor dem Umbau zählen | Nur so fallen verschwundene Prüfungen auf. | Ohne Vorher kein Vergleich | Datenmigration, Zählerstand beim Einzug |
| Suche gegen leere Ordner absichern | Der Test hätte blind „ok“ gemeldet. | Beweise, dass du gesucht hast | Virenscanner ohne Signaturen, Backup mit null Dateien |
| Ordnung per Pflicht-Check erzwingen | Text wird übersehen, ein Check nicht. | Automatisieren, was sonst Absprache wäre | Pflichtfelder, Gurtwarner |
| Umzug und Verbesserung trennen | Sonst ist unklar, welche Änderung etwas bricht. | Ein Thema pro PR | Erst umziehen, dann renovieren |
| Beim bekannten Muster bleiben | Ohne ersten Use Case fehlen Gründe für etwas Eigenes. | Abweichen erst mit Beleg | Standardteil statt Sonderanfertigung |

---

# Roadmap Sitzung 38

## 1. Staging kurz prüfen

Warum zuerst: Zwei Dinge sind unbelegt, und beide dauern nur Minuten.
- `staging-edge-cert` und `staging-deploy-2` bei Healthchecks sind „up“
- Journal von `identity-service-edge-cert.service` seit 23.12. 00:00 UTC zeigt
  `Skip renewal` und grüne Health
- `events.jsonl` hat eine zweite Zeile `deployed` mit Commit `0923213…`

## 2. SDK-Pin anheben

Warum: Ohne ihn läuft lokal kein `dotnet`-Befehl, und Phase 5 beginnt test-first.
- Version und Digest aus der Registry auflösen, nicht aus dem Gedächtnis
- `global.json` und Build-Stage im `Dockerfile` in einem PR (ADR-008)

## 3. Threat Modeling der Registrierung abschließen

Warum: Der Ablauf bestimmt Datenmodell, Endpunkte und Tests. Grundlage ist
Bericht 36, 1.6.
- Ablauf A oder B (Empfehlung A)
- Registrierung für jeden oder nur für Eingeladene
- Missbrauchsfälle als Testfälle aufschreiben

## 4. Ersten kleinen Schritt zuschneiden, dann Datenbank und Hashing

Wie Bericht 36, Roadmap 3 und 4. Neue Ordner nach E-5-220. Jedes Paket braucht
Slopsquatting-Prüfung, ADR und Freigabe.

## 5. Kleine PRs, parallel möglich

- Rückfrage-Regeln an `CODEOWNERS` angleichen (Text vorher vorlegen)
- ShellCheck in die CI (E-5-221)
- fehlende Kommentare und Exit-Codes in den Skripten ergänzen
- ADR-Nachträge 011 und 017, ADRs zu DNS/TLS und Umbenennung
- DAST als Konzept, erste echte DORA-Auswertung

## 6. Kurze Punkte der Ownerin

- Status der neun vorgeschlagenen ADRs entscheiden
- 7 statt 5 Pflicht-Checks in den Regeltexten
- Beschreibung der Firewall-Policy aktualisieren

## 7. Zurückgestellt, nicht aufgehoben

Wie Bericht 36, Roadmap 7.

## 8. Vor oder in der Sitzung zu verstehen (vor Code)

- **SDK-Pin:** `global.json` legt genau eine SDK-Version fest, damit lokal, CI
  und Container dasselbe bauen. Der Preis: Fehlt die Version, läuft nichts.
- **Pre-Hijacking, Enumeration, Outbox:** siehe Bericht 36, Roadmap 8, und
  [Lehrstoff: DORA, Ereignisprotokoll und Threat Modeling](https://claude.ai/artifact/1MnJMBnwACGaTphhZyvo7u),
  Abschnitt 10.
- **Schicht und Fachthema:** Die Schicht schützt vor falschen Abhängigkeiten,
  das Fachthema macht den Code auffindbar. Siehe
  [Lehrstoff: Projektstruktur und sicherer Umbau](https://claude.ai/artifact/Cu8ujNwmQyQznrx9Q6vuhy),
  Abschnitt 10.

## 9. Optionale Vorbereitung

- Im neuen Lehrstoff Stufe 1 lesen und ihre vier Praxisaufgaben lösen.
- Überlegen, wer sich später registrieren soll: jeder oder nur Eingeladene.
