# Sitzungsbericht Sitzung 36

**Datum:** 22.12.2026
**Phase:** Schritt 5 (CD), Phase 4: DORA umgesetzt (Ereignisprotokoll am
Server und Auswertung), Server auf Stand `d47af5f`. Übergang zu Phase 5:
Threat Modeling für die Benutzerregistrierung vorgestellt, noch nichts
entschieden. Parallel offen: DAST, ADRs, alte Pakete.
**Vorgänger:** sitzung-35.md (abgeschlossen 22.12.2026)

**Lehrstoff:** [Lehrstoff: DORA, Ereignisprotokoll und Threat Modeling](https://claude.ai/artifact/1MnJMBnwACGaTphhZyvo7u)
(privat, nur für die Ownerin sichtbar; mit Geschichten, Karteikarten,
Bausteinen, Quiz und Glossar auf ihren Wunsch)

---

## 1. Erledigt

### 1.1 Vorbereitung

- Das `gh`-Token am lokalen Rechner ist erneuert, gültig bis 20.02.2027.
- Sieben gemergte lokale Branches aus Sitzung 35 gelöscht, am Ende auch
  `feat/deploy-event-log` und `feat/dora-metrics-report`. Jeder wurde vorher
  mit seinem gemergten PR verglichen.
- Reihenfolge bis Phase 5 entschieden (E-5-217).

### 1.2 PR #200: Ereignisprotokoll am Server (E-5-215)

`feat(deploy): record deployment events for DORA metrics`, Commit `943edfe`,
Squash `d47af5f`.

- `scripts/lib/deploy-events.sh` (neu) hängt je Ereignis eine JSON-Zeile an
  `/var/lib/identity-service-deploy/events.jsonl` an.
- Ereignisse: `deployed` (Exit 0), `rolled_back` (9), `failed` (10),
  `unhealthy` (`noop`, 12), `recovered` (`noop`, 0 nach einer Störung).
- Dasselbe Ereignis mit derselben Run-ID wird nicht wiederholt.
- Run-ID und Commits werden vor dem Schreiben gegen eine feste Form geprüft.
  Ist die Datei ein Symlink, wird nicht geschrieben.
- Scheitert das Protokoll, gibt es eine Warnung, der Exit-Code bleibt gleich.

Das Code-Review fand zwei Fehler, beide behoben:

1. **Ein Abbruch durch ein Signal zählte als Erfolg**, im Protokoll und schon
   vor diesem PR beim Ping an Healthchecks. Jetzt endet das Skript mit Exit
   129, 130 oder 143, ohne Ereignis und mit Fehler-Ping.
2. **`deployed` konnte nach einem Absturz für immer fehlen.** Das Ereignis wird
   jetzt vor dem Umstellen von `current` und Zustand geschrieben.

Prüfungen:

| Testreihe | Ergebnis |
|---|---|
| `test-deploy-staging` | 236 ok, 0 Fehler (lokal in sechs parallelen Teilen) |
| `test-deploy-events` | 52 ok, 0 Fehler |
| `test-restart-api` | 33 ok, 0 Fehler |
| `test-renew-edge-certificate` | 65 ok, 0 Fehler |
| `test-release-state` | 71 ok, 0 Fehler, 6 lokal übersprungen |

Fünf Rot-Beweise an Kopien fanden ihren eingebauten Fehler. Security-Review
ohne Befund. CI grün.

### 1.3 Runde 6 am Server (22.12.)

1. Deploy-Timer **vor** dem Merge angehalten, damit nicht die alten Skripte die
   neue Freigabe ausrollen.
2. Paket aus `d47af5f` mit drei Dateien, SHA-256
   `0df65fc72ea4800a4bd93be1a028f6d45e816a5a530275b80737361f36afb1bb`.
3. Ist-Stand am Server entsprach Bericht 35, 6.1. Die neue Bibliothek fehlte
   dort wie erwartet.
4. Installiert, Hashes am Ziel 3 × OK, Rechte 755, 644 und 644 `root:root`,
   `systemd-analyze verify` Exit 0.
5. Deploy von Hand, 20:47 UTC: Exit 0, alle Gegenproben bestanden, Zeitbudget
   151 s von 2700 s, Rückweg `66d00cc` war möglich, nginx neu erzeugt, API
   lief weiter, Health grün im 1. Versuch.
6. Erste Zeile im Protokoll: `deployed`, Run `51162722760`, Commit `d47af5f…`,
   Vorgänger `66d00cc…`. Rechte `600 deploy:deploy`.
7. Timer wieder an, `noop`-Lauf ohne zweite Zeile, Paket und Ordner gelöscht.
   Dieser Schritt ist durch die Ownerin bestätigt („alles wie erwartet“), die
   Ausgabe wurde nicht festgehalten.

### 1.4 PR #201: Auswertung der vier Kennzahlen (E-5-216)

`feat(scripts): report DORA metrics from the deployment log`, Commit `92713cb`,
Squash `401a859`.

- `scripts/Measure-DoraMetrics.ps1` liest eine Kopie des Protokolls und die
  lokale git-Historie. Es ändert nichts und braucht kein Netz.
- Eine Image-Änderung gilt erst als angekommen, wenn `deploy/staging.json`
  einen neuen Digest für dieses Image nennt.
- Unter 5 Werten steht „zu wenig Daten“, ohne Werte „keine Daten“, nie eine 0.
  Bei ungültigen Zeilen bricht das Skript ab.
- `scripts/Test-DoraMetrics.ps1`: 72 Prüfungen, 0 Fehler in PowerShell 5.1 und
  7 sowie unter Linux in der CI. Fünf Rot-Beweise.

Das Code-Review fand fünf Fehler, alle behoben:

- Alte Digests zählten als neues Image (Fall #194).
- Der Start aus einem Unterordner ergab still „keine Daten“.
- Ein BOM auf der Standardeingabe brach den Test in PowerShell 5.1 ab.
- `log.showSignature` brachte die Auswertung zum Absturz.
- Bei gesetztem `GIT_DIR` hätte der Test ins echte Repository geschrieben.
  Passiert ist nichts.

Probe mit der echten Historie: #194 ergibt keine Lead Time, #197 ergibt 12,9
Tage aus 6 Änderungen. Mit dem echten Ereignis: 1 Deploy, übrige Werte „keine
Daten“ oder „zu wenig Daten“. Security-Review ohne Befund, CI grün.

### 1.5 Richtigstellung zu Bericht 35

Bericht 35 nennt in 1.5, 2 und Roadmap 3 ungelesene Alarm-Mails als Grund für
die 12 Tage Ausfall. Das war eine falsche Annahme. Die Ownerin kannte die
Störung und hat sie bewusst zurückgestellt, weil sie anderes zu tun hatte. Der
Grund, den zweiten Alarmkanal vorzuziehen, entfällt damit.

### 1.6 Threat Modeling für die Benutzerregistrierung begonnen

Vorgestellt, **noch nicht entschieden**:

| STRIDE | Beispiel |
|---|---|
| Spoofing | Pre-Hijacking: fremde Adresse mit eigenem Passwort registrieren |
| Tampering | Mass Assignment, zum Beispiel ein Feld für die Rolle mitschicken |
| Repudiation | Massenanlage von Konten ohne verwertbare Spuren |
| Information Disclosure | Enumeration über Antwort oder Antwortzeit, gestohlene Links |
| Denial of Service | Flut von Bestätigungsmails |
| Elevation of Privilege | neues Konto mit zu vielen Rechten |

| Ablauf | Bewertung |
|---|---|
| **A (Empfehlung):** erst nur die E-Mail, immer gleiche Antwort, Passwort nach dem Klick auf den Link | Pre-Hijacking läuft ins Leere, der offene Endpunkt rechnet kein teures Hashing. Braucht Mailversand über eine Outbox |
| **B:** E-Mail und Passwort zusammen, dann bestätigen | vertraut, aber anfällig für Pre-Hijacking |
| **C:** ohne Bestätigung | einfach, aber fremde Adressen lassen sich belegen, „vergeben“ verrät Konten |

Restrisiko: Wer das Postfach übernommen hat, kann das Konto übernehmen.
Anmeldung und Passwort-Reset bekommen ein eigenes Modell.

## 2. Gelernt

- Ein EXIT-Trap in Bash sieht nach einem Signal oft den Exit-Code 0. Ohne eigene
  Traps für HUP, INT und TERM meldet ein abgebrochenes Skript Erfolg.
- Lassen sich zwei Dinge nicht gleichzeitig schreiben, kommt das zuletzt, was
  „fertig“ bedeutet. Alles davor muss wiederholbar sein.
- Eine geänderte Datei beweist keine Auslieferung. Erst ein neuer Digest steht
  für ein neues Image.
- „Keine Daten“ ist nicht 0, und eine Kennzahl braucht ihre Anzahl.
- Gezählt werden Freigaben, nicht Versuche, wenn ein Timer Fehlschläge
  wiederholt.
- `GIT_DIR` hat Vorrang vor `git -C`. Skripte und Tests, die ein bestimmtes
  Repository meinen, müssen das prüfen.
- Grüne Tests decken nur ab, woran jemand gedacht hat. Beide Code-Reviews fanden
  echte Fehler trotz grüner Tests.
- Ein Rot-Beweis kann eine Lücke im Test zeigen. Ein eingebauter Fehler blieb
  zuerst unbemerkt.
- Warum Menschen etwas getan oder gelassen haben, erfragt man, statt es aus
  Messwerten zu schließen.

## 3. Entscheidungen (ADR-Kandidaten)

| Code | Entscheidung | Kernbegründung |
|---|---|---|
| **E-5-215** (ADR-Kandidat) | Der Server schreibt DORA-Ereignisse in ein lokales Protokoll `events.jsonl`, eine Zeile je Wechsel, `deployed` vor dem Zustand. Schließt die offene Folgeentscheidung aus ADR-011 und präzisiert ADR-017: Der Merge-Commit ist die Freigabe, das DORA-Ereignis ist das Ergebnis am Server. | Eine Meldung an GitHub bräuchte ein langlebiges Token mit Schreibrecht auf dem Server. Das kehrte die Vertrauensrichtung des Pull-Deploys teilweise um. |
| **E-5-216** | Die Kennzahlen werden lokal aus einer Kopie des Protokolls und der git-Historie berechnet. Die Lead Time beginnt beim Merge und richtet sich bei Images nach dem Digest. Die Kopie entsteht mit `sudo` im Home, geht per `scp` zum Rechner und wird gelöscht. Die Rechte 0700 am Ordner bleiben (E-5-187). | Keine neuen Rechte und keine neue Verbindung. Der Digest belegt den Inhalt, eine geänderte Datei nicht. |
| **E-5-217** | Vor Phase 5 wird von den Resten der Phase 4 nur DORA umgesetzt. DAST, ADRs und das Löschen der alten Pakete laufen parallel. DAST muss laufen, bevor die Registrierung als fertig gilt. Ändert E-5-16. | Der Pull-Deploy mit Prüf-Gate, das Ziel von E-5-16, läuft. DAST braucht eine Anwendung mit mehr als `/health`, um etwas zu finden. |

Bestätigt, nicht neu entschieden:
- Zweiter Alarmkanal erst vor Production (Stand vor Bericht 35, siehe 1.5)
- E-5-191: Installation in Runden

## 4. Offene Punkte

- **Threat Modeling, zwei Fragen an die Ownerin:** Ablauf A oder B? Darf sich
  jeder registrieren oder nur eingeladene Personen?
- **Zertifikatserneuerung mit den neuen Skripten unbelegt.** Der erste Lauf ist
  in der Nacht zum 23.12. gegen 01:00 Ortszeit.
- **Webroot-Weg unbelegt**, frühestens ab etwa 31.01.2027 (Bericht 35, 4).
- **Kopierweg für das Protokoll nicht erprobt.** Die Befehle sind noch nicht
  geschrieben, eine Auswertung mit einer echten Kopie steht aus.
- **`shellcheck` nicht gelaufen**, es fehlt lokal.
- **Security-Reviews** beider PRs liefen vor den Korrekturen aus dem
  Code-Review. Die Korrekturen selbst sind durch Tests und CI gedeckt, nicht
  durch ein zweites Security-Review.
- **Bewusst akzeptiert:**
  - Ist das Protokoll nicht schreibbar, fehlt der Eintrag. Es gibt nur eine
    Warnung im Journal.
  - Fällt der Neustart des Servers um 04:00 Ortszeit in einen Deploy, kommt
    kurz ein Alarm. Der nächste gesunde Lauf hebt ihn auf.
  - Steht der ganze Server, fehlt der Beginn der Störung im Protokoll.
  - Ein Commit nach dem Bau des Images, aber vor der Freigabe, bekommt eine
    etwas zu kurze Lead Time.
- **Alte Pakete unter dem alten Namensraum löschen:** nur mit ausdrücklicher
  Freigabe, Weg ohne URLs mit dem alten Namen (Bericht 35, 4).
- **CLAUDE.md und `.claude/rules/lieferkette-und-ci.md`** nennen 5 statt 7
  Pflicht-Checks. Diese Dateien ändert nur die Ownerin.
- **Kandidaten aus Bericht 35, unverändert:** Selbstheilung im Deploy, `ignore`
  für Hauptversionen des SDK, statischer Test für `STAGING_LEGO_RUN_ARGS`.
- **Ablageort der Entscheidungen:**
  - E-5-215 und E-5-216: Nachtrag ADR-017, Verweis in ADR-011
  - E-5-217: Nachtrag ADR-011
  - E-5-209 bis E-5-214: wie in Bericht 35, 4

## 5. Phasen-Status und Gates

Phase 4: Pull-Deploy, Prüf-Gate, Erneuerung und DORA laufen. Offen sind DAST und
die ADRs. Phase 5 darf nach E-5-217 beginnen und startet mit dem Threat Modeling.

| Thema (CLAUDE.md 8) | Stand |
|---|---|
| DAST (OWASP ZAP) | ausgelöst, Frist nach E-5-217: vor Abschluss der Registrierung |
| Resilienz | **rückt nah:** Der Mailversand wäre der erste ausgehende Aufruf der Anwendung |
| Feature Flags | rückt näher, falls Teile der Registrierung unfertig gemergt werden |
| Contract Testing, mTLS | nicht ausgelöst |
| Mutation Testing, Last-Tests | nicht ausgelöst |
| LLM-Gate 6.4, Agentic-Gate 6.5 | nicht ausgelöst |

## 6. Technische Referenz (für Folgesitzungen)

### 6.1 Stände (22.12.2026)

| Gegenstand | Wert |
|---|---|
| `main` | `401a8599f2011b179cbfb27f344e9fcff54cf8cd` |
| Ausgerollt auf Staging | Run `51162722760`, Commit `d47af5f3daa4c0944ac5497ea1f5cd2f8145ddc0`, Bundle `sha256:eb6b870180cb56cc6b6a13ab46458b0c1a480140cd0b7124bd55c9fca9102373` |
| Images | unverändert wie Bericht 35, 1.9 |

`401a859` ändert nichts, was der Server braucht, und löste keine neue Freigabe
aus.

**In Runde 6 geänderte Dateien.** Alle übrigen wie Bericht 35, 6.1.

| Ziel | SHA-256 |
|---|---|
| `/usr/local/lib/identity-service/deploy-staging.sh` | `6e2be4d70bdab3504eb76441e8a026b88e4dd1c741e9cc8e741675cdb89206ec` |
| `/usr/local/lib/identity-service/lib/deploy-events.sh` (neu) | `96dc14a7cb28fb8d487fcdb02b326d352670c5fe56b6fa6bf783bc7eb627f47b` |
| `/etc/systemd/system/identity-service-deploy.service` | `048718926ebe07a34595a86d5efafa0444d94bf9b04b8dce98cc5db925e4d7bf` |

### 6.2 Was ein Merge auslöst

| Änderung | Kommt auf Staging |
|---|---|
| `deploy/staging.json`, `compose*.yaml` des Bundles, nginx-Konfiguration | automatisch, meist etwa 8 Minuten nach fertiger Freigabe |
| `src/`, `Dockerfile`, `docker/` | erst mit einem zweiten PR, der den neuen Digest in `deploy/staging.json` einträgt |
| Server-Skripte und Units | nur durch Installation von Hand; `scripts/lib/**` erzeugt trotzdem eine neue Freigabe |
| Doku, Tests, CI | gar nicht |

### 6.3 Exit-Codes (neu)

| Skript | Exit | Bedeutung |
|---|---|---|
| `deploy-staging.sh` | 129, 130, 143 | Abbruch durch HUP, INT, TERM; kein Ereignis |
| `Measure-DoraMetrics.ps1` | 2 | Voraussetzung fehlt oder git ist umgelenkt |
| `Measure-DoraMetrics.ps1` | 3 | Protokoll leer oder ungültig |
| `Measure-DoraMetrics.ps1` | 4 | git-Historie passt nicht zum Protokoll |

### 6.4 Läufe als Belege

- Nach #200: CI `51162722730`, CodeQL `51162722623`, Release Staging
  `51162722760`, Publish `51162722683`, Publish nginx `51162722599`
- Nach #201: CI `51170472817`, CodeQL `51170472609`, Publish `51170472803`,
  Publish nginx `51170472544`

### 6.5 Fallstricke, die Zeit gekostet haben

- `scp` mit „Permission denied (publickey)“: vermutlich ein Leerzeichen am
  Anfang der Eingabe in `Read-Host`. `$ziel.Trim()` half, die Kontrolle mit
  `"[$ziel]"` macht es sichtbar.
- Ein Satzzeichen am Ende eines eingefügten `git push` gehört zum Branch-Namen.
  Der Push scheitert dann, ohne etwas zu verändern.
- Die lokalen Deploy-Tests brauchen unter Git Bash
  `MSYS=winsymlinks:nativestrict`.
- `tar` in Git Bash hält `C:` für einen Rechnernamen, `--force-local` hilft.
- `grep -c $'\r'` meldete in Git Bash Zeilenenden, die es nicht gab. Byteweise
  nachzählen.

## 7. Lernbeilage

Die ausführliche Fassung steht im Lehrstoff.

| Schritt | Warum | Prinzip | Szenarien |
|---|---|---|---|
| Timer vor dem Merge anhalten | Die alten Skripte hätten die neue Freigabe ausgerollt, das erste Ereignis hätte gefehlt. | Erst die Automatik stoppen, dann ändern, wovon sie abhängt | Cronjob vor einer Migration, Autoscaling vor einem Umbau |
| Lokal protokollieren statt melden | Eine Meldung bräuchte ein Schreib-Token auf dem Server. | Least Privilege, auch für Messungen | Monitoring mit Leserechten, Backup-Konto ohne Löschrecht |
| Nur Wechsel aufschreiben | Bei einem Lauf alle 5 Minuten ginge das Wichtige unter. | Signal statt Rauschen | Alarme nur bei Zustandswechsel |
| Traps für Signale | Ein Abbruch meldete sonst Erfolg. | Fail closed: Unklar ist nicht gut | Zahlung mit Zeitüberschreitung, abgebrochenes Backup |
| Ereignis vor dem Zustand | Nach einem Absturz wird wiederholt statt verloren. | „Fertig“ zuletzt markieren | Nachricht erst nach der Verarbeitung bestätigen |
| Digests vergleichen | Eine geänderte Datei beweist kein neues Image. | Inhalt schlägt Name | Lockfile-Hash, Action-SHA |
| Fehler absichtlich einbauen | Nur so zeigt sich, ob der Test sie findet. | Prüfe die Prüfung | Feueralarm-Übung, Probe-Restore |
| Bei kaputten Daten abbrechen | Übersprungene Zeilen ergäben schöne, falsche Zahlen. | Lieber keine Antwort als eine falsche | Messreihe mit defektem Sensor |
| Bibliothek vor dem Skript installieren | Sonst gäbe es einen Moment, in dem das Skript ohne sie dasteht. | Abhängigkeiten zuerst | Datenbankspalte vor dem Code |
| Angriffe vor dem Code durchdenken | Jetzt kostet eine Änderung ein Gespräch, später einen Umbau. | Fehler finden, wo sie billig sind | Fluchtwege im Bauplan |

---

# Roadmap Sitzung 37

## 1. Zertifikatserneuerung der Nacht prüfen (kurz)

Warum zuerst: Das ist der letzte unbelegte Teil von Runde 5, und die Prüfung
dauert nur Minuten.
- `staging-edge-cert` bei Healthchecks ist „up“
- Journal von `identity-service-edge-cert.service` seit 23.12. 00:00 UTC zeigt
  `Skip renewal` und grüne Health

## 2. Threat Modeling der Registrierung abschließen

Warum: Der Ablauf bestimmt Datenmodell, Endpunkte und Tests. Er muss vor dem
ersten Code feststehen (CLAUDE.md Abschnitt 9). Bausteine:
- Entscheidung Ablauf A oder B (Empfehlung A, siehe 1.6)
- Entscheidung, wer sich registrieren darf: jeder oder nur Eingeladene
- fehlende Angriffe ergänzen, Missbrauchsfälle als Testfälle aufschreiben

## 3. Ersten kleinen Schritt zuschneiden

Warum: Ein vertikaler Durchstich bleibt prüfbar. Zu klären ist, was der kleinste
sinnvolle Teil ist und ob er ohne Mailversand auskommt. Kommt der Mailversand
hinzu, sind Timeout und Wiederholung fällig (Resilienz).

## 4. Datenbank, ORM und Passwort-Hashing

Warum: Alle drei sind noch offen, sicherheitsrelevant und neue Abhängigkeiten.
Vorher `/entscheidungen-suchen` und die Recherche nach CLAUDE.md Abschnitt 1.
Jedes Paket braucht Slopsquatting-Prüfung, ADR und Freigabe. Vorgegeben sind
Testcontainers und ein eigenes Netz `data` ohne nginx.

## 5. Parallel, solange noch kein Code entsteht (E-5-217)

- Nachtrag ADR-017 (E-5-209 bis E-5-212, E-5-214 bis E-5-216) und ADR-011
  (E-5-217)
- ADR zu DNS/TLS, ADR zur Umbenennung (E-5-213)
- DAST als Konzept
- alte Pakete löschen, nur mit ausdrücklicher Freigabe
- erste echte DORA-Auswertung mit den Befehlen für die Kopie

## 6. Kurze Punkte der Ownerin

- CLAUDE.md und `.claude/rules/lieferkette-und-ci.md`: 7 statt 5 Pflicht-Checks
- Beschreibung der Firewall-Policy aktualisieren
- ADR-015 bis ADR-017 auf „Akzeptiert“

## 7. Zurückgestellt, nicht aufgehoben

Wie Bericht 35, Roadmap 7 und 9. Der zweite Alarmkanal steht wieder unter „Vor
Production“.

## 8. Vor oder in der Sitzung zu verstehen (vor Code)

Lehrstoff: [Lehrstoff: DORA, Ereignisprotokoll und Threat Modeling](https://claude.ai/artifact/1MnJMBnwACGaTphhZyvo7u),
Abschnitt 10

- **Pre-Hijacking:** Der Angreifer registriert eine fremde Adresse mit seinem
  Passwort und wartet, bis das Opfer sie bestätigt. Setzt erst der Besitzer des
  Postfachs das Passwort, läuft der Angriff ins Leere.
- **Enumeration:** Unterschiedliche Antworten oder Antwortzeiten verraten, wer ein
  Konto hat. Deshalb gleiche Antwort und ähnliche Dauer in beiden Fällen.
- **Outbox:** Ein Auftrag wird zuerst in der Datenbank gespeichert und getrennt
  ausgeführt. Die Antwort hängt dann nicht am Mailserver.

## 9. Optionale Vorbereitung

- Im Lehrstoff die Geschichte „Das Schließfach mit dem Zweitschlüssel“ lesen.
- Überlegen, wer sich später registrieren soll: jeder oder nur Eingeladene.
