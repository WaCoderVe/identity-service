#!/usr/bin/env bash
# =============================================================================
# Prueft die Ordnung unter scripts/ (ADR-018, E-5-218).
#
# Aufruf:  bash scripts/tests/test-script-layout.sh [WURZEL]
#          WURZEL: Wurzel des Repositories; ohne Angabe die dieses Skripts.
#
# Warum: Regeln und Skills koennen uebersehen werden, ein roter Pflicht-Check
# nicht. Geprueft wird:
#   1. Unter scripts/ liegen nur README.md, server/, ci/, local/ und tests/;
#      in jedem Ordner nur erlaubte Dateiarten.
#   2. Jedes Skript beginnt mit einem Kopf (Bash: Rahmen, PowerShell:
#      .SYNOPSIS).
#   3. scripts/README.md nennt jedes Skript, und jede Nennung existiert.
#   4. Jeder Test wird in ci.yml aufgerufen; ein vergessener Test beweist
#      nichts.
#   5. Kein toter scripts/-Pfad in Workflows, Compose-Dateien und Skripten.
#
# Exit-Codes:
#   0  alles in Ordnung
#   2  Voraussetzung fehlt (Ordner, README, ci.yml) oder nichts gefunden
#   3  mindestens eine Abweichung
# =============================================================================
set -euo pipefail
export LC_ALL=C

fail() {
  echo "::error::$2" >&2
  exit "$1"
}

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="${1:-${here}/../..}"
cd "${root}" 2>/dev/null || fail 2 "Wurzel nicht gefunden: ${root}"
readme="scripts/README.md"
ci_yml=".github/workflows/ci.yml"
for f in "${readme}" "${ci_yml}"; do
  [ -r "${f}" ] || fail 2 "Datei fehlt: ${f}"
done

failures=0
ok() { echo "ok   $1"; }
bad() {
  echo "FEHLER $1"
  failures=$((failures + 1))
}
# summary BEZEICHNUNG FEHLERSTAND_VORHER: eine ok-Zeile, wenn nichts dazukam.
summary() {
  if [ "${failures}" -eq "$2" ]; then ok "$1"; fi
}

mapfile -t files < <(find scripts -type f | sort)
[ "${#files[@]}" -ge 40 ] || fail 2 "Nur ${#files[@]} Dateien unter scripts/ gefunden, erwartet mindestens 40."
readme_text="$(cat "${readme}")"
# Nur ausgefuehrte Zeilen, keine Kommentare: Ein erwaehnter Test laeuft nicht.
ci_runs="$(grep -E '^[[:space:]]*run:' "${ci_yml}")" || fail 2 "Keine run-Zeilen in ${ci_yml}."

echo "== Ablage und Kopf"
before="${failures}"
for f in "${files[@]}"; do
  case "${f}" in
    scripts/README.md) continue ;;
    scripts/server/systemd/*/*) bad "Ordner zu tief: ${f}" ;;
    scripts/server/systemd/*.service | scripts/server/systemd/*.timer) ;;
    scripts/tests/*/*) bad "Ordner zu tief: ${f}" ;;
    scripts/tests/test-*.sh | scripts/tests/Test-*.ps1) ;;
    scripts/tests/*) bad "In tests/ nur test-*.sh und Test-*.ps1: ${f}" ;;
    scripts/*/test-*.sh) bad "Test gehoert nach scripts/tests/: ${f}" ;;
    scripts/server/lib/*/* | scripts/ci/*/* | scripts/local/*/*) bad "Ordner zu tief: ${f}" ;;
    scripts/server/lib/*.sh | scripts/ci/*.sh | scripts/ci/*.ps1 | scripts/local/*.ps1) ;;
    scripts/server/*/*) bad "Unbekannter Ordner oder Dateiart: ${f}" ;;
    scripts/server/*.sh) ;;
    *) bad "Kein erlaubter Ort fuer diese Datei: ${f}" ;;
  esac
  case "${f}" in
    *.sh)
      [[ "$(sed -n 2p "${f}")" == "# ====="* ]] || bad "Kopf fehlt (Zeile 2, Rahmen): ${f}"
      ;;
    *.ps1)
      head -n 5 "${f}" | grep -q '^\.SYNOPSIS' || bad "Kopf fehlt (.SYNOPSIS): ${f}"
      ;;
  esac
done
summary "Jede Datei liegt richtig und hat einen Kopf (${#files[@]} Dateien)" "${before}"

echo "== README und Dateien"
before="${failures}"
for f in "${files[@]}"; do
  [ "${f}" = "${readme}" ] && continue
  [[ "${readme_text}" == *"\`${f#scripts/}\`"* ]] || bad "Fehlt in ${readme}: ${f#scripts/}"
done
while IFS= read -r entry; do
  [ -f "scripts/${entry}" ] || bad "${readme} nennt eine Datei, die es nicht gibt: ${entry}"
done < <(grep -oE '`(server|ci|local|tests)/[A-Za-z0-9_./-]+\.[a-z0-9]+`' "${readme}" | tr -d '`' | sort -u)
summary "README und Dateien stimmen ueberein" "${before}"

echo "== Jeder Test laeuft in der CI"
before="${failures}"
for f in scripts/tests/*; do
  [[ "${ci_runs}" == *"${f}"* ]] || bad "Wird in ${ci_yml} nicht aufgerufen: ${f}"
done
summary "Alle Tests werden aufgerufen" "${before}"

echo "== Keine toten Pfade"
before="${failures}"
checked=0
while IFS=: read -r source line path; do
  checked=$((checked + 1))
  if [ ! -f "${path}" ]; then bad "Toter Pfad in ${source}:${line}: ${path}"; fi
done < <(grep -rnoE 'scripts/[A-Za-z0-9_./-]+\.(sh|ps1|service|timer)' .github compose*.yaml scripts \
  | grep -vE '^scripts/tests/Test-DoraMetrics\.ps1:[0-9]+:scripts/server/lib/y\.sh$' || true)
[ "${checked}" -ge 50 ] || fail 2 "Nur ${checked} Pfade gefunden, erwartet mindestens 50: Die Suche ist blind."
while IFS=: read -r source line pattern; do
  dir="${pattern%/\*\*}"
  [ -d "${dir}" ] || bad "Pfadfilter ohne Ordner in ${source}:${line}: ${pattern}"
done < <(grep -rnoE 'scripts/[A-Za-z0-9_./-]*\*\*' .github/workflows || true)
summary "Alle ${checked} Verweise auf scripts/ zeigen auf eine Datei" "${before}"

if [ "${failures}" -ne 0 ]; then
  fail 3 "${failures} Abweichung(en) von der Ordnung in ADR-018."
fi
echo "Ordnung unter scripts/ stimmt."
