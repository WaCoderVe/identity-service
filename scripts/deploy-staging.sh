#!/usr/bin/env bash
# =============================================================================
# Server: Pull-Deploy auf Staging (ADR-017, PR 4d-3a). Rollt die geprueften
# Images der Staging-Freigabe aus, prueft die Health ueber nginx und stellt
# erst danach current und den Zustand um.
#
# Aufruf:  bash deploy-staging.sh STATE_DIR SWITCH_FILE INSTALL_NGINX_DOCKERFILE
#          STATE_DIR                 StateDirectory der Unit; enthaelt state,
#                                    current (Link) und releases/
#          SWITCH_FILE               Erst-Schalter, root-eigen unter
#                                    /etc/identity-service/ (E-5-147)
#          INSTALL_NGINX_DOCKERFILE  root-eigene Kopie aus der Installation;
#                                    nur ohne Zustand benutzt (E-5-177)
#
# Umgebung (setzt die Unit; keine davon ist ein Secret):
#   RUNTIME_DIRECTORY         Ordner nur fuer diesen Lauf (DOCKER_CONFIG)
#   CREDENTIALS_DIRECTORY     von LoadCredential: ghcr-token, ping-url
#   GHCR_USERNAME             Maschinenkonto fuer die Registry (ADR-004)
#   STAGING_SERVER_NAME_FILE  Datei "server_name <name>;" (E-5-82)
#   STAGING_CA_DIR            interne CA
#   STAGING_API_CERT_DIR      Zertifikat und Schluessel der API
# Die drei STAGING_* liest Compose direkt (compose.staging.yaml). Die
# erwarteten Werte der Pruefungen kommen nie aus der Umgebung (E-5-122),
# sondern aus lib/.
#
# Ablauf:
#   0. Parameter, Umgebung, Ping-URL; flock auf STATE_DIR/.deploy.lock.
#   1. Docker rootless (E-5-112), erst dann das Token: aus dem Credential,
#      Zeilenende entfernen, Form pruefen;
#      docker login --password-stdin in DOCKER_CONFIG unter
#      RUNTIME_DIRECTORY (E-5-174).
#   2. Vier Pakete anonym nicht lesbar (E-5-115, E-5-171).
#   3. fetch-release.sh: Freigabe, Downgrade-Regel, Dateien (PR 4c).
#      NGINX_DOCKERFILE aus current/, ohne Zustand aus der Installation
#      (E-5-177). Bei noop: nur Health pruefen und enden.
#   4. Pruef-Gate der drei Images (ADR-015).
#   5. Pull per Digest und Abgleich der RepoDigests.
#   5a. Zeitbudget: Reserve fuer den Rest noch da? Sonst Exit 14, nichts
#      veraendert (E-5-212).
#   5b. Nur bei first: Erst-Zertifikat. Das Projekt muss leer sein (kein
#      Container, auch kein gestoppter); lego holt "edge" im Standalone-Modus
#      auf Port 80, weil nginx ohne Zertifikat nicht startet. lego run holt
#      nur, wenn kein Zertifikat unter dem Namen liegt, sonst erneuert es
#      nur bei Faelligkeit. Danach wird der Einmal-Container immer entfernt
#      und das Projekt erneut als leer geprueft.
#   6. PUNKT OHNE WIEDERKEHR: docker compose up mit dem neuen Release.
#   7. Health ueber nginx. Rot: Rueckweg mit altem current und alten
#      Digests (E-5-175); Zustand und current bleiben alt.
#   8. Gruen: Ereignis deployed (E-5-215), dann erst current, dann Zustand
#      atomar umstellen (mv -T). Diese
#      Reihenfolge, weil ein Absturz dazwischen dann nur zu einem erneuten
#      Deploy desselben Commits fuehrt, nie zu einem falschen noop.
#   9. Uebrige Ereignisse in STATE_DIR/events.jsonl (E-5-215); ein Fehler
#      dabei aendert den Exit-Code nie. Danach Ping an den Totmannschalter
#      bei jedem Ausgang (trap EXIT): Exit 0 auf ok, sonst /fail mit dem
#      Exit-Code. Ausnahme: Sperre belegt.
#
# Exit-Codes (0 bis 8, 12, 13 und 14: am laufenden Stand hat sich nichts
# geaendert; bei 13 kann lego Konto oder Zertifikat in seine Volumes
# geschrieben haben):
#   0   ausgerollt, noop mit gesunder Health oder Sperre belegt
#   2   Voraussetzung, Parameter, Umgebung oder Token; bei first auch:
#       Projekt nicht leer oder docker ps gescheitert
#   3   Nachweis oder Freigabe ungueltig (fetch-release.sh oder Pruef-Gate)
#   4   eine Gegenprobe wurde akzeptiert
#   5   eine Gegenprobe scheiterte am falschen Grund
#   6   ALARM: Downgrade-Regel lehnt ab
#   7   ein Paket ist anonym lesbar oder die Pruefung konnte nicht laufen
#   8   Pull oder Digest-Abgleich gescheitert
#   9   neuer Stand ungesund; Rueckweg erfolgreich, alter Stand laeuft
#   10  KRITISCH: Rueckweg gescheitert oder nicht moeglich
#   11  neuer Stand gesund, aber current oder Zustand nicht geschrieben
#   12  noop, aber der laufende Stand ist ungesund (nichts neu gestartet)
#   13  first: Erst-Zertifikat nicht erhalten oder Einmal-Container nicht
#       entfernt (nichts gestartet)
#   14  Zeitbudget vor dem Umschalten erschoepft (E-5-212): nichts
#       veraendert, der naechste Lauf versucht es erneut
#   129, 130, 143  Abbruch durch HUP, INT oder TERM (Neustart des Servers,
#       systemctl stop, TimeoutStartSec). Je nach Zeitpunkt kann der Stand
#       halb umgeschaltet sein; der naechste Lauf rollt ihn erneut aus
#
# Installation (E-5-117): root-eigen unter /usr/local/lib/identity-service/
# zusammen mit fetch-release.sh, verify-release.sh,
# verify-attestations-server.sh, verify-package-private.sh und lib/. Nie aus
# dem Release-Ordner ausfuehren.
# =============================================================================
set -euo pipefail

fail_reason=""
fail() {
  fail_reason="$2"
  echo "FEHLER (Exit $1): $2" >&2
  exit "$1"
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for f in fetch-release.sh verify-attestations-server.sh verify-package-private.sh \
  lib/release-rules.sh lib/release-state.sh lib/registry-only.sh lib/staging-runtime.sh \
  lib/deploy-events.sh; do
  [ -r "${script_dir}/${f}" ] || fail 2 "Datei nicht gefunden: ${script_dir}/${f}"
done
# shellcheck source=lib/release-rules.sh
. "${script_dir}/lib/release-rules.sh"
# shellcheck source=lib/release-state.sh
. "${script_dir}/lib/release-state.sh"
# shellcheck source=lib/registry-only.sh
. "${script_dir}/lib/registry-only.sh"
# Projektname, Rootless-Pruefung, Container-Suche, Health, current, Referenzen
# aus der Freigabe und Ping (gemeinsam mit restart-api.sh).
# shellcheck source=lib/staging-runtime.sh
. "${script_dir}/lib/staging-runtime.sh"
# Ereignisprotokoll fuer DORA (E-5-215).
# shellcheck source=lib/deploy-events.sh
. "${script_dir}/lib/deploy-events.sh"

readonly API_NAME="${REGISTRY_PREFIX}/identity-service"
readonly NGINX_NAME="${REGISTRY_PREFIX}/identity-service-nginx"
readonly LEGO_NAME="${REGISTRY_PREFIX}/identity-service-lego"

# Zeitbudget (E-5-212, praezisiert E-5-189). systemd bricht den Lauf nach
# TimeoutStartSec ab, egal wo; mitten im Umschalten oder im Rueckweg bliebe
# ein halber Zustand ohne Meldung. Die Summe aller Einzelgrenzen liegt im
# schlechtesten Fall ueber dieser Grenze (Sitzung 35: rund 49 min ohne,
# rund 62 min mit den Grenzen fuer gh). Deshalb gilt nicht "die Summe muss
# passen", sondern: Vor dem ersten Schritt, der etwas veraendert (lego bei
# first, sonst compose up), muss die Reserve fuer den Rest noch da sein.
# Sonst Exit 14, nichts geaendert; der naechste Timer-Lauf versucht es neu.
# Neue Pruefschritte davor brauchen so keine neue Rechnung.
#
# DEPLOY_TIMEOUT_SECONDS = TimeoutStartSec in identity-service-deploy.service
# (45 min; ein Test vergleicht beide).
# SWITCH_RESERVE_SECONDS: laengster Rest ab der Pruefung, Grenzen aus
# diesem Skript und lib/staging-runtime.sh:
#   deploy: compose up 310 + Health 115 + Rueckweg compose up 310 +
#           Health 115 + Ping 40 = 890 s
#   first:  docker ps 3 x 30 + lego 310 + docker rm 60 + compose up 310 +
#           Health 115 + Ping 40 = 925 s
#   (compose up und lego: 300 s plus 10 s bis KILL)
#   dazu Puffer fuer current, Zustand und Aufraeumen: 960 s.
readonly DEPLOY_TIMEOUT_SECONDS=2700
readonly SWITCH_RESERVE_SECONDS=960

# Uhr fuer das Zeitbudget: Sekunden seit dem Start des Systems aus
# /proc/uptime (CLOCK_BOOTTIME). Sie springt nicht, wenn NTP die Uhrzeit
# stellt; "date +%s" koennte nach einem Neustart vor dem ersten Abgleich
# zurueckspringen und die Pruefung faelschlich bestehen lassen.
# DEPLOY_UPTIME_FILE ersetzt die Datei nur in den Tests.
readonly UPTIME_FILE="${DEPLOY_UPTIME_FILE:-/proc/uptime}"
uptime_seconds() {
  local up rest
  read -r up rest <"${UPTIME_FILE}" 2>/dev/null || return 1
  up="${up%%.*}"
  [[ "${up}" =~ ^[0-9]+$ ]] || return 1
  printf '%s' "${up}"
}

# --- Ausgang: Aufraeumen und Ping ---------------------------------------------
# Ping-URL und Ping aus lib/staging-runtime.sh (eine Quelle fuer alle Units).
skip_ping="no"
work=""
docker_config=""
# Fuer das Ereignisprotokoll; decision bleibt leer, bis die Freigabe geprueft
# ist (vorher gibt es kein Ereignis).
state_dir=""
decision=""
new_run=""
new_commit=""
current_commit=""
# record_event EXITCODE: nur eine Messung. Scheitert sie, bleibt der
# Exit-Code des Laufs, wie er ist.
record_event() {
  deploy_events_record "${state_dir}" "$1" "${decision}" "${new_run}" "${new_commit}" "${current_commit}" \
    || echo "WARNUNG: Ereignis nicht protokolliert (Grund oben)." >&2
}
on_exit() {
  local rc=$?
  set +e
  if [ -n "${docker_config}" ]; then rm -rf -- "${docker_config}"; fi
  if [ -n "${work}" ]; then rm -rf -- "${work}"; fi
  if [ "${skip_ping}" = "yes" ]; then exit "${rc}"; fi
  record_event "${rc}"
  local body="deploy-staging exit ${rc}"
  if [ "${rc}" -ne 0 ] && [ -n "${fail_reason}" ]; then body="${body}: ${fail_reason}"; fi
  staging_ping "${rc}" "${body}"
  exit "${rc}"
}
trap on_exit EXIT
# Ohne eigene Traps saehe on_exit bei einem Signal den Status des letzten
# fertigen Befehls, oft 0: Ein Abbruch meldete Erfolg an Protokoll und
# Totmannschalter (fail open).
trap 'fail 129 "Abbruch durch Signal HUP."' HUP
trap 'fail 130 "Abbruch durch Signal INT."' INT
trap 'fail 143 "Abbruch durch Signal TERM."' TERM

# --- 0. Voraussetzungen --------------------------------------------------------
echo "== Voraussetzungen"
# Startzeit fuer das Zeitbudget (E-5-212), so frueh wie moeglich; geprueft
# wird sie nach der Liste der Werkzeuge.
deploy_started="$(uptime_seconds)" || deploy_started=""
# Ping-URL zuerst: Ab hier meldet jeder Ausgang sein Ergebnis.
staging_read_ping_url

[ "$#" -eq 3 ] || fail 2 "Erwartet: STATE_DIR SWITCH_FILE INSTALL_NGINX_DOCKERFILE (erhalten: $# Parameter)."
state_dir="$1"
switch_file="$2"
install_dockerfile="$3"
for p in "${state_dir}" "${switch_file}" "${install_dockerfile}"; do
  case "${p}" in
    /*) ;;
    *) fail 2 "Pfad muss absolut sein: '${p}'" ;;
  esac
done
[ "$(id -u)" != "0" ] || fail 2 "Darf nicht als root laufen."
for c in docker curl flock timeout readlink sleep; do
  command -v "${c}" >/dev/null 2>&1 || fail 2 "${c} wurde nicht gefunden."
done
[[ "${deploy_started}" =~ ^[0-9]+$ ]] || fail 2 "Startzeit nicht lesbar (${UPTIME_FILE})."

[ ! -L "${state_dir}" ] && [ -d "${state_dir}" ] || fail 2 "STATE_DIR fehlt oder ist ein Link: ${state_dir}"
[ -n "${CREDENTIALS_DIRECTORY:-}" ] && [ -d "${CREDENTIALS_DIRECTORY}" ] \
  || fail 2 "CREDENTIALS_DIRECTORY fehlt (LoadCredential der Unit)."
[ -n "${RUNTIME_DIRECTORY:-}" ] && [ -d "${RUNTIME_DIRECTORY}" ] && [ ! -L "${RUNTIME_DIRECTORY}" ] \
  || fail 2 "RUNTIME_DIRECTORY fehlt (RuntimeDirectory der Unit)."
[[ "${GHCR_USERNAME:-}" =~ ^[A-Za-z0-9](-?[A-Za-z0-9]){0,38}$ ]] \
  || fail 2 "GHCR_USERNAME fehlt oder ist kein GitHub-Benutzername."
for v in STAGING_SERVER_NAME_FILE STAGING_CA_DIR STAGING_API_CERT_DIR; do
  [[ "${!v:-}" =~ ^/[A-Za-z0-9._/-]+$ ]] || fail 2 "${v} fehlt oder ist kein absoluter Pfad."
done
[ -f "${STAGING_SERVER_NAME_FILE}" ] || fail 2 "STAGING_SERVER_NAME_FILE fehlt: ${STAGING_SERVER_NAME_FILE}"
[ -d "${STAGING_CA_DIR}" ] || fail 2 "STAGING_CA_DIR fehlt: ${STAGING_CA_DIR}"
[ -d "${STAGING_API_CERT_DIR}" ] || fail 2 "STAGING_API_CERT_DIR fehlt: ${STAGING_API_CERT_DIR}"
export STAGING_SERVER_NAME_FILE STAGING_CA_DIR STAGING_API_CERT_DIR

# Servername fuer die Health-Pruefung: genau eine Zeile, wie nginx sie liest.
staging_read_server_name "${STAGING_SERVER_NAME_FILE}" \
  || fail 2 "Servername nicht lesbar (Grund oben)."

# Sperre im STATE_DIR, nicht im RuntimeDirectory: Ein Lauf von Hand hat ein
# anderes RuntimeDirectory, aber denselben Zustand.
exec 9>"${state_dir}/.deploy.lock" || fail 2 "Sperrdatei nicht anlegbar: ${state_dir}/.deploy.lock"
if ! flock -n 9; then
  echo "Sperre belegt (Deploy oder API-Neustart); dieser Lauf endet ohne Aenderung."
  skip_ping="yes"
  exit 0
fi
echo "Sperre erhalten"

state_file="${state_dir}/state"
releases_dir="${state_dir}/releases"
current_link="${state_dir}/current"
[ ! -L "${releases_dir}" ] && [ -d "${releases_dir}" ] || fail 2 "Releases-Ordner fehlt oder ist ein Link: ${releases_dir}"

# current muss relativ auf releases/<commit> zeigen; alles andere ist kein
# current von uns.
current_commit=""
read_current() {
  current_commit=""
  staging_read_current "${state_dir}" || return 1
  current_commit="${STAGING_CURRENT_COMMIT}"
}

# NGINX_DOCKERFILE nach E-5-177. Ein vorhandener Zustand ohne gueltiges
# current ist ein Widerspruch: abbrechen statt raten.
if [ -e "${state_file}" ] || [ -L "${state_file}" ]; then
  read_current || fail 2 "Zustand vorhanden, aber current fehlt oder ist ungueltig: ${current_link}"
  nginx_dockerfile="${releases_dir}/${current_commit}/docker/nginx/Dockerfile"
  echo "current: ${current_commit}"
else
  nginx_dockerfile="${install_dockerfile}"
  read_current || true
  echo "kein Zustand; Dockerfile fuer die Gegenprobe aus der Installation"
fi
[ -f "${nginx_dockerfile}" ] && [ ! -L "${nginx_dockerfile}" ] \
  || fail 2 "Dockerfile fuer die Gegenprobe fehlt oder ist ein Link: ${nginx_dockerfile}"

work="$(mktemp -d)"

# --- 1. Anmeldung an der Registry ----------------------------------------------
echo "== Anmeldung"
# Erst pruefen, wem das Token gleich gegeben wird (E-5-112): docker login
# reicht es an den Daemon hinter DOCKER_HOST weiter. Nur der rootless Daemon
# von deploy darf es bekommen. fetch-release.sh prueft spaeter noch einmal.
staging_require_rootless || fail 2 "Docker-Pruefung gescheitert (Grund oben)."
token_file="${CREDENTIALS_DIRECTORY}/ghcr-token"
[ -r "${token_file}" ] || fail 2 "Credential ghcr-token nicht lesbar."
# $(...) entfernt abschliessende LF; ein CR (Datei aus Windows) einzeln.
token="$(cat -- "${token_file}")"
token="${token%$'\r'}"
# Form des klassischen Tokens (E-5-168). Der Wert wird nie ausgegeben.
if ! [[ "${token}" =~ ^ghp_[A-Za-z0-9]{36}$ ]]; then
  token=""
  fail 2 "Credential ghcr-token hat nicht die Form eines klassischen Tokens (Wert nicht ausgegeben)."
fi
docker_config="${RUNTIME_DIRECTORY}/docker"
rm -rf -- "${docker_config}"
(umask 077 && mkdir -- "${docker_config}")
export DOCKER_CONFIG="${docker_config}"
# printf ist eingebaut: Das Token steht in keiner Kommandozeile.
if ! printf '%s' "${token}" | timeout 60 docker login --username "${GHCR_USERNAME}" --password-stdin ghcr.io >/dev/null; then
  token=""
  fail 2 "docker login an ghcr.io gescheitert."
fi
token=""
echo "angemeldet (DOCKER_CONFIG im RuntimeDirectory)"

# --- 2. Sichtbarkeit -------------------------------------------------------------
echo "== Sichtbarkeit"
for pkg in "${API_NAME}" "${NGINX_NAME}" "${LEGO_NAME}" "${RELEASE_IMAGE_NAME}"; do
  # Anonym: verify-package-private.sh sendet keine Anmeldung.
  bash "${script_dir}/verify-package-private.sh" "${pkg}" "${PUBLIC_COUNTER_PACKAGE}" \
    || fail 7 "Sichtbarkeit nicht belegt: ${pkg}"
done

# --- 3. Freigabe -----------------------------------------------------------------
echo "== Freigabe"
fetch_code=0
bash "${script_dir}/fetch-release.sh" "${state_file}" "${switch_file}" "${releases_dir}" "${nginx_dockerfile}" \
  >"${work}/fetch.out" || fetch_code=$?
cat "${work}/fetch.out"
case "${fetch_code}" in
  0) ;;
  2 | 3 | 4 | 5 | 6) fail "${fetch_code}" "fetch-release.sh Exit ${fetch_code}." ;;
  *) fail 3 "fetch-release.sh endete unerwartet mit Exit ${fetch_code}." ;;
esac

# Genau neun Ergebniszeilen, alle am Ende, feste Reihenfolge.
total="$(grep -c "^release"$'\t' "${work}/fetch.out" || true)"
[ "${total}" = "9" ] || fail 3 "Erwartet genau neun Ergebniszeilen, gefunden ${total:-0}."
keys=()
values=()
while IFS=$'\t' read -r tag key value; do
  [ "${tag}" = "release" ] || fail 3 "Ergebniszeilen stehen nicht am Ende der Ausgabe."
  keys+=("${key}")
  values+=("${value}")
done < <(tail -n 9 "${work}/fetch.out")
[ "${keys[*]}" = "decision dir run attempt commit subject api nginx lego" ] \
  || fail 3 "Ergebnis unvollstaendig oder in unerwarteter Reihenfolge: ${keys[*]}"
decision="${values[0]}"
new_dir="${values[1]}"
new_run="${values[2]}"
new_commit="${values[4]}"
new_bundle="${values[5]}"
new_api="${values[6]}"
new_nginx="${values[7]}"
new_lego="${values[8]}"
release_state_valid_run "${new_run}" || fail 3 "Run-ID ungueltig: '${new_run}'"
release_state_valid_commit "${new_commit}" || fail 3 "Commit ungueltig: '${new_commit}'"
release_state_valid_bundle "${new_bundle}" || fail 3 "Bundle-Digest ungueltig: '${new_bundle}'"
valid_ref() { staging_valid_ref "$@"; }
valid_ref "${API_NAME}" "${new_api}" || fail 3 "API-Referenz ungueltig: '${new_api}'"
valid_ref "${NGINX_NAME}" "${new_nginx}" || fail 3 "nginx-Referenz ungueltig: '${new_nginx}'"
valid_ref "${LEGO_NAME}" "${new_lego}" || fail 3 "lego-Referenz ungueltig: '${new_lego}'"

# --- Health ----------------------------------------------------------------------
# staging_health aus lib/staging-runtime.sh (gemeinsam mit restart-api.sh).
health() { staging_health; }

case "${decision}" in
  noop)
    [ "${new_dir}" = "-" ] || fail 3 "noop mit Release-Ordner: '${new_dir}'"
    echo "== Health (noop)"
    health || fail 12 "Freigabe ist ausgerollt, aber der laufende Stand ist ungesund."
    echo "Nichts zu tun; Stand gesund."
    exit 0
    ;;
  deploy | first) ;;
  *) fail 3 "Unbekannte Entscheidung: '${decision}'" ;;
esac
[ "${new_dir}" = "${releases_dir}/${new_commit}" ] \
  || fail 3 "Release-Ordner passt nicht zum Commit: '${new_dir}'"
[ -d "${new_dir}" ] && [ ! -L "${new_dir}" ] || fail 3 "Release-Ordner fehlt: ${new_dir}"

# --- 4. Pruef-Gate der Images ----------------------------------------------------
echo "== Pruef-Gate"
for ref in "${new_api}" "${new_nginx}" "${new_lego}"; do
  attest_code=0
  bash "${script_dir}/verify-attestations-server.sh" "${ref}" "${nginx_dockerfile}" || attest_code=$?
  case "${attest_code}" in
    0) ;;
    2 | 3 | 4 | 5) fail "${attest_code}" "Pruef-Gate abgelehnt: ${ref}" ;;
    *) fail 3 "verify-attestations-server.sh endete unerwartet mit Exit ${attest_code}: ${ref}" ;;
  esac
done

# --- 5. Pull per Digest ----------------------------------------------------------
echo "== Pull"
for ref in "${new_api}" "${new_nginx}" "${new_lego}"; do
  timeout 300 docker pull --quiet "${ref}" >/dev/null || fail 8 "Pull gescheitert: ${ref}"
  digests="$(timeout 30 docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "${ref}")" \
    || fail 8 "Image nach dem Pull nicht lesbar: ${ref}"
  grep -Fxq -- "${ref}" <<<"${digests}" || fail 8 "Digest nach dem Pull weicht ab: ${ref}"
  echo "ok ${ref}"
done

# --- 5a. Zeitbudget vor dem Umschalten (E-5-212) --------------------------------
# Letzter Punkt, an dem noch nichts veraendert ist: Bis hier wurden nur
# geprueft und Images geholt.
echo "== Zeitbudget"
now="$(uptime_seconds)" || now=""
[[ "${now}" =~ ^[0-9]+$ ]] || fail 2 "Uhrzeit nicht lesbar (${UPTIME_FILE})."
elapsed=$((now - deploy_started))
# Eine monotone Uhr laeuft nie rueckwaerts; tut sie es doch, ist die Messung
# unbrauchbar (fail closed).
[ "${elapsed}" -ge 0 ] || fail 2 "Uhr lief rueckwaerts (${elapsed} s); Zeitbudget nicht pruefbar."
if [ $((elapsed + SWITCH_RESERVE_SECONDS)) -gt "${DEPLOY_TIMEOUT_SECONDS}" ]; then
  fail 14 "Zeitbudget vor dem Umschalten erschoepft: ${elapsed} s verstrichen, Reserve ${SWITCH_RESERVE_SECONDS} s, Grenze ${DEPLOY_TIMEOUT_SECONDS} s. Nichts geaendert; der naechste Lauf versucht es erneut."
fi
echo "verstrichen ${elapsed} s, Reserve ${SWITCH_RESERVE_SECONDS} s, Grenze ${DEPLOY_TIMEOUT_SECONDS} s"

# --- 5b. Erst-Zertifikat (nur first) ---------------------------------------------
# Henne-Ei: nginx startet nicht ohne edge.crt, HTTP-01 ueber den Webroot
# braucht aber nginx. Deshalb beantwortet lego die Pruefung beim ersten Mal
# selbst (Standalone). Hier statt in einem eigenen Skript, damit Token,
# Pruef-Gate und Pull nur an einer Stelle stehen; das lego-Image ist ab hier
# geprueft und per Digest lokal.
#
# Leeres Projekt als Vorbedingung, sonst Exit 2: Ein laufender oder
# gestoppter Container (etwa nach Exit 10 oder 11) koennte Port 80 halten;
# ob er weg darf, entscheidet ein Mensch, nicht dieses Skript.
#
# lego laeuft als UID 101 ohne Capabilities und darf deshalb Port 80 im
# Container nicht belegen: Es hoert auf 8080, Compose veroeffentlicht 80,
# nur auf IPv4 wie nginx (E-5-73; ohne Host-IP bindet Docker auch [::]).
# Kein --server: direkt gegen die Produktion von Let's Encrypt, ohne
# Probelauf (Sitzung 34): Ein Staging-Zertifikat bestuende die Health
# nicht, ein Fehlschlag kostet laut Rate-Limits hoechstens eine Stunde.
# Keine E-Mail (E-5-66: keine oeffentliche Adresse), Schluesseltyp Standard
# (EC256), Name "edge" (E-5-82), Domain aus lib/staging-runtime.sh. Der
# gemeinsame Anfang des Aufrufs, auch --no-random-sleep, steht in
# STAGING_LEGO_RUN_ARGS (E-5-210): Liegt im Volume schon ein faelliges
# Zertifikat, nimmt lego den Weg der Erneuerung und schliefe sonst bis zu
# 8 Minuten.
#
# Zeitbudget: Dieser Abschnitt liegt nach der Pruefung 5a und ist in
# SWITCH_RESERVE_SECONDS eingerechnet (E-5-212).

require_empty_project() {
  local ids n
  ids="$(staging_container_ids)" || fail "$2" "docker ps gescheitert ($1)."
  n="$(grep -c . <<<"${ids}" || true)"
  [ "${n}" = "0" ] \
    || fail "$2" "Erst-Modus verlangt ein leeres Projekt ${STAGING_COMPOSE_PROJECT} ($1), gefunden ${n} Container. Von Hand pruefen und gegebenenfalls entfernen."
}

if [ "${decision}" = "first" ]; then
  echo "== Erst-Zertifikat"
  require_empty_project "vor lego" 2
  lego_code=0
  API_IMAGE="${new_api}" NGINX_IMAGE="${new_nginx}" LEGO_IMAGE="${new_lego}" \
    timeout --kill-after=10 300 docker compose -p "${STAGING_COMPOSE_PROJECT}" --project-directory "${new_dir}" \
    -f "${new_dir}/compose.yaml" -f "${new_dir}/compose.staging.yaml" --profile acme \
    run --rm -T --pull never --publish 0.0.0.0:80:8080 lego \
    "${STAGING_LEGO_RUN_ARGS[@]}" --http --http.address :8080 \
    --domains "${STAGING_SERVER_NAME}" || lego_code=$?
  # Immer aufraeumen, auch nach Erfolg: Ob "run --rm" nach einem Abbruch
  # durch timeout den Container entfernt, ist nicht gemessen. Entfernt
  # werden nur Einmal-Container von lego in diesem Projekt (Labels, nicht
  # Name): Vor lego war das Projekt leer, also stammen sie von diesem Lauf.
  # Ein Fehler hier ist kein Urteil; das Urteil faellt in der Pruefung danach.
  staging_remove_lego_oneoffs
  require_empty_project "nach lego" 13
  [ "${lego_code}" = "0" ] \
    || fail 13 "Erst-Zertifikat nicht erhalten (lego Exit ${lego_code}); nichts gestartet."
  echo "Erst-Zertifikat vorhanden"
fi

# --- Rueckweg vorbereiten (vor dem Punkt ohne Wiederkehr) ------------------------
# Alte Digests aus current/deploy/staging.json, Zeile fuer Zeile per Regex
# (kein jq auf dem Server). Die Datei ist byte-gleich mit dem damals
# gepruften Bundle.
old_dir=""
old_api=""
old_nginx=""
old_lego=""
read_old_ref() { staging_release_ref "$@"; }
if [ -n "${current_commit}" ] && [ "${current_commit}" != "${new_commit}" ]; then
  old_json="${releases_dir}/${current_commit}/deploy/staging.json"
  if [ -f "${old_json}" ] && [ ! -L "${old_json}" ] \
    && old_api="$(read_old_ref api "${API_NAME}" "${old_json}")" \
    && old_nginx="$(read_old_ref nginx "${NGINX_NAME}" "${old_json}")" \
    && old_lego="$(read_old_ref lego "${LEGO_NAME}" "${old_json}")"; then
    old_dir="${releases_dir}/${current_commit}"
    echo "Rueckweg: ${current_commit}"
  else
    echo "WARNUNG: alte Freigabe in current nicht lesbar; kein Rueckweg moeglich." >&2
  fi
else
  echo "Kein Rueckweg (kein anderes current)."
fi

compose_up() {
  local dir="$1"
  API_IMAGE="$2" NGINX_IMAGE="$3" LEGO_IMAGE="$4" \
    timeout --kill-after=10 300 docker compose -p "${STAGING_COMPOSE_PROJECT}" --project-directory "${dir}" \
    -f "${dir}/compose.yaml" -f "${dir}/compose.staging.yaml" \
    up -d --no-build --pull never --remove-orphans
}

rollback() {
  echo "== Rueckweg" >&2
  [ -n "${old_dir}" ] || fail 10 "KRITISCH: $1; kein Rueckweg moeglich."
  compose_up "${old_dir}" "${old_api}" "${old_nginx}" "${old_lego}" \
    || fail 10 "KRITISCH: $1; Rueckweg (compose up) gescheitert."
  health || fail 10 "KRITISCH: $1; Rueckweg ungesund."
  fail 9 "$1; Rueckweg auf ${current_commit} erfolgreich, Zustand unveraendert."
}

# --- 6. Punkt ohne Wiederkehr ----------------------------------------------------
echo "== compose up ${new_commit}"
compose_up "${new_dir}" "${new_api}" "${new_nginx}" "${new_lego}" \
  || rollback "compose up fuer ${new_commit} gescheitert"

# --- 7. Health -------------------------------------------------------------------
echo "== Health"
health || rollback "Health fuer ${new_commit} rot"

# --- 8. current und Zustand ------------------------------------------------------
echo "== current und Zustand"
# Das Ereignis zuerst: Ab hier laeuft der neue Stand gesund. Bricht der Lauf
# danach ab, wiederholt ihn der naechste, und die Regel "nur Wechsel"
# verhindert eine zweite Zeile. Nach dem Zustand geschrieben, ginge das
# Ereignis bei einem Absturz dazwischen fuer immer verloren (naechster Lauf:
# noop). on_exit versucht es noch einmal, falls das Schreiben hier scheitert.
record_event 0
tmp_link="${state_dir}/.current.$$.${RANDOM}"
ln -s "releases/${new_commit}" "${tmp_link}" \
  || fail 11 "Neuer Stand gesund, temporaerer Link nicht anlegbar."
if ! mv -T -- "${tmp_link}" "${current_link}"; then
  rm -f -- "${tmp_link}"
  fail 11 "Neuer Stand gesund, current nicht umgestellt (Zustand bleibt alt)."
fi
tmp_state="$(mktemp "${state_dir}/.state.XXXXXX")" \
  || fail 11 "Neuer Stand gesund, current umgestellt, Zustand nicht schreibbar."
if ! release_state_render "${new_run}" "${new_commit}" "${new_bundle}" >"${tmp_state}" \
  || ! chmod 0644 -- "${tmp_state}" || ! mv -T -- "${tmp_state}" "${state_file}"; then
  rm -f -- "${tmp_state}"
  fail 11 "Neuer Stand gesund, current umgestellt, Zustand nicht geschrieben."
fi
echo "Ausgerollt: run ${new_run}, commit ${new_commit}, bundle ${new_bundle}"
if [ "${decision}" = "first" ]; then
  echo "HINWEIS: erster Deploy. Den Erst-Schalter jetzt von Hand loeschen: ${switch_file}"
fi
exit 0
