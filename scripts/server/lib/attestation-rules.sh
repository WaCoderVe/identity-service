# shellcheck shell=bash
# =============================================================================
# Pruefregeln fuer Herkunftsnachweise unserer Images (ADR-010, E-5-78,
# E-5-116). Bibliothek: wird von einem Einstieg per "source" geladen und
# fuehrt beim Laden nichts aus ausser Konstanten zu setzen.
#
# Warum eine Bibliothek: Die Regeln (welches Repository, welcher Workflow,
# welcher Branch, welcher Runner, welche Gegenproben) gelten in der CI und
# auf dem Server. Sie stehen deshalb an EINER Stelle. Der Einstieg
# entscheidet nur, wie Meldungen aussehen und welche Pruefungen er aufruft
# (Open/Closed: eine neue Umgebung ist ein neuer Einstieg, keine Aenderung
# hier).
#
# Einstiege:
#   scripts/ci/verify-attestations.sh             CI (GitHub-API und Registry)
#   scripts/server/verify-attestations-server.sh  Server (nur Registry, E-5-137)
#
# Die Bibliothek liest keine Umgebungsvariablen und wechselt kein
# Verzeichnis. Alle Werte kommen als Parameter von attest_init.
#
# Der Einstieg muss vor attest_init drei Funktionen bereitstellen:
#   attest_fail CODE MELDUNG   Abbruch mit Exit-Code CODE (kehrt nie zurueck)
#   attest_group_start TITEL   Beginn eines Abschnitts in der Ausgabe
#   attest_group_end           Ende eines Abschnitts
#
# Exit-Codes, die die Bibliothek ueber attest_fail ausloest:
#   2  Voraussetzung oder Parameter fehlt bzw. ist ungueltig
#   3  ein Nachweis fehlt, ist ungueltig oder hat abweichende Angaben
#   4  eine Gegenprobe wurde akzeptiert: das Pruef-Gate ist wertlos
#   5  eine Gegenprobe ist gescheitert, aber nicht am erwarteten Grund: Sie
#      beweist nichts (z. B. Netzfehler, Token, Ratenbegrenzung)
# =============================================================================

# Zeitgrenze je gh-Aufruf (E-5-211). gh hat keine eigene Grenze; haengt die
# GitHub-API oder die Registry, liefe sonst der Deploy bis zum Abbruch durch
# systemd (45 min) ohne Grund. Gemessen dauert ein Aufruf 3 bis 6 s (Journal
# vom 2026-12-02); 30 s sind das Fuenf- bis Zehnfache. --kill-after: Reagiert
# gh nicht auf TERM, folgt KILL. Ein Ablauf endet mit 124 bzw. 137 und gilt
# als Fehlschlag, in einer Gegenprobe nie als "abgelehnt" (E-5-114).
readonly ATTEST_GH_TIMEOUT_SECONDS=30
readonly ATTEST_GH_KILL_AFTER_SECONDS=5

readonly ATTEST_BRANCH="refs/heads/main"
readonly ATTEST_PROVENANCE="https://slsa.dev/provenance/v1"
readonly ATTEST_SBOM="https://cyclonedx.org/bom"

# Was im verifizierten Nachweis stehen muss (eine Zeile je Nachweis).
# Die beiden letzten Spalten sind die festen Kennungen von Repository und
# Besitzer (Fulcio-OIDs 1.3.6.1.4.1.57264.1.15 und .17, E-5-121). Namen
# lassen sich umbenennen und neu vergeben, Kennungen nicht. gh vergleicht
# beim Laden aus der Registry (--bundle-from-oci) nur den Namen; laut
# Hilfetext von gh 2.103.3 erkennt es dort weder Umbenennung noch
# Neuvergabe. Deshalb prueft die Bibliothek die Kennungen selbst. Fehlt ein
# Feld im Zertifikat, bleibt die Spalte leer und der Vergleich scheitert
# (fail closed). Feldnamen aus sigstore-go v1.3.0 (von gh 2.102.0 und
# 2.103.3 verwendet), Werte am 2026-11-03 an unserem Nachweis gemessen.
readonly ATTEST_FACTS='.[] | .verificationResult
  | [ .statement.predicateType,
      .signature.certificate.sourceRepositoryURI,
      .signature.certificate.sourceRepositoryRef,
      .signature.certificate.buildSignerURI,
      .signature.certificate.runnerEnvironment,
      .signature.certificate.sourceRepositoryIdentifier,
      .signature.certificate.sourceRepositoryOwnerIdentifier ]
  | @tsv'

# Prueft die Eingaben und legt die abgeleiteten Werte fest.
# $1 REPO            owner/name, z. B. WaCoderVe/identity-service
# $2 SERVER_URL      z. B. https://github.com
# $3 IMAGE_NAME      Name in der Registry ohne Tag und ohne Digest
# $4 DIGEST          sha256:... des Images
# $5 WORKFLOW        Dateiname des Workflows, der signiert haben MUSS
# $6 WRONG_WORKFLOW  Dateiname eines anderen Workflows (Gegenprobe)
# $7 REPO_ID         feste Kennung des Repositorys (Zahl)
# $8 OWNER_ID        feste Kennung des Besitzers (Zahl)
attest_init() {
  local fn
  # Fail closed: Ohne die Funktionen des Einstiegs koennte ein Fehler nicht
  # abbrechen. Ausgabe direkt, weil attest_fail ja gerade fehlen kann.
  for fn in attest_fail attest_group_start attest_group_end; do
    if ! declare -F "${fn}" >/dev/null; then
      echo "Einstieg stellt ${fn} nicht bereit." >&2
      exit 2
    fi
  done

  [ "$#" -eq 8 ] || attest_fail 2 "attest_init erwartet 8 Parameter (erhalten: $#)."
  local repo="$1" server_url="$2" image_name="$3" digest="$4"
  local workflow_file="$5" wrong_workflow_file="$6" repo_id="$7" owner_id="$8"

  [ -n "${repo}" ] || attest_fail 2 "Repository ist leer."
  [ -n "${server_url}" ] || attest_fail 2 "Server-URL ist leer."
  case "${image_name}" in
    *:* | *@*) attest_fail 2 "IMAGE_NAME '${image_name}' enthaelt Tag oder Digest." ;;
  esac
  case "${digest}" in
    sha256:*) ;;
    *) attest_fail 2 "DIGEST '${digest}' beginnt nicht mit sha256:." ;;
  esac
  [ "${#digest}" -eq 71 ] || attest_fail 2 "DIGEST hat nicht die erwartete Laenge: '${digest}'."
  [ "${workflow_file}" != "${wrong_workflow_file}" ] || attest_fail 2 "WORKFLOW und WRONG_WORKFLOW sind gleich; die Gegenprobe waere wertlos."
  # Nur Ziffern ohne fuehrende Null: Eine leere oder anders geschriebene
  # Kennung koennte sonst mit einer leeren Spalte uebereinstimmen.
  [[ "${repo_id}" =~ ^[1-9][0-9]*$ ]] || attest_fail 2 "REPO_ID '${repo_id}' ist keine Kennung."
  [[ "${owner_id}" =~ ^[1-9][0-9]*$ ]] || attest_fail 2 "OWNER_ID '${owner_id}' ist keine Kennung."

  readonly ATTEST_REPO="${repo}"
  readonly ATTEST_SUBJECT="oci://${image_name}@${digest}"
  readonly ATTEST_WORKFLOW="${repo}/.github/workflows/${workflow_file}"
  readonly ATTEST_WRONG_WORKFLOW_FILE="${wrong_workflow_file}"
  readonly ATTEST_WRONG_WORKFLOW="${repo}/.github/workflows/${wrong_workflow_file}"
  readonly ATTEST_EXPECTED_REPO="${server_url}/${repo}"
  readonly ATTEST_EXPECTED_SIGNER="${server_url}/${ATTEST_WORKFLOW}@${ATTEST_BRANCH}"
  readonly ATTEST_EXPECTED_REPO_ID="${repo_id}"
  readonly ATTEST_EXPECTED_OWNER_ID="${owner_id}"
}

# attest_gh_require
# Vor jedem Aufruf von attest_gh, und zwar ausserhalb von "$( )": Dort
# beendete attest_fail nur die Subshell. Fehlt timeout, Abbruch mit Exit 2
# statt eines Aufrufs ohne Grenze (fail closed). Braucht attest_fail des
# Einstiegs.
attest_gh_require() {
  command -v timeout >/dev/null 2>&1 || attest_fail 2 "timeout wurde nicht gefunden."
}

# attest_gh ARGUMENTE
# Jeder Aufruf von gh, der ins Netz geht, laeuft hierueber (E-5-211; ein Test
# prueft fuer scripts/, dass es keinen anderen gibt; nur "gh --version" ist
# ohne Netz und ausgenommen). Rueckgabe wie gh, bei Ablauf der
# Frist 124 (bzw. 137 nach KILL); ohne timeout 127, also nie ein Aufruf ohne
# Grenze.
attest_gh() {
  timeout --kill-after="${ATTEST_GH_KILL_AFTER_SECONDS}" "${ATTEST_GH_TIMEOUT_SECONDS}" gh "$@"
}

# attest_gh_timed_out CODE
# Rueckgabe 0, wenn CODE den Ablauf der Frist meldet: 124 von timeout, 137
# nach KILL. 137 kann auch von aussen kommen (OOM, Stopp der Unit); beides
# ist Fehlschlag, nur die Meldung unterscheidet (attest_gh_timeout_text).
attest_gh_timed_out() { [ "$1" = "124" ] || [ "$1" = "137" ]; }

# attest_gh_timeout_text CODE
attest_gh_timeout_text() {
  if [ "$1" = "124" ]; then
    printf 'Zeitgrenze von %s s ueberschritten (gh antwortet nicht)' "${ATTEST_GH_TIMEOUT_SECONDS}"
  else
    printf 'gh per KILL beendet (Zeitgrenze von %s s oder von aussen)' "${ATTEST_GH_TIMEOUT_SECONDS}"
  fi
}

# Muss bestehen UND die erwarteten Angaben enthalten.
# $1 Titel, $2 Art des Nachweises, Rest: weitere Optionen
# gh schreibt ohne Terminal bei Erfolg nichts: Deshalb gibt jede
# Verifikation aus, was im Nachweis steht, und vergleicht es mit den
# erwarteten Werten. Fehlt die Ausgabe, wird der Lauf rot (fail closed).
# Die Feldnamen der Ausgabe sind am 2026-10-08 mit gh 2.102.0 an einem
# oeffentlichen Nachweis (cli/cli) ausprobiert.
attest_verify_ok() {
  local title="$1" type="$2" out want code=0
  shift 2
  attest_group_start "${title}"
  attest_gh_require
  out="$(attest_gh attestation verify "${ATTEST_SUBJECT}" \
    --repo "${ATTEST_REPO}" \
    --signer-workflow "${ATTEST_WORKFLOW}" \
    --source-ref "${ATTEST_BRANCH}" \
    --deny-self-hosted-runners \
    --predicate-type "${type}" \
    "$@" \
    --format json --jq "${ATTEST_FACTS}")" || code=$?
  if [ "${code}" != "0" ]; then
    attest_gh_timed_out "${code}" \
      && attest_fail 3 "${title}: $(attest_gh_timeout_text "${code}")."
    attest_fail 3 "${title}: Verifikation fehlgeschlagen."
  fi
  printf 'Art | Repository | Branch | Workflow | Runner | Repository-ID | Besitzer-ID\n%s\n' "${out}"
  want="$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s' \
    "${type}" "${ATTEST_EXPECTED_REPO}" "${ATTEST_BRANCH}" "${ATTEST_EXPECTED_SIGNER}" github-hosted \
    "${ATTEST_EXPECTED_REPO_ID}" "${ATTEST_EXPECTED_OWNER_ID}")"
  if [ -z "${out}" ] || printf '%s\n' "${out}" \
    | grep --invert-match --line-regexp --fixed-strings --quiet -- "${want}"; then
    attest_fail 3 "${title}: Die verifizierten Angaben fehlen oder weichen ab."
  fi
  attest_group_end
}

# Muss scheitern, UND zwar am erwarteten Grund (E-5-114).
# $1 Titel, $2 erwarteter Grund (erweiterter regulaerer Ausdruck, muss eine
# ganze Zeile der Ausgabe treffen), Rest: vollstaendiger Aufruf nach "verify"
#
# Ob die Gegenprobe gescheitert ist, entscheidet allein der Exit-Code. Die
# Meldung ordnet nur einen feststehenden Fehlschlag ein: gh kennt fuer
# "abgelehnt" und "Netz weg" denselben Exit-Code 1. Ohne diese Einordnung
# gaelte jeder zufaellige Fehler als Beweis (fail open).
# Die Meldungen stammen aus dem Quellcode von gh (cli/cli, pkg/cmd/attestation,
# v2.102.0 und v2.103.3 gleich, geprueft am 2026-11-03). Aendert eine neue
# gh-Version eine Meldung, wird der Lauf rot (Exit 5), nicht still gruen.
attest_verify_must_fail() {
  local title="$1" reason="$2" out code=0
  shift 2
  attest_group_start "Gegenprobe: ${title}"
  attest_gh_require
  out="$(attest_gh attestation verify "$@" 2>&1)" || code=$?
  if [ "${code}" = "0" ]; then
    printf '%s\n' "${out}"
    attest_fail 4 "Gegenprobe '${title}' wurde akzeptiert. Das Pruef-Gate ist wertlos."
  fi
  printf '%s\n' "${out}"
  # Ablauf der Frist beweist nichts, auch wenn gh vorher schon eine
  # passende Zeile geschrieben haette (fail open verhindern).
  if attest_gh_timed_out "${code}"; then
    attest_fail 5 "Gegenprobe '${title}': $(attest_gh_timeout_text "${code}"); sie beweist nichts."
  fi
  if ! printf '%s\n' "${out}" | grep --extended-regexp --line-regexp --quiet -- "${reason}"; then
    attest_fail 5 "Gegenprobe '${title}' ist nicht am erwarteten Grund gescheitert und beweist nichts. Erwartet (Muster): ${reason}"
  fi
  echo "Gegenprobe bestanden: abgelehnt aus dem erwarteten Grund."
  attest_group_end
}

# Macht einen Wert in einem erweiterten regulaeren Ausdruck woertlich
# (Punkte in Namen, das Fragezeichen der URL usw.).
attest_ere_literal() {
  printf '%s' "$1" | sed --regexp-extended 's/[][\.*^$()+?{}|]/\\&/g'
}

# Predicate-Typ fuer die Gegenproben (Erweiterungspunkt, ADR-017). Ohne
# Aufruf bleibt die Liste leer, und gh nimmt seinen Standard (SLSA-
# Herkunftsnachweis): Fuer die Image-Einstiege aendert sich nichts. Ein
# Einstieg fuer einen anderen Nachweis-Typ (Freigabe-Nachweis) setzt ihn
# hier, damit die Gegenproben "falscher Workflow" und "falscher Branch" am
# erwarteten Grund scheitern und nicht schon am fehlenden Typ.
ATTEST_COUNTER_PREDICATE_OPTS=()
attest_set_counter_predicate_type() {
  [ -n "$1" ] || attest_fail 2 "Predicate-Typ fuer die Gegenproben ist leer."
  ATTEST_COUNTER_PREDICATE_OPTS=(--predicate-type "$1")
}

# Die Gegenproben schuetzen vor einem Pruefwerkzeug, das alles durchwinkt.
# Das fremde Image (Basis des nginx-Images) hat gar keinen Nachweis. Die
# beiden anderen pruefen das EIGENE Image und aendern je genau eine
# Bedingung: Derselbe Aufruf besteht unmittelbar davor, also loest genau
# diese Bedingung die Ablehnung aus. WRONG_WORKFLOW ist der Workflow des
# jeweils ANDEREN Images: Ein Nachweis des einen Images gilt nie fuer das
# andere.

# Sucht das fremde Image fuer die Gegenprobe und legt es in ATTEST_FOREIGN ab.
# $1 Pfad zu docker/nginx/Dockerfile
# Quelle ist die gepinnte FROM-Zeile der nginx-Basis (ADR-016): ein Image, fuer
# das es von uns sicher keinen Nachweis gibt. Eine Quelle der Wahrheit, die
# Dependabot pflegt; sie liegt in der CI und im Release-Ordner auf dem Server
# (Checkout des Repositorys). Seit ADR-016 enthaelt compose.yaml kein fremdes
# Image mehr, die fruehere Suche dort fand nichts.
# Kein Aufruf in "$(...)": attest_fail muss den ganzen Lauf beenden, nicht nur
# eine Subshell.
attest_find_foreign_image() {
  local dockerfile="$1" foreign
  attest_group_start "Fremdes Image fuer die Gegenprobe"
  [ -r "${dockerfile}" ] || attest_fail 2 "Dockerfile fuer das fremde Image nicht lesbar: ${dockerfile}"
  # Nur eine Zeile mit vollstaendigem Digest zaehlt; der Tag wird entfernt,
  # gepinnt ist der Inhalt.
  foreign="$(grep --extended-regexp --max-count 1 \
      '^FROM nginxinc/[^@ ]+@sha256:[0-9a-f]{64}( |$)' "${dockerfile}" \
    | sed --regexp-extended 's/^FROM ([^ ]+).*/\1/; s/:[^:@/]+@/@/')" || true
  [ -n "${foreign}" ] || attest_fail 2 "Kein fremdes Image fuer die Gegenprobe gefunden (FROM nginxinc/...@sha256 in ${dockerfile})."
  echo "${foreign}"
  attest_group_end
  readonly ATTEST_FOREIGN="${foreign}"
}

# Gegenproben. Erster Parameter ist die Quelle der Nachweise:
#   api  von der GitHub-API (gh ohne --bundle-from-oci)
#   oci  aus der Registry (gh mit --bundle-from-oci)
# Die Funktion haengt die Option fuer die Quelle selbst an und waehlt den
# dazu passenden erwarteten Grund. Ein Einstieg kann keine weiteren Optionen
# hineinreichen, die nicht zum Grund passen.
#
# Fehlermeldungen beim Laden aus der Registry (cli/cli,
# pkg/cmd/attestation/verification/attestation.go und artifact/oci/client.go,
# v2.102.0 und v2.103.3 gleich, geprueft am 2026-11-03): "no attestations
# found in the OCI registry" kommt NUR, wenn die Registry geantwortet und
# keinen Nachweis geliefert hat. Abruf- und Anmeldefehler haben eigene
# Meldungen ("failed to fetch OCI attestations", "remote registry
# authorization failed", "failed to fetch remote image").

# Setzt ATTEST_SOURCE_OPTS (Optionen fuer gh) und ATTEST_SOURCE_LABEL (fuer
# den Titel). Kein Aufruf in "$(...)", damit attest_fail den Lauf beendet.
attest_select_source() {
  case "$1" in
    api) ATTEST_SOURCE_OPTS=(); ATTEST_SOURCE_LABEL="GitHub-API" ;;
    oci) ATTEST_SOURCE_OPTS=(--bundle-from-oci); ATTEST_SOURCE_LABEL="Registry" ;;
    *) attest_fail 2 "Unbekannte Quelle fuer Gegenprobe: '$1' (erwartet: api oder oci)." ;;
  esac
}

# Erwartet (api): Die API kennt zu diesem Digest in unserem Repository keinen
# Nachweis (HTTP 404, URL mit genau diesem Digest). Derselbe Abruf mit
# demselben Token hat eben fuer das eigene Image funktioniert, ein 404 wegen
# fehlender Rechte ist damit ausgeschlossen.
# Erwartet (oci): Die Registry hat geantwortet, aber keinen Nachweis
# geliefert (gemessen am 2026-11-03, nginx von Docker Hub). Die Meldung nennt
# den Digest nicht; gh hat ihn aber vorher bei der Registry aufgeloest,
# sonst kaeme "failed to fetch remote image".
attest_reject_foreign_image() {
  local reason
  attest_select_source "$1"
  case "$1" in
    api) reason="Error: HTTP 404: Not Found \(https://[^ ]+/repos/$(attest_ere_literal "${ATTEST_REPO}")/attestations/$(attest_ere_literal "${ATTEST_FOREIGN#*@}")\?[^ ]*\)" ;;
    oci) reason="Error: no attestations found in the OCI registry\. Retry the command without the --bundle-from-oci flag to check GitHub for the attestation" ;;
  esac
  attest_verify_must_fail "fremdes Image ${ATTEST_FOREIGN} (${ATTEST_SOURCE_LABEL})" "${reason}" "oci://${ATTEST_FOREIGN}" \
    --repo "${ATTEST_REPO}" --signer-workflow "${ATTEST_WORKFLOW}" \
    --source-ref "${ATTEST_BRANCH}" --deny-self-hosted-runners "${ATTEST_SOURCE_OPTS[@]}"
}

# Erwartet (beide Quellen): Die Signaturpruefung (Sigstore) ist gelaufen und
# hat abgelehnt. Die Bedingung "signiert von Workflow X" prueft gh nicht
# selbst, sondern uebergibt sie an Sigstore; die Meldung nennt deshalb nicht
# den Workflow. Schwaechste der Gegenproben. Aussagekraeftig wird sie durch
# die Kontrollpaarung: Derselbe Aufruf mit dem richtigen Workflow und
# derselben Quelle hat unmittelbar davor bestanden (attest_verify_ok). Abruf,
# Token und Netz sind damit ausgeschlossen, uebrig bleibt der Workflow.
attest_reject_wrong_workflow() {
  attest_select_source "$1"
  attest_verify_must_fail "eigenes Image, falscher Workflow (${ATTEST_WRONG_WORKFLOW_FILE}, ${ATTEST_SOURCE_LABEL})" \
    'Error: verifying with issuer "[^"]+"' "${ATTEST_SUBJECT}" \
    --repo "${ATTEST_REPO}" --signer-workflow "${ATTEST_WRONG_WORKFLOW}" \
    --source-ref "${ATTEST_BRANCH}" --deny-self-hosted-runners "${ATTEST_SOURCE_OPTS[@]}" "${ATTEST_COUNTER_PREDICATE_OPTS[@]}"
}

# Erwartet (beide Quellen): gh nennt genau die geaenderte Bedingung (falscher
# Branch statt des tatsaechlichen). gh prueft sie nach dem Laden, unabhaengig
# von der Quelle.
attest_reject_wrong_branch() {
  local wrong_branch="refs/heads/not-main" reason
  attest_select_source "$1"
  reason="Error: expected SourceRepositoryRef to be $(attest_ere_literal "${wrong_branch}"), got $(attest_ere_literal "${ATTEST_BRANCH}")"
  attest_verify_must_fail "eigenes Image, falscher Branch (${ATTEST_SOURCE_LABEL})" "${reason}" "${ATTEST_SUBJECT}" \
    --repo "${ATTEST_REPO}" --signer-workflow "${ATTEST_WORKFLOW}" \
    --source-ref "${wrong_branch}" --deny-self-hosted-runners "${ATTEST_SOURCE_OPTS[@]}" "${ATTEST_COUNTER_PREDICATE_OPTS[@]}"
}
