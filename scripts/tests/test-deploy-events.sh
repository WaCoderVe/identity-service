#!/usr/bin/env bash
# =============================================================================
# Faelle fuer das Ereignisprotokoll scripts/server/lib/deploy-events.sh (E-5-215).
#
# Aufruf:  bash scripts/tests/test-deploy-events.sh
#
# Reine Logik ohne Docker und Netz. Dass deploy-staging.sh das Protokoll an
# jedem Ausgang richtig aufruft, prueft test-deploy-staging.sh.
#
# Der Fall mit symbolischem Link wird ohne Links uebersprungen und gezaehlt;
# in der CI (CI=true) ist das ein Fehler.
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
for f in release-state.sh deploy-events.sh; do
  [ -r "${server}/lib/${f}" ] || fail 2 "Bibliothek fehlt: ${server}/lib/${f}"
done
# shellcheck source=../server/lib/release-state.sh
. "${server}/lib/release-state.sh"
# shellcheck source=../server/lib/deploy-events.sh
. "${server}/lib/deploy-events.sh"

work="$(mktemp -d)"
trap 'rm -rf -- "${work}"' EXIT
file="${work}/events.jsonl"

failures=0
skipped=0
ok() { echo "ok   $1"; }
bad() {
  echo "FEHLER $1"
  failures=$((failures + 1))
}
hex() { printf "$1%.0s" $(seq 1 "$2"); }
run_a="45202570572"
run_b="45437830490"
commit_a="$(hex a 40)"
commit_b="$(hex b 40)"
time_re='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'

# record LABEL RUECKGABE GRUND CODE DECISION RUN COMMIT PREVIOUS
record() {
  local label="$1" want="$2" reason="$3" got=0 out
  shift 3
  out="$(deploy_events_record "${work}" "$@" 2>&1)" || got=$?
  if [ "${got}" -eq "${want}" ] && [[ "${out}" == *"${reason}"* ]]; then
    ok "${label}"
  else
    bad "${label}: erwartet ${want} mit '${reason}', erhalten ${got} mit '${out}'"
  fi
}
# lines LABEL ANZAHL
lines() {
  local n=0
  [ ! -f "${file}" ] || n="$(wc -l <"${file}" | tr -d '[:space:]')"
  if [ "${n}" = "$2" ]; then ok "$1"; else bad "$1: ${n} Zeilen statt $2"; fi
}
# last LABEL EVENT RUN COMMIT PREVIOUS_JSON CODE: ganze Zeile im festen Format
last() {
  local line
  line="$(tail -n 1 -- "${file}" 2>/dev/null || true)"
  if [[ "${line}" =~ ^\{\"v\":1,\"time\":\"${time_re}\",(.*)$ ]] \
    && [ "${BASH_REMATCH[1]}" = "\"event\":\"$2\",\"run\":\"$3\",\"commit\":\"$4\",\"previous\":$5,\"exit\":$6}" ]; then
    ok "$1"
  else
    bad "$1: letzte Zeile '${line}'"
  fi
}

echo "== Ereignisse"
record "deploy, Exit 0" 0 "Ereignis: deployed" 0 deploy "${run_b}" "${commit_b}" "${commit_a}"
last "deployed: ganze Zeile" deployed "${run_b}" "${commit_b}" "\"${commit_a}\"" 0
rm -f "${file}"
record "first, Exit 0" 0 "Ereignis: deployed" 0 first "${run_b}" "${commit_b}" ""
last "first: previous ist null" deployed "${run_b}" "${commit_b}" null 0
rm -f "${file}"
record "nach Absturz: previous gleich commit" 0 "Ereignis: deployed" 0 deploy "${run_b}" "${commit_b}" "${commit_b}"
last "nach Absturz: previous ist null" deployed "${run_b}" "${commit_b}" null 0
rm -f "${file}"
record "deploy, Exit 9" 0 "Ereignis: rolled_back" 9 deploy "${run_b}" "${commit_b}" "${commit_a}"
last "rolled_back: ganze Zeile" rolled_back "${run_b}" "${commit_b}" "\"${commit_a}\"" 9
rm -f "${file}"
record "first, Exit 10" 0 "Ereignis: failed" 10 first "${run_b}" "${commit_b}" ""
last "failed: ganze Zeile" failed "${run_b}" "${commit_b}" null 10

echo "== Kein Ereignis"
rm -f "${file}"
for code in 2 3 4 5 6 7 8 11 13 14 129 130 143; do
  record "deploy, Exit ${code}" 0 "" "${code}" deploy "${run_b}" "${commit_b}" "${commit_a}"
done
record "Abbruch vor der Entscheidung" 0 "" 2 "" "" "" ""
record "noop, gesund, ohne Vorgeschichte" 0 "" 0 noop "${run_a}" "${commit_a}" "${commit_a}"
if [ ! -e "${file}" ]; then ok "keine Datei angelegt"; else bad "Datei angelegt"; fi

echo "== Nur Wechsel"
record "Stoerung beginnt" 0 "Ereignis: unhealthy" 12 noop "${run_a}" "${commit_a}" "${commit_a}"
for _ in 1 2 3; do deploy_events_record "${work}" 12 noop "${run_a}" "${commit_a}" "${commit_a}" >/dev/null; done
lines "Stoerung dauert an: eine Zeile" 1
record "Stoerung endet" 0 "Ereignis: recovered" 0 noop "${run_a}" "${commit_a}" "${commit_a}"
last "recovered: ganze Zeile" recovered "${run_a}" "${commit_a}" null 0
record "danach gesund: nichts" 0 "" 0 noop "${run_a}" "${commit_a}" "${commit_a}"
lines "Stoerung und Ende: zwei Zeilen" 2
record "zweite Stoerung wird gezaehlt" 0 "Ereignis: unhealthy" 12 noop "${run_a}" "${commit_a}" "${commit_a}"
lines "zweite Stoerung: drei Zeilen" 3
record "kaputte Freigabe" 0 "Ereignis: rolled_back" 9 deploy "${run_b}" "${commit_b}" "${commit_a}"
record "kaputte Freigabe, naechster Versuch" 0 "" 9 deploy "${run_b}" "${commit_b}" "${commit_a}"
lines "kaputte Freigabe: eine Zeile" 4
record "andere kaputte Freigabe" 0 "Ereignis: rolled_back" 9 deploy "${run_a}" "${commit_a}" "${commit_b}"
lines "andere Freigabe: neue Zeile" 5

echo "== Beschaedigtes Protokoll"
printf '{"v":1,"time":"2026-12-2' >"${file}"
record "abgeschnittene Zeile" 0 "Ereignis: deployed" 0 deploy "${run_b}" "${commit_b}" "${commit_a}"
lines "abgeschnitten: neue Zeile steht fuer sich" 2
last "abgeschnitten: neue Zeile lesbar" deployed "${run_b}" "${commit_b}" "\"${commit_a}\"" 0
printf 'kein json\n' >"${file}"
record "fremde Zeile, noop gesund: nichts geraten" 0 "" 0 noop "${run_a}" "${commit_a}" "${commit_a}"
lines "fremde Zeile: unveraendert" 1

echo "== Ungueltige Werte und Ziele (Rueckgabe 1)"
rm -f "${file}"
record "Run-ID mit Anfuehrungszeichen" 1 "ungueltige Run-ID" 0 deploy '1","x":"' "${commit_b}" ""
record "Commit zu kurz" 1 "ungueltiger Commit" 0 deploy "${run_b}" "abc" ""
record "previous ungueltig" 1 "ungueltiger vorheriger Commit" 0 deploy "${run_b}" "${commit_b}" "xyz"
record "zu wenige Parameter" 1 "sechs Parameter" 0 deploy
if [ ! -e "${file}" ]; then ok "ungueltig: nichts geschrieben"; else bad "ungueltig: etwas geschrieben"; fi
mkdir "${file}"
record "Protokoll ist ein Ordner" 1 "keine gewoehnliche Datei" 0 deploy "${run_b}" "${commit_b}" ""
rmdir "${file}"
ln -s "${work}/ziel" "${file}" 2>/dev/null || true
if [ -L "${file}" ]; then
  record "Protokoll ist ein Link" 1 "keine gewoehnliche Datei" 0 deploy "${run_b}" "${commit_b}" ""
  if [ ! -e "${work}/ziel" ]; then ok "Link: Ziel nicht angelegt"; else bad "Link: Ziel angelegt"; fi
else
  echo "SKIP Protokoll ist ein Link (Dateisystem ohne symbolische Links)"
  skipped=$((skipped + 1))
fi

echo
echo "Ergebnis: ${failures} Abweichung(en), ${skipped} uebersprungen"
if [ "${CI:-}" = "true" ] && [ "${skipped}" -gt 0 ]; then fail 3 "In der CI muessen alle Faelle laufen."; fi
[ "${failures}" -eq 0 ] || exit 3
