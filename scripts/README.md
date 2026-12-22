# Skripte: Wo finde ich was?

Die Ordner beantworten eine Frage: **Wo läuft das Skript?** (ADR-018)

| Ordner | Läuft | Ich suche … |
|---|---|---|
| `server/` | auf dem Staging-Server | Deploy, Zertifikate, Neustart |
| `server/lib/` | wird von anderen Skripten geladen | gemeinsame Regeln und Werte |
| `server/systemd/` | auf dem Server, durch systemd | Zeitpläne und Dienste |
| `ci/` | in GitHub Actions | Bauen, Scannen, Hochladen, Prüfen |
| `local/` | auf dem eigenen Rechner | Entwicklungs-Zertifikate, Kennzahlen |
| `tests/` | in der CI, auch lokal | Prüfungen der anderen Skripte |

Aufruf, Parameter und Exit-Codes stehen im Kopf jedes Skripts.

## `server/`

Die meisten Skripte und `lib/` liegen am Server mit derselben Aufteilung unter
`/usr/local/lib/identity-service/`. Ausnahmen: Die beiden Skripte zur internen
CA liegen in `/usr/local/sbin`, die Units in `/etc/systemd/system`. Den
genauen Ort nennen Skriptkopf und Unit. Ein Merge installiert hier **nichts**:
Neue Fassungen kommen von Hand auf den Server.

| Skript | Zweck | Aufgerufen von |
|---|---|---|
| `server/deploy-staging.sh` | Pull-Deploy: prüfen, umschalten, Rückweg | Deploy-Timer |
| `server/fetch-release.sh` | Freigabe prüfen, Downgrade ablehnen, Dateien holen | `deploy-staging.sh` |
| `server/verify-release.sh` | Nachweis der Freigabe prüfen | `fetch-release.sh`, **auch CI** |
| `server/verify-attestations-server.sh` | Herkunft der Images prüfen | `deploy-staging.sh`, **auch CI** |
| `server/verify-package-private.sh` | Paket darf anonym nicht lesbar sein | `deploy-staging.sh`, **auch CI** |
| `server/restart-api.sh` | API neu starten und Health prüfen | Neustart-Dienst |
| `server/renew-api-certificate.sh` | Hülle für den täglichen Lauf, Ping | Zertifikats-Timer der API |
| `server/issue-api-certificate.sh` | Zertifikat der API ausstellen | `renew-api-certificate.sh` |
| `server/renew-edge-certificate.sh` | Zertifikat von nginx erneuern | Zertifikats-Timer von nginx |
| `server/new-internal-ca.sh` | interne CA anlegen | nur von Hand |

### `server/lib/`

Diese Dateien werden mit `source` geladen, nie direkt gestartet. Auch Skripte
in `ci/` nutzen sie: So gelten in der CI und auf dem Server dieselben Regeln.

| Datei | Inhalt |
|---|---|
| `server/lib/attestation-rules.sh` | Prüfregeln für Herkunftsnachweise |
| `server/lib/registry-only.sh` | erwartete Werte, Mindestversion von `gh` |
| `server/lib/release-rules.sh` | Format der Freigabe, Dateiliste des Bundles |
| `server/lib/release-state.sh` | Zustand und Downgrade-Regel |
| `server/lib/staging-runtime.sh` | Laufzeit-Prüfungen des Stacks |
| `server/lib/deploy-events.sh` | Ereignisprotokoll für DORA |

### `server/systemd/`

| Unit | Zweck |
|---|---|
| `server/systemd/identity-service-deploy.timer` | alle 5 Minuten: Deploy anstoßen |
| `server/systemd/identity-service-deploy.service` | Deploy ausführen |
| `server/systemd/identity-service-api-cert.timer` | täglich: Zertifikat der API |
| `server/systemd/identity-service-api-cert.service` | Zertifikat der API prüfen und erneuern |
| `server/systemd/identity-service-api-restart.service` | API neu starten |
| `server/systemd/identity-service-edge-cert.timer` | täglich: Zertifikat von nginx |
| `server/systemd/identity-service-edge-cert.service` | Zertifikat von nginx erneuern |

## `ci/`

| Skript | Zweck |
|---|---|
| `ci/verify-release-file.sh` | Format von `deploy/staging.json` prüfen |
| `ci/new-throwaway-certificates.sh` | Wegwerf-Zertifikate für einen Lauf |
| `ci/Test-Stack.ps1` | Smoke-Test des laufenden Stacks, auch lokal nutzbar |
| `ci/invoke-image-scan.sh` | Image auf Schwachstellen scannen (ADR-009) |
| `ci/push-image.sh` | Image hochladen und Digest ausgeben |
| `ci/verify-attestations.sh` | Prüf-Gate nach dem Veröffentlichen |
| `ci/build-release-bundle.sh` | Staging-Bundle bauen |

## `local/`

| Skript | Zweck |
|---|---|
| `local/New-LocalDevCertificates.ps1` | lokale CA und Zertifikate für die Entwicklung |
| `local/Measure-DoraMetrics.ps1` | DORA-Kennzahlen aus dem Ereignisprotokoll |

## `tests/`

| Test | Prüft |
|---|---|
| `tests/test-script-layout.sh` | diese Ordnung, README und tote Pfade |
| `tests/test-release-file.sh` | `verify-release-file.sh` und Gleichstand der Werte |
| `tests/test-push-image.sh` | `push-image.sh` |
| `tests/test-release-state.sh` | `release-state.sh` und `fetch-release.sh` |
| `tests/test-deploy-events.sh` | `deploy-events.sh` |
| `tests/Test-DoraMetrics.ps1` | `Measure-DoraMetrics.ps1` |
| `tests/test-attestation-rules.sh` | Zeitgrenzen in `attestation-rules.sh` |
| `tests/test-package-private.sh` | `verify-package-private.sh` |
| `tests/test-deploy-staging.sh` | `deploy-staging.sh` |
| `tests/test-restart-api.sh` | `restart-api.sh` |
| `tests/test-renew-api-certificate.sh` | `renew-api-certificate.sh` |
| `tests/test-renew-edge-certificate.sh` | `renew-edge-certificate.sh` |
| `tests/test-staging-config.sh` | zusammengeführte Compose-Konfiguration für Staging |

## Neues Skript anlegen

1. Ordner nach dem Einsatzort wählen. Läuft es auf dem Server **und** in der
   CI, gehört es nach `server/`.
2. Kopf schreiben: Zweck, Aufruf, Warum, Exit-Codes.
3. Test in `tests/` anlegen und in `ci.yml` aufrufen.
4. Hier eine Zeile ergänzen.

`tests/test-script-layout.sh` prüft Ordner, Kopf, CI-Aufruf und README in jedem
Pull Request.
