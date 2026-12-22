# Sitzungsbericht Sitzung 35

**Datum:** 22.12.2026 (Arbeit am 02.12., 09.12. und 22.12.2026)
**Phase:** Schritt 5 (CD), Phase 4: Erneuerung des nginx-Zertifikats in
Betrieb, Ping-URLs rotiert, **Deploy-Timer dauerhaft an**, Zeitgrenzen und
Zeitbudget im Deploy. Ausfall von Staging vom 10.12. bis 22.12. gefunden und
behoben. Umzug nach der Umbenennung des Repositorys abgeschlossen, Server auf
Stand `66d00cc`. Offen in Phase 4: DORA-Ereignisse, DAST, ADRs.
**Vorgänger:** sitzung-34.md (abgeschlossen 25.11.2026)

**Lehrstoff:** [Lehrstoff: Betrieb, Vorfall und Umzug von Staging](https://claude.ai/artifact/SKKxYcerT2tn2e94bp5uXT)
(privat, nur für die Ownerin sichtbar)

---

## 1. Erledigt

### 1.1 Runde 4: Erneuerung des nginx-Zertifikats installiert (02.12., E-5-191, E-5-209)

- Bei Healthchecks den Check `staging-edge-cert` angelegt. Die Ping-URL per
  `read -rsp` nach `/etc/credstore/identity-service-edge-cert.ping-url`
  geschrieben (`600 root:root`, 56 Bytes, ohne Zeilenende).
- Paket per `git archive` aus `85f4473`, SHA-256
  `852b0bb5169a2131c056dae410b6282371e483190c571e60f256b888dd254aad`. Am
  Server Paket und 7 Dateien per `sha256sum -c` geprüft, Ist-Stand nach
  Bericht 34 belegt. Die drei neuen Ziele existierten vorher nicht.
- Installiert, Hashes am Ziel geprüft, `systemd-analyze verify` Exit 0,
  `daemon-reload`.
- **Probelauf mit `--force` über einen befristeten Drop-in**
  `/run/systemd/system/identity-service-edge-cert.service.d/50-force.conf`,
  der nur `ExecStart` ersetzt (E-5-209). Danach Drop-in entfernt,
  `DropInPaths=` leer belegt. Ergebnis 02.12. 13:48 UTC:
  - lego erneuert, nginx per HUP neu geladen, Health grün, ausgeliefertes
    Zertifikat geprüft.
  - Ausgeliefertes Zertifikat und Datei im Volume haben dieselbe Seriennummer,
    gültig bis 02.03.2027.
  - **Befund:** `renewal: random delay. sleep=56.7s`. Das führte zu #187
    (1.4).
  - `Authorization is already valid; skipping the challenge`: Der Weg über
    Webroot ist damit **noch nicht** belegt (siehe 4).
- Lauf ohne `--force` über die Unit: `Skip renewal`, Reload, Health grün,
  Exit 0. Der Healthcheck meldete beide Läufe.
- `identity-service-edge-cert.timer` mit `enable --now` eingeschaltet.

### 1.2 Ping-URLs rotiert (02.12., E-5-104)

Für drei Checks bei Healthchecks je einen neuen Check angelegt, die alten
gelöscht. Neue Namen: `staging-host-3`, `staging-api-cert-3`,
`staging-deploy-2`. Alle vier Checks tragen das Tag `staging`.

Am Server jede Datei unter `/etc/credstore/` per `read -rsp` ersetzt:
- Die Form wurde geprüft. Eine Eingabe mit falscher Form (45 statt 56
  Zeichen) wurde abgewiesen.
- Ersetzt wurde atomar über `.new` und `mv`, ohne Zeilenende,
  `600 root:root`, 56 Bytes.

Danach je ein Lauf von Hand, und der Ping kam beim neuen Check an.

### 1.3 Deploy-Timer eingeschaltet (02.12. und 09.12., E-5-190)

- 02.12. 14:40 UTC: Deploy von Hand. `Entscheidung: deploy`, Freigabe
  `85f4473`, nginx neu erzeugt, Health grün. Der zweite Lauf ergab `noop`.
- Am 02.12. stand der Timer noch auf `disabled`. Eingeschaltet am 09.12. um
  14:35 UTC. Die ersten drei Läufe über den Timer ergaben `noop`, Health grün.

### 1.4 PR #187: lego ohne eigenen Zufallsschlaf (09.12., E-5-210)

- Ohne Terminal schläft lego vor jeder echten Erneuerung zufällig 0 bis 8
  Minuten, die Skripte geben lego aber nur 300 s.
- Belegt im Quellcode von lego v5.6.0 und v5.9.0 im Primär-Repo.
- `--no-random-sleep` steht jetzt im gemeinsamen Anfang
  `STAGING_LEGO_RUN_ARGS` in `scripts/lib/staging-runtime.sh`, für den
  Erst-Deploy und für die Erneuerung.

Am selben Tag gemergt (Dependabot, gelesen und geprüft): #181 codeql-action,
#182 distroless, #183 aspnet, #185 xunit.v3, #186 lego v5.9.0.

### 1.5 Vorfall: Staging vom 10.12. bis 22.12.2026 nicht erreichbar (E-5-214)

- **Symptom:** Der Healthcheck `staging-deploy-2` war rot, insgesamt rund 19
  Tage Ausfallzeit im Dezember, davon 12 am Stück. Im Journal Exit 12
  („ausgerollt, aber ungesund“) mit `curl: (7) Failed to connect … port 443`.
- **Gemessen am 22.12.:**
  - nginx: `Exited (0)`, Ende 10.12. 03:00:00 UTC,
    `"HasBeenManuallyStopped":true`
  - API: `Up`, `false`
  - Beide mit `restart: unless-stopped`
  - Im Journal kündigt `systemd-logind` ab 02:50 UTC einen Neustart des
    Servers um 03:00 UTC an (unattended-upgrades,
    `Automatic-Reboot "true"`, `Automatic-Reboot-Time "04:00"` Ortszeit).
  - Nach dem Neustart unternahm der rootless dockerd keinen Startversuch für
    nginx.
- **Ursache:** Die tägliche Erneuerung lädt nginx mit `docker kill -s HUP`
  (E-5-205). Docker setzt bei jedem Signal über `docker kill` die Markierung
  „von Hand gestoppt“ (moby `daemon/kill.go`, `killWithSignal`). Nur beim
  Herunterfahren des Daemons setzt Docker sie nicht. Mit `unless-stopped`
  startet Docker nginx deshalb nach dem Neustart nicht.
- **Sofortmaßnahme 22.12.:** `docker start identity-service-staging-nginx-1`
  als Nutzer `deploy`, danach `Up`.
- **Dauerhafte Lösung:** PR #196 (1.8).
- **Warum 12 Tage:** Die Alarm-Mails von Healthchecks blieben ungelesen.

### 1.6 Umbenennung des Repositorys nachgezogen: PR #194 (E-5-213)

Das Konto wurde in `WaCoderVe` umbenannt. IDs am 22.12. neu gemessen und
unverändert: Repository `1296648545`, Besitzer `291064355`, Typ User.

GHCR leitet nicht um. Veröffentlichungen in den alten Namensraum scheiterten
mit `denied: not_found: owner not found`.

#194 (Squash `88bc582`):
- Alle Vorkommen ersetzt: CODEOWNERS, die Workflows `publish*.yml` und
  `release-staging.yml` (Image-Namen, Predicate-Typ), Dummy-Referenzen in
  `ci.yml`, `deploy/staging.json` (neuer Namensraum, noch alte Digests),
  `scripts/lib/release-rules.sh`, Kommentare und Tests.
- `scripts/lib/registry-only.sh` ist die einzige Quelle für `EXPECTED_REPO`
  und `REGISTRY_PREFIX`.
- `scripts/test-release-file.sh` mit neuen Konsistenzprüfungen:
  - `IMAGE_NAME` der drei Workflows, `RELEASE_IMAGE_NAME`,
    `RELEASE_PREDICATE_TYPE` und `REGISTRY_PREFIX` passen zum Besitzer.
  - Referenzen in `staging.json` liegen unter dem Präfix.
  - Jede Zeile in CODEOWNERS endet genau auf `@WaCoderVe`. Das wurde nach dem
    Code-Review verschärft, damit sich keine Mit-Owner einschleichen.
- Neue Negativfälle: alter Namensraum, altes Repository in
  `runInvocationURI`.
- Im CI-Log alle neuen Prüfungen „ok“.

Die vier Pakete unter dem neuen Namensraum starteten **öffentlich**. Die
Ownerin hat jedes auf privat gestellt und Zugriffe gesetzt: Actions Write,
Maschinenkonto Read. Anonym gemessen: 401 bei `identity-service`, `-nginx`,
`-lego` und `-release`.

### 1.7 Dependabot-PRs und Base-Images (22.12.)

- **#195** `fix(deps): update aspnet and lego images for high CVEs`
  (`9279eb4`).
  - #189 (aspnet) und #193 (lego) blockierten sich gegenseitig: Der Pflicht-Scan
    im Strict-Mode prüft alle Images, und jeder PR scheiterte an den CVEs des
    anderen Images.
  - Der gemeinsame PR nutzt dieselben Digests, direkt aus der Registry
    aufgelöst:
    - aspnet `10.0-noble-chiseled@sha256:b0d2fb5222beaf8dd6501192a8cafbef42a04fcfcc72602ecd4c4e756aacc2fb`
    - lego `v5.10.3@sha256:0fa29493509862be957ae838f71b1694dc62f57bd39deedad339b9d62d43bbf3`
  - #189 und #193 als „Superseded by #195“ geschlossen.
- **#188** codeql-action, gemergt nach „Update branch“.
- **#192** grype v0.124.0 `@sha256:4a04a5aa499cf7b31034a7a64adc098d642ab35b76535db878503dfacf8e9a77`.
  - Digest gegen die Registry geprüft.
  - Der Scan ist nicht blind: lego 6 deb + 214 golang, nginx 150 deb, API
    weiterhin Funde mit Medium.
  - Gegenproben bestanden. Eine v0.123.0 gibt es nicht, und v0.124.0 bringt
    keine Breaking Changes.
- **#190** (Hauptversion des SDK) geschlossen.

### 1.8 PR #196: nginx startet nach einem Neustart des Servers wieder (E-5-214)

- `compose.staging.yaml`: nginx bekommt `restart: always`, die API bleibt bei
  `unless-stopped`. Ein Kommentar nennt die Ursache.
- `scripts/test-staging-config.sh` Abschnitt 7a prüft beide Werte.
- Rot-Beweis lokal über `docker compose config`.
- Squash `0355bdb`.

### 1.9 PR #197: erste Freigabe im neuen Namensraum

`deploy/staging.json`, Digests aus den Zeilen „Pruef-Gate bestanden“ der
Veröffentlichungsläufe (22.12.):

| Image | Digest | Lauf |
|---|---|---|
| API | `ghcr.io/wacoderve/identity-service@sha256:70e0acbe0bb6b07a4a631e0479e7c1dad5f49da18558d4dfbd6b801a9c27fdaf` | Publish `51051859012` |
| nginx | `ghcr.io/wacoderve/identity-service-nginx@sha256:cc9bafd0a8728259b4cbfb069bae4039dbd93f25d6da8b6f774304046e87ded8` | Publish nginx `51051859042` |
| lego | `ghcr.io/wacoderve/identity-service-lego@sha256:fcb128dee78ce31e505babfdfd5a934f2d8b3a4774697fe6eb7e56b69b1559c8` | Publish lego `51036137592`, Versuch 4 |

- Bei Publish lego scheiterten die Versuche 1 und 2 mit `unknown blob` beim
  Übernehmen fremder Schichten (vorübergehender Fehler der Registry).
- Versuch 3 lud hoch und scheiterte dann wie erwartet an der Sichtbarkeit
  (Paket öffentlich).
- Versuch 4 war grün.
- Release Staging `51057764183` (Versuch 2) grün. Squash `ae73e1f`.

### 1.10 PR #198: Zeitgrenzen für `gh` und Zeitbudget (E-5-211, E-5-212)

- `attest_gh` in `scripts/lib/attestation-rules.sh`: jeder `gh`-Aufruf über
  `timeout --kill-after=5 30`.
  - Hänger im Nachweis: Exit 3.
  - Hänger in einer Gegenprobe: Exit 5, nie „abgelehnt aus dem erwarteten
    Grund“ (E-5-114).
- `deploy-staging.sh` Schritt 5a „Zeitbudget“:
  - Vor dem Umschalten müssen noch `SWITCH_RESERVE_SECONDS=960` bis
    `DEPLOY_TIMEOUT_SECONDS=2700` bleiben, sonst Exit 14 ohne Änderung.
  - Die Uhr kommt aus `/proc/uptime`.
  - `compose up` mit `--kill-after=10`.
- `fetch-release.sh`: `docker rm` mit `timeout 60`.
- Kommentar der Deploy-Unit nachgezogen, `TimeoutStartSec` unverändert 45 min.
- Neuer Test `scripts/test-attestation-rules.sh` (17 Fälle) mit eigenem
  Schritt in `ci.yml`. Abschnitt Zeitbudget in `test-deploy-staging.sh`.
- Nach dem Rebase auf `ae73e1f` lokal grün:
  - `test-attestation-rules` 17
  - `test-deploy-staging` 194
  - `test-renew-edge-certificate` 65
  - `test-package-private` 23
  - `test-release-state` 71
- Code-Review high: 7 Befunde, alle behoben. Security-Review ohne Befund.
- Squash `66d00cc`.

### 1.11 Runde 5 am Server (22.12.)

1. Paket per `git archive` aus `66d00cc`, signiert und auf `main`, nur die 10
   geänderten Dateien. SHA-256
   `debfad04f3ad7d9d481dbf8acaeef039d3f3797aea56800b228cf123842f3e2a`.
   Übertragen mit `scp`, am Server 11 × OK.
2. Ist-Stand der 10 Ziele entsprach exakt Runde 4 (10 × OK). Erst danach
   Deploy-Timer angehalten.
3. Installiert. Neuer Stand am Ziel 10 × OK, Rechte 755 bzw. 644 root:root,
   `systemd-analyze verify` ohne Ausgabe, `NeedDaemonReload=no`.
4. Deploy von Hand, 13:20 UTC:
   - Freigabe-Nachweis für
     `ghcr.io/wacoderve/identity-service-release@sha256:7f2770bbd254dac4e3315bb9c3656cea46a5bde1459032d5ab0fc44bd4e44d05`
     mit allen Gegenproben, Prüf-Gate für alle drei Images bestanden.
   - Zeitbudget ok. Erwartete Warnung `kein Rueckweg moeglich`, weil
     `current` im alten Namensraum lag.
   - API und nginx neu erzeugt, Health grün im 1. Versuch.
   - Ausgerollt: Run `51062713693`, Commit `66d00cc2639777fe2623c90e8a01899f28c500e3`.
5. Am Container gemessen: nginx `Restart=always`, API `unless-stopped`, beide
   `HasBeenManuallyStopped=false`.
6. Timer wieder gestartet. Zwei Läufe `noop`, Health grün.
   `staging-deploy-2` ist up.
7. Wegwerf-Ordner und Paket gelöscht.

## 2. Gelernt

- `docker kill -s HUP` markiert einen Container als von Hand gestoppt. Mit
  `restart: unless-stopped` kommt er nach einem Neustart des Servers nicht
  wieder, obwohl er nie wirklich gestoppt wurde.
- Ein Healthcheck, dessen Mails niemand liest, verlängert einen Ausfall nur.
  Ein Alarmkanal braucht einen Leser.
- GitHub leitet nach einer Umbenennung Web und git um, GHCR nicht. Der alte
  Namensraum nimmt keine Uploads mehr an, und der alte Name ist für andere
  frei.
- Neue Pakete eines Workflows starten auch unter dem neuen Namensraum
  öffentlich. Die Prüfung der Sichtbarkeit schlägt dann fail closed fehl, bis
  das Paket privat ist.
- Zwei Bot-PRs für verschiedene Images können sich gegenseitig blockieren,
  wenn der Pflicht-Scan im Strict-Mode alle Images prüft. Die Lösung ist ein
  gemeinsamer PR.
- Ein Hänger in einer Gegenprobe beweist nichts und darf nie als
  „korrekt abgelehnt“ zählen.
- Ein Zeitbudget prüft man vor dem Punkt ohne Wiederkehr, nicht als Summe
  aller Einzelgrenzen.
- lego schläft ohne Terminal vor jeder echten Erneuerung bis zu 8 Minuten.
  Eine Zeitgrenze muss das berücksichtigen oder den Schlaf abschalten.
- Ein Drop-in unter `/run/systemd/system` ändert eine Unit nur bis zum
  nächsten Neustart und lässt Sandbox und Credentials unverändert.
- Eine Vorhersage über das Verhalten am Server („der Deploy wird Alarm
  schlagen“) war falsch, weil die alten Skripte den alten, unveränderten Tag
  lasen. Erst messen, dann aussagen.
- `Authorization is already valid` heißt: Die Prüfung von Let's Encrypt lief
  nicht. Ein solcher Lauf belegt den Webroot-Weg nicht.

## 3. Entscheidungen (ADR-Kandidaten)

| Code | Entscheidung | Kernbegründung |
|---|---|---|
| **E-5-209** (ADR-Kandidat) | Manuelle Sonderläufe einer Unit mit umfangreicher Sandbox laufen über einen befristeten Drop-in in `/run/systemd/system/<unit>.d/`, der nur `ExecStart` ersetzt. Davor und danach wird `DropInPaths` mit `systemctl show` geprüft. Änderung von E-5-58. | Belegt den echten Weg mit Sandbox und Credential statt einer Nachbildung. `/run` verfällt beim nächsten Neustart von selbst, es entsteht keine zweite Quelle für die Eigenschaften der Unit. |
| **E-5-210** | lego läuft immer mit `--no-random-sleep`, festgelegt im gemeinsamen Anfang `STAGING_LEGO_RUN_ARGS`. Präzisiert E-5-205 und E-5-199. | Der Zufallsschlaf von bis zu 8 min passt nicht in die Grenze von 300 s. Der Timer verzögert ohnehin zufällig. |
| **E-5-211** | Jeder `gh`-Aufruf in den Prüfskripten läuft über `timeout --kill-after=5 30`. Ein Hänger im Nachweis endet mit Exit 3, ein Hänger in einer Gegenprobe mit Exit 5 und nie als bestandene Ablehnung (E-5-114). | `gh` war der letzte Netzaufruf ohne eigene Grenze. Fail closed. |
| **E-5-212** | Der Deploy prüft vor dem Umschalten, ob die Reserve für den kritischen Abschnitt (960 s) bis zum Abbruch durch systemd (2700 s) noch da ist. Sonst Exit 14 ohne Änderung. Monotone Uhr aus `/proc/uptime`. Präzisiert E-5-189. | Prüfschritte können wachsen, ohne das Umschalten zu gefährden. Abbruch nur dort, wo er nichts kostet. |
| **E-5-213** (ADR-Kandidat) | Umbenennung des Kontos: Der erwartete Repository-Name und das Registry-Präfix stehen nur in `scripts/lib/registry-only.sh`. Die CI prüft alle abhängigen Stellen (Workflows, `staging.json`, Predicate-Typ, CODEOWNERS) gegen diese Quelle. Der alte Namensraum ist ein Negativfall. Die IDs aus E-5-121 bleiben der Anker. | Der alte Name ist frei (Übernahme möglich). Eine Quelle verhindert halbe Umzüge, die Prüfungen machen einen vergessenen Rest zum CI-Fehler. |
| **E-5-214** | nginx bekommt in `compose.staging.yaml` `restart: always`, die API bleibt bei `unless-stopped`. Ändert E-4b-9 nur für nginx in Staging. | HUP über `docker kill` setzt die Markierung „von Hand gestoppt“. Ohne `always` kommt nginx nach dem automatischen Neustart des Servers nicht wieder (Vorfall 10.12.). |

Angewendet, nicht neu entschieden:
- E-5-104: Rotation der Ping-URLs
- E-5-190: Deploy-Timer
- E-5-191: Installation in Runden
- E-5-121: IDs statt Namen
- E-5-114: Gegenproben fail closed
- E-5-125: nginx als eigenes Image
- CLAUDE.md Abschnitt 4: Gekoppelte Änderungen gehören atomar in einen PR (#195).

## 4. Offene Punkte

- **Alte Pakete unter dem alten Namensraum löschen.**
  - Stand: Die vier Pakete existieren noch, nehmen aber keine Uploads mehr an.
  - Risiko: gering, denn die Server-Skripte akzeptieren nur noch den neuen
    Namensraum, und E-5-121 bindet an die IDs.
  - Weg: Er muss ohne URLs mit dem alten Namen auskommen, weil ein Blocker
    der Ownerin sie sperrt. Vermutlich über die Paketliste des Kontos.
- **Erneuerung des Zertifikats mit den neuen Skripten unbelegt.** Der erste
  Lauf ist in der Nacht zum 23.12. gegen 01:00 Ortszeit. Prüfen:
  `staging-edge-cert` ist „up“, im Journal ist `Skip renewal` zu sehen.
- **Webroot-Weg unbelegt.** Beide Läufe am 02.12. übersprangen die Prüfung
  (gültige Authorization). Belegt wird er frühestens mit der ersten echten
  Erneuerung im Fenster von ARI, etwa ab dem 31.01.2027. Jeder weitere Lauf
  mit `--force` zählt gegen das Limit für doppelte Zertifikate von Let's
  Encrypt und ist nur bewusst einzusetzen.
- **Zweiter Alarmkanal** (bisher erst „vor Production“). Wegen des Vorfalls
  vorziehen: Filter oder Weiterleitung im Postfach, oder ein zweiter Kanal
  bei Healthchecks.
- **Kandidat Selbstheilung im Deploy:** Bei `noop` und rotem Health einmal
  `compose up` für den Stand in `current` versuchen, bevor Exit 12. Thema
  Resilienz (CLAUDE.md Abschnitt 8). Erst als Konzept, nicht ohne Freigabe.
- **Neustart des Servers um 04:00 Ortszeit** bleibt aktiv. Er ist mit
  E-5-214 abgesichert. Ob ein Fenster mit Ankündigung sinnvoller ist, ist zu
  bewerten.
- **CLAUDE.md und `.claude/rules/lieferkette-und-ci.md`** nennen 5 Pflicht-Checks.
  Tatsächlich sind es 7: zusätzlich `Image-Scan Drittanbieter (lego)` und
  `Image-Scan Drittanbieter (nginx)`. Diese Dateien ändert nur die Ownerin.
- **Token von `gh` am lokalen Rechner läuft am 23.12.2026 ab.** Die Ownerin
  muss es erneuern, sonst scheitern alle Abfragen über `gh`.
- `dependabot.yml`: ein `ignore` für Hauptversionen des SDK als Kandidat
  (Anlass #190). Zurückgestellt wie E-5-128 und E-5-129.
- Statischer CI-Test, dass jeder lego-Aufruf `STAGING_LEGO_RUN_ARGS` nutzt.
  Kandidat, bisher nur durch den Code-Review gedeckt.
- Mit jeder Freigabe, deren Bundle die nginx-Konfiguration ändert, wird nginx
  neu erzeugt. Das ist bekannt und akzeptiert.
- `jq` fehlt lokal. `test-release-file.sh`, `test-staging-config.sh` und
  `verify-release-file.sh` laufen nur in der CI.
- Gemergte lokale Branches dieser Sitzung löschen (Freigabe der Ownerin).
- **Ablageort der Entscheidungen:**
  - E-5-209 bis E-5-212 und E-5-214: Nachtrag ADR-017
  - E-5-213: eigenes ADR (Umbenennung, Identität über IDs) oder Nachtrag
    ADR-010

## 5. Phasen-Status und Gates

Phase 4 (CD): Pull-Deploy läuft automatisch alle 5 Minuten mit
Signatur-, Provenance- und Sichtbarkeits-Gate. Die Erneuerung läuft täglich.
Es fehlen DORA-Ereignisse (Schritt 6), DAST (Schritt 7) und die ADRs.

| Thema (CLAUDE.md 8) | Stand |
|---|---|
| DAST (OWASP ZAP) | **Ausgelöst**: Staging ist stabil und wird automatisch ausgerollt |
| Resilienz | näher gerückt: Zeitgrenzen gesetzt, Selbstheilung im Deploy als Kandidat |
| Feature Flags, Contract Testing, mTLS | nicht ausgelöst |
| Mutation Testing, Last-Tests | nicht ausgelöst |
| LLM-Gate 6.4, Agentic-Gate 6.5 | nicht ausgelöst |

## 6. Technische Referenz (für Folgesitzungen)

### 6.1 Stände (22.12.2026)

| Gegenstand | Wert |
|---|---|
| `main` | `66d00cc` |
| Ausgerollt auf Staging | Run `51062713693`, Commit `66d00cc2639777fe2623c90e8a01899f28c500e3`, Bundle `sha256:7f2770bbd254dac4e3315bb9c3656cea46a5bde1459032d5ab0fc44bd4e44d05` |
| Images | wie in 1.9 |
| Repository-ID / Besitzer-ID | `1296648545` / `291064355` (gemessen 22.12.) |
| Namensraum | `ghcr.io/wacoderve`, vier Pakete privat (anonym 401) |
| Zertifikat `edge` | ausgestellt 02.12.2026, gültig bis 02.03.2027 |
| Installationspaket Runde 5 | Commit `66d00cc`, SHA-256 `debfad04f3ad7d9d481dbf8acaeef039d3f3797aea56800b228cf123842f3e2a` |

**Installierte Dateien am Server (Stand nach Runde 5).** Alle übrigen
Dateien sind unverändert wie in Bericht 33, 6.1, und Bericht 34, 6.1.
Geprüft am 22.12. per Hash gegen `66d00cc`: `restart-api.sh`,
`verify-package-private.sh`, `nginx.Dockerfile`, `lib/release-state.sh`,
`renew-api-certificate.sh`, die Units `deploy.timer`, `api-restart.service`,
`api-cert.service`, `edge-cert.service` und `edge-cert.timer`.

| Ziel | SHA-256 |
|---|---|
| `/usr/local/lib/identity-service/deploy-staging.sh` | `b0e0e4afe882d8772687824a9e62087fe200e323e8752e453c49c4018df09561` |
| `/usr/local/lib/identity-service/fetch-release.sh` | `065e76e0621e6565ea9fd76e3a37f7c3152e775e01b0b66c52bd8633cb151629` |
| `/usr/local/lib/identity-service/verify-release.sh` | `740ab356cb784b0940efd10a66d1bb3e49fc485c626d85c2cd04641885b7ec38` |
| `/usr/local/lib/identity-service/verify-attestations-server.sh` | `547988ffb4b6a1254d4174a919aaed5acabc3c622952c83faa969b4fbbe72340` |
| `/usr/local/lib/identity-service/renew-edge-certificate.sh` | `e14cd05185ba79ead7741d4b512b099af99e049c756f5964ac0c0bf7663d194d` |
| `/usr/local/lib/identity-service/lib/release-rules.sh` | `bed0679e822cac44d05a03cbbd15a1779d30308ceb54a2e16e4a2b0d25341aca` |
| `/usr/local/lib/identity-service/lib/registry-only.sh` | `a3d8152d9c1a9162f469f782b08fe0b5f8992a8c5e1155bfe2952e3996c69377` |
| `/usr/local/lib/identity-service/lib/attestation-rules.sh` | `a3f27a5f489353639efe4b8919eb20d1ad760b8bcde2450a1feea61073fe95ac` |
| `/usr/local/lib/identity-service/lib/staging-runtime.sh` | `7caf985b398ded54d89f47decface6bbbf56c037c8905dcfa0184035a1bf87b3` |
| `/etc/systemd/system/identity-service-deploy.service` | `044c8e13e4e51965b60cfb1ab42588625f4811942ac544b7d702b86b7aeb58ff` |

Die Ist-Hashes vor Runde 5 (Stand Runde 4, für einen Rückweg) stehen in
Bericht 34, 6.1. `deploy-staging.sh` und die Deploy-Unit hatten die Werte
„Sollstand Runde 4“, die übrigen acht die Werte aus Bericht 33, 6.1.

### 6.2 Exit-Codes (neu)

| Skript | Exit | Bedeutung |
|---|---|---|
| `deploy-staging.sh` | 14 | Zeitbudget erschöpft vor dem Umschalten, nichts geändert (E-5-212) |
| `lib/attestation-rules.sh` | 3 / 5 | `gh` hing im Nachweis / in einer Gegenprobe (E-5-211) |

### 6.3 Healthchecks

| Check | Unit | Credential |
|---|---|---|
| `staging-deploy-2` | `identity-service-deploy.service` | `/etc/credstore/identity-service-deploy.ping-url` |
| `staging-edge-cert` | `identity-service-edge-cert.service` | `/etc/credstore/identity-service-edge-cert.ping-url` |
| `staging-api-cert-3` | `identity-service-api-cert.service` | `/etc/credstore/identity-service-api-cert.ping-url` |
| `staging-host-3` | `host-health-check.service` | `/etc/credstore/host-health-check.ping-url` |

Alle vier tragen das Tag `staging`, und die Benachrichtigung ist an. Neue
URLs per `read -rsp`, Form `https://hc-ping.com/<UUID>`, 56 Bytes, ohne
Zeilenende, `600 root:root`.

### 6.4 Läufe als Belege

- Publish `51051859012`, Publish nginx `51051859042`, Publish lego
  `51036137592` (Versuch 4), Release Staging `51057764183` (Versuch 2)
- Deploy am Server: 02.12. 14:40 UTC (`85f4473`), 22.12. 13:20 UTC (`66d00cc`)

### 6.5 Fallstricke, die Zeit gekostet haben

- `docker kill -s HUP` setzt die Markierung „von Hand gestoppt“ (Vorfall).
- „Re-run“ im falschen Lauf: Vor dem Klick Name und Versuch des Laufs oben
  prüfen. Am sichersten ist der direkte Link.
- `Read-Host` erwartet eine Eingabe. Wer dort einen Befehl einfügt, startet
  nichts. Die Kontrollausgabe `[...]` zeigt das.
- `update-branch` über die API ist für den Agenten gesperrt. Die Ownerin
  klickt „Update branch“ in der Oberfläche.
- Workflow-Änderungen pusht die Ownerin selbst per `! git push`.
- Ein Blocker der Ownerin sperrt URLs mit dem alten Kontonamen. Links nur mit
  dem neuen Namen geben.
- `unknown blob` beim ersten Push in ein neues Paket war vorübergehend.
  Einmal neu starten, bevor man den Upload umbaut.

## 7. Lernbeilage

Je Schritt: warum er so gemacht wurde, das Prinzip dahinter und wo dasselbe
Muster wieder vorkommt. Die ausführliche Fassung mit Diagrammen steht im
Lehrstoff.

| Schritt | Warum | Prinzip | Szenarien |
|---|---|---|---|
| Ist-Stand per Hash belegen, bevor man ersetzt | Man weiß, was man ersetzt, und hat einen bekannten Stand zum Zurückgehen. Weicht er ab, hat jemand anderes etwas geändert. | Bekannter Ausgangszustand | Datenbank-Migration, Firmware-Update, `terraform plan` vor `apply` |
| Deploy-Timer während der Installation anhalten | Kein Lauf soll halb alte, halb neue Dateien laden. | Keine gemischten Zustände | Cronjobs während eines Deploys, Rollout pausieren, Wartungsmodus |
| Prüfsumme am Server, dann noch einmal am Ziel | `scp` Exit 0 heißt nur „etwas kam an“. | Erfolg beim Empfänger messen | Installer-Download, Probe-Restore eines Backups, ausgeliefertes Zertifikat prüfen |
| `daemon-reload` nach geänderter Unit | systemd hält Units im Speicher. Die Datei allein wirkt nicht. | Datei und laufender Zustand sind zwei Dinge | nginx-Reload, Umgebungsvariablen eines Prozesses |
| Ersten Deploy von Hand starten | Er hatte keinen automatischen Rückweg. Jemand soll zusehen. | Risiko dort, wo Aufsicht ist | Erste Pipeline, erste Migration, Canary |
| Nächster Lauf muss `noop` sein | Sonst stimmt der gespeicherte Zustand nicht, und Staging würde ständig neu erzeugt. | Idempotenz | Ansible `changed=0`, Terraform ohne Diff |
| Paket und Ordner danach löschen | Kopien werden zur zweiten, veralteten Quelle. | Eine Quelle der Wahrheit | Alte Releases, verwaiste Branches, alte Pakete |
| Drop-in in `/run` für den `--force`-Lauf | Echte Unit mit Sandbox, und die Ausnahme verfällt von selbst. | Den echten Weg testen, Ausnahmen befristen | Debug-Schalter, befristete Firewall-Regel |
| Vorfall Schritt für Schritt messen | Jede Messung engt die Ursache ein, bevor repariert wird. | Erst Ursache, dann Reparatur | Störungen in Production, flackernde Tests |
| Zeitbudget vor dem Umschalten prüfen | Ein Abbruch mitten im Umschalten hinterließe einen halben Zustand. | Abbrechen, solange es nichts kostet | Datenbank-Transaktion, Go/No-Go-Punkt |
| Namen an einer Stelle, IDs als Anker | Ein freigewordener Name kann übernommen werden, halbe Umzüge fallen sonst nicht auf. | Vertraue IDs, nicht Namen | E-Mail-Adresswechsel, Paketname, Domain |
| Gekoppelte Bot-PRs zusammenlegen | Die CI prüft den Zustand des ganzen Repositorys. | Zustände statt Absichten | SDK-Pin und Image, Service-Name und Zertifikat |

---

# Roadmap Sitzung 36

## 1. Erneuerung der Nacht prüfen und `gh`-Token erneuern

Warum zuerst: Das Token läuft am 23.12. ab, und ohne `gh` lassen sich keine
Läufe und PRs prüfen. Die Erneuerung lief erstmals mit den neuen Skripten,
das ist der letzte unbelegte Teil von Runde 5. Bausteine:
- `staging-edge-cert` bei Healthchecks ablesen
- Journal von `identity-service-edge-cert.service` seit 23.12. 00:00 UTC
- neues Token nach dem bisherigen Verfahren

## 2. Alte Pakete unter dem alten Namensraum löschen

Warum: Erst damit endet die Verbindung zum frei gewordenen Namen. Zuerst als
Konzept: ein Weg ohne URLs mit dem alten Namen, der Beleg vorher (welche
Pakete existieren) und nachher (anonym und als Ownerin). Löschen ist nicht
umkehrbar und nur mit ausdrücklicher Freigabe erlaubt.

## 3. Zweiter Alarmkanal

Warum: Der Vorfall dauerte 12 Tage, weil die Mails ungelesen blieben. Als
Konzept mit Optionen: Filter im Postfach, zweite Integration bei
Healthchecks, Push aufs Telefon. Kein Secret im Repository.

## 4. DORA-Ereignisse (Schritt 6) und DAST (Schritt 7)

Warum: letzte Teile von Phase 4. Der Auslöser für DAST ist erreicht: Staging
ist stabil und wird automatisch ausgerollt. Vorher die Entscheidungen zu DORA
und DAST suchen.

## 5. ADRs

Warum: E-5-170 bis E-5-214 stehen nur in den Berichten 21 bis 35.
- Nachtrag ADR-017
- ADR zu DNS/TLS
- ADR zur Umbenennung (E-5-213)

## 6. Kurze Punkte der Ownerin

- CLAUDE.md und `.claude/rules/lieferkette-und-ci.md`: 7 statt 5 Pflicht-Checks
- Beschreibung der Firewall-Policy aktualisieren
- ADR-015 bis ADR-017 auf „Akzeptiert“
- gemergte lokale Branches löschen

## 7. Kandidaten (nur als Konzept)

- Selbstheilung im Deploy bei `noop` mit rotem Health
- `ignore` für Hauptversionen des SDK in `dependabot.yml`
- statischer Test für `STAGING_LEGO_RUN_ARGS`

## 8. Danach: Phase 5

Erst wenn Phase 4 abgeschlossen ist (E-5-16). Erster Use Case
Benutzerregistrierung, davor STRIDE nach CLAUDE.md Abschnitt 9, test-first,
Testcontainers.

## 9. Zurückgestellt, nicht aufgehoben

Wie in Bericht 34, Roadmap 9:
- E-5-128, E-5-129
- Aufbewahrungsregel für GHCR
- Firewall-Konfiguration ins Repository
- DNS über UDP
- `curl`-Weg für Installationen
- Unit-Dateien in der CI prüfen
- Vor Production: NTS, IPv6, HSTS 1 Jahr, engere Port-Freigabe, CA-Wechsel
  vor dem 28.10.2027

Der zweite Warnkanal ist von hier nach Punkt 3 vorgezogen.

## 10. Vor oder in der Sitzung zu verstehen (vor Code)

Lehrstoff: [Lehrstoff: Betrieb, Vorfall und Umzug von Staging](https://claude.ai/artifact/SKKxYcerT2tn2e94bp5uXT)

- **Markierung „von Hand gestoppt“:** Docker merkt sich je Container, ob er
  absichtlich gestoppt wurde, und `unless-stopped` respektiert das. Jedes
  Signal über `docker kill` setzt diese Markierung, auch ein harmloses HUP.
- **Namen und IDs:** Nach einer Umbenennung sind Namen frei und können
  übernommen werden. Prüfungen, die an IDs hängen, bleiben sicher. Prüfungen,
  die an Namen hängen, müssen vollständig nachgezogen werden.
- **Zeitbudget:** Eine Grenze pro Aufruf schützt vor Hängern. Das Budget
  schützt den kritischen Abschnitt. Geprüft wird es vor dem Punkt ohne
  Wiederkehr.
- **DAST:** prüft die laufende Anwendung von außen wie ein Angreifer, im
  Gegensatz zu SAST, das den Code liest. Es braucht eine stabile Umgebung und
  ein klares Ziel, damit Funde reproduzierbar sind.

## 11. Optionale Vorbereitung

- Bei Healthchecks die Integrationen ansehen (Push, Messenger) und überlegen,
  welcher zweite Kanal zuverlässig gelesen würde.
- Die Paketliste des Kontos auf GitHub öffnen und prüfen, ob die alten Pakete
  dort ohne den alten Namen in der URL erreichbar sind.
