#!/usr/bin/env bash
# =============================================================================
# Faelle fuer die Zeitgrenze der gh-Aufrufe in scripts/server/lib/attestation-rules.sh
# (E-5-211) mit Ersatz fuer gh und timeout.
#
# Aufruf:  bash scripts/tests/test-attestation-rules.sh
#
# Warum ein Ersatz: Ein haengendes gh laesst sich gegen das echte GitHub nicht
# gezielt erzeugen, und 30 Sekunden je Fall waeren zu langsam. Der Ersatz fuer
# timeout schreibt mit, womit er aufgerufen wurde, und spielt auf Wunsch den
# Ablauf der Frist nach (Exit 124, mit --kill-after auch 137): gh laeuft
# trotzdem und darf schon Ausgabe geschrieben haben, auch den erwarteten
# Grund einer Gegenprobe. Dass GNU timeout selbst so endet, ist sein dokumentiertes
# Verhalten und wird hier nicht nachgeprueft.
#
# Jeder Fall verlangt Exit-Code UND Grund (E-5-114). Wichtigster Fall: Ein
# Ablauf der Frist in einer Gegenprobe darf nie als "abgelehnt aus dem
# erwarteten Grund" gelten (fail open).
#
# Steuerung der Ersatzprogramme ueber Umgebungsvariablen:
#   FAKE_GH            ok (Nachweis mit erwarteten Angaben), reject (Ablehnung
#                      aus dem erwarteten Grund), error (anderer Fehler)
#   FAKE_TIMEOUT_CODE  gesetzt: timeout endet mit diesem Code, gh laeuft nicht
#   FAKE_LOG           Datei, in die jeder Aufruf geschrieben wird
#
# Exit-Codes:
#   0  alle Faelle wie erwartet
#   2  Voraussetzung fehlt
#   3  mindestens ein Fall weicht ab
# =============================================================================
set -euo pipefail

fail() {
  echo "::error::$2" >&2
  exit "$1"
}

here="${BASH_SOURCE[0]%/*}"
[ "${here}" != "${BASH_SOURCE[0]}" ] || here="."
server="${here}/../server"
ci="${here}/../ci"
lib="${server}/lib/attestation-rules.sh"
[ -r "${lib}" ] || fail 2 "Bibliothek fehlt: ${lib}"

work="$(mktemp -d)"
trap 'rm -rf -- "${work}"' EXIT
mkdir "${work}/bin" "${work}/nur-gh"

repo="WaCoderVe/identity-service"
repo_id="1296648545"
owner_id="291064355"
digest="sha256:$(printf 'a%.0s' $(seq 1 64))"
reason='Error: expected SourceRepositoryRef to be refs/heads/not-main, got refs/heads/main'

cat >"${work}/bin/gh" <<EOF
#!/usr/bin/env bash
echo "gh \$*" >>"\${FAKE_LOG}"
case "\${FAKE_GH:-ok}" in
  ok)
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "https://slsa.dev/provenance/v1" \
      "https://github.com/${repo}" "refs/heads/main" \
      "https://github.com/${repo}/.github/workflows/publish.yml@refs/heads/main" \
      github-hosted "${repo_id}" "${owner_id}" ;;
  reject) echo "${reason}" >&2; exit 1 ;;
  *) echo "Error: connection reset" >&2; exit 1 ;;
esac
EOF
cp "${work}/bin/gh" "${work}/nur-gh/gh"

cat >"${work}/bin/timeout" <<'EOF'
#!/usr/bin/env bash
echo "timeout $*" >>"${FAKE_LOG}"
shift 2
if [ -n "${FAKE_TIMEOUT_CODE:-}" ]; then
  "$@" || true
  exit "${FAKE_TIMEOUT_CODE}"
fi
exec "$@"
EOF
chmod +x "${work}/bin/"* "${work}/nur-gh/"*

# Einstieg wie verify-attestations.sh, aber ohne Netz: stellt die drei
# Funktionen bereit, ruft attest_init und genau eine Pruefung.
cat >"${work}/driver.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
attest_fail() { echo "FAIL \$1: \$2" >&2; exit "\$1"; }
attest_group_start() { echo "== \$1"; }
attest_group_end() { :; }
. "${lib}"
attest_init "${repo}" "https://github.com" "ghcr.io/wacoderve/identity-service" "${digest}" \
  publish.yml publish-nginx.yml "${repo_id}" "${owner_id}"
case "\$1" in
  ok) attest_verify_ok "Herkunftsnachweis" "\${ATTEST_PROVENANCE}" --bundle-from-oci ;;
  must-fail) attest_verify_must_fail "falscher Branch" '${reason}' "\${ATTEST_SUBJECT}" --source-ref refs/heads/not-main ;;
esac
echo "ENDE"
EOF

export FAKE_LOG="${work}/log"
failures=0
ok() { echo "ok   $1"; }
bad() {
  echo "FEHLER $1"
  failures=$((failures + 1))
}

# run LABEL CODE GRUND MODUS [PATH]
run() {
  local label="$1" code="$2" reason_text="$3" mode="$4" path="${5:-${work}/bin:${PATH}}" got=0 all
  : >"${FAKE_LOG}"
  PATH="${path}" "${BASH}" "${work}/driver.sh" "${mode}" >"${work}/out" 2>"${work}/err" || got=$?
  all="$(cat "${work}/out" "${work}/err")"
  if [ "${got}" -eq "${code}" ] && [[ "${all}" == *"${reason_text}"* ]]; then
    ok "${label}"
  else
    bad "${label}: erwartet Exit ${code} mit '${reason_text}', erhalten Exit ${got}"
    tail -n 3 "${work}/err" | sed 's/^/  stderr: /'
  fi
}
has() { if grep -qF -- "$2" "${FAKE_LOG}"; then ok "$1"; else bad "$1: '$2' nicht aufgerufen"; fi; }
out_hasnt() { if grep -qF -- "$2" "${work}/out" "${work}/err"; then bad "$1: '$2' ausgegeben"; else ok "$1"; fi; }

# =============================================================================
echo "== Nachweis muss bestehen"
unset FAKE_TIMEOUT_CODE
export FAKE_GH=ok
run "Nachweis bestanden" 0 "ENDE" ok
has "gh laeuft unter timeout mit 30 s und --kill-after=5" "timeout --kill-after=5 30 gh attestation verify oci://"

export FAKE_GH=error
run "gh scheitert: Exit 3 ohne Zeitgrenze" 3 "Verifikation fehlgeschlagen" ok
out_hasnt "gh scheitert: keine Meldung zur Zeitgrenze" "Zeitgrenze"

export FAKE_GH=ok FAKE_TIMEOUT_CODE=124
run "Frist abgelaufen (124): Exit 3 mit Zeitgrenze" 3 "Zeitgrenze" ok
out_hasnt "Frist abgelaufen: kein ENDE" "ENDE"
export FAKE_TIMEOUT_CODE=137
run "Frist abgelaufen, gh getoetet (137): Exit 3 mit KILL" 3 "per KILL beendet" ok
unset FAKE_TIMEOUT_CODE

echo "== Gegenprobe muss am erwarteten Grund scheitern"
export FAKE_GH=reject
run "Gegenprobe abgelehnt aus dem erwarteten Grund" 0 "Gegenprobe bestanden" must-fail
has "Gegenprobe laeuft unter timeout" "timeout --kill-after=5 30 gh attestation verify"

export FAKE_GH=error
run "Gegenprobe am falschen Grund: Exit 5" 5 "nicht am erwarteten Grund" must-fail

# FAKE_GH=reject: gh hat den erwarteten Grund schon geschrieben, bevor die
# Frist ablief. Das darf nichts beweisen.
export FAKE_GH=reject FAKE_TIMEOUT_CODE=124
run "Gegenprobe, Frist abgelaufen (124): Exit 5 mit Zeitgrenze" 5 "Zeitgrenze" must-fail
out_hasnt "Gegenprobe, Frist abgelaufen: nie bestanden (fail open)" "Gegenprobe bestanden"
export FAKE_TIMEOUT_CODE=137
run "Gegenprobe, gh getoetet (137): Exit 5 mit KILL" 5 "per KILL beendet" must-fail
out_hasnt "Gegenprobe, gh getoetet: nie bestanden" "Gegenprobe bestanden"
unset FAKE_TIMEOUT_CODE

echo "== Voraussetzung"
export FAKE_GH=ok
run "timeout fehlt: Exit 2" 2 "timeout wurde nicht gefunden" ok "${work}/nur-gh"
if grep -q '^gh ' "${FAKE_LOG}"; then bad "timeout fehlt: gh trotzdem gestartet"; else ok "timeout fehlt: gh nicht gestartet"; fi

echo "== Jeder Netzaufruf von gh laeuft ueber attest_gh"
# Statisch ueber alle Bash-Skripte in server/, server/lib/ und ci/: Ein Aufruf
# "gh <Unterbefehl>" darf nur als "attest_gh ..." vorkommen. Ausgenommen:
# Kommentare, "gh --version" (ohne Netz) und Meldungstexte ("gh wurde",
# "gh antwortet", "gh per", "gh nicht"). Workflows sind nicht erfasst; dort begrenzt
# timeout-minutes den Job.
scanned=("${server}"/*.sh "${server}"/lib/*.sh "${ci}"/*.sh)
# Passt ein Muster auf nichts, bleibt es woertlich stehen: Dann haette die
# Suche einen Ordner uebersprungen und faelschlich "nichts gefunden" gemeldet.
for f in "${scanned[@]}"; do
  [ -r "${f}" ] || fail 2 "Suche unvollstaendig, nicht lesbar: ${f}"
done
raw="$(grep -nE '(^|[^a-z_])gh[[:space:]]+[a-z-]' "${scanned[@]}" \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' \
  | grep -vE 'attest_gh[[:space:]]|gh[[:space:]]+--version|gh (wurde|antwortet|per|nicht) ' || true)"
if [ -z "${raw}" ]; then
  ok "kein gh-Aufruf ohne Zeitgrenze"
else
  bad "gh-Aufruf ohne Zeitgrenze:"
  printf '%s\n' "${raw}" | sed 's/^/  /'
fi

if [ "${failures}" -ne 0 ]; then
  fail 3 "${failures} Fall/Faelle weichen ab."
fi
echo "Alle Faelle wie erwartet."
