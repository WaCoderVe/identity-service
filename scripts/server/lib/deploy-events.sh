# shellcheck shell=bash
# =============================================================================
# Ereignisprotokoll des Pull-Deploys auf Staging (DORA, E-5-215). Bibliothek:
# wird per "source" geladen und setzt beim Laden nur Konstanten.
#
# Einstiege:
#   scripts/server/deploy-staging.sh     schreibt deployed vor dem Umstellen des
#                                        Zustands, alles andere in on_exit
#   scripts/tests/test-deploy-events.sh  Faelle fuer diese Bibliothek
#
# Warum lokal und nicht an GitHub gemeldet: Dafuer braeuchte der Server ein
# langlebiges Token mit Schreibrecht; das kehrte die Vertrauensrichtung des
# Pull-Deploys teilweise um (ADR-011). Ausgewertet wird ausserhalb.
#
# Format: STATE_DIR/events.jsonl, eine JSON-Zeile je Ereignis, feste
# Reihenfolge der Schluessel:
#   {"v":1,"time":"<UTC>","event":"<Name>","run":"<Run-ID>",
#    "commit":"<40 hex>","previous":"<40 hex>"|null,"exit":<Code>}
# Die Run-ID ist Text: 18 Ziffern passen nicht genau in eine JSON-Zahl.
# previous ist der vorher ausgerollte Commit; null, wenn es keinen anderen gab.
# Alle Werte sind vorher gegen feste Formen geprueft; deshalb genuegt printf
# (kein jq auf dem Server) und nichts muss maskiert werden. Kein freier Text,
# keine Hostnamen, keine Secrets.
#
# Ereignisse:
#   deployed     neuer Stand laeuft und ist gesund (deploy oder first, Exit 0)
#   rolled_back  neuer Stand ungesund, alter laeuft wieder (Exit 9)
#   failed       Rueckweg gescheitert oder nicht moeglich (Exit 10)
#   unhealthy    noop, aber der laufende Stand ist ungesund (Exit 12)
#   recovered    noop und gesund, nach einer protokollierten Stoerung
# Alle anderen Ausgaenge sind kein eigenes Ereignis. Bei Exit 11 steht
# deployed schon im Protokoll (der neue Stand laeuft gesund); nach einem
# Signal (129, 130, 143) entscheidet der naechste Lauf.
#
# Nur Wechsel: Der Timer laeuft alle 5 Minuten. Gleiches Ereignis mit gleicher
# Run-ID wie in der letzten Zeile wird nicht noch einmal geschrieben.
#
# Grenzen: Wer das Konto deploy hat, kann die Datei aendern; sie ist eine
# Messung, kein Beweismittel. Nur unter der Sperre des Deploys aufrufen.
#
# Kein exit in dieser Datei: Die Funktionen melden ueber den Rueckgabewert
# und stderr; der Einstieg entscheidet. Braucht lib/release-state.sh.
# =============================================================================

readonly DEPLOY_EVENTS_FILE_NAME="events.jsonl"

# deploy_events_last DATEI
# Setzt LAST_EVENT und LAST_RUN aus der letzten Zeile; beide leer, wenn die
# Datei fehlt, leer ist oder die letzte Zeile nicht unsere Form hat.
deploy_events_last() {
  local line
  LAST_EVENT=""
  LAST_RUN=""
  [ -s "$1" ] || return 0
  line="$(tail -n 1 -- "$1")" || return 1
  if [[ "${line}" =~ ^\{\"v\":1,\"time\":\"[0-9TZ:-]+\",\"event\":\"([a-z_]+)\",\"run\":\"([0-9]+)\",.*\}$ ]]; then
    LAST_EVENT="${BASH_REMATCH[1]}"
    LAST_RUN="${BASH_REMATCH[2]}"
  fi
}

# deploy_events_name EXITCODE DECISION LAST_EVENT
# Gibt den Namen des Ereignisses aus; nichts, wenn der Ausgang keines ist.
deploy_events_name() {
  case "$2:$1" in
    deploy:0 | first:0) echo deployed ;;
    deploy:9 | first:9) echo rolled_back ;;
    deploy:10 | first:10) echo failed ;;
    noop:12) echo unhealthy ;;
    noop:0)
      case "$3" in
        unhealthy | failed | rolled_back) echo recovered ;;
      esac
      ;;
  esac
}

# deploy_events_record STATE_DIR EXITCODE DECISION RUN COMMIT PREVIOUS
# Haengt hoechstens eine Zeile an. Rueckgabe 0: geschrieben oder nichts zu
# schreiben; 1: nicht geschrieben (Grund auf stderr). PREVIOUS darf leer sein.
deploy_events_record() {
  [ "$#" -eq 6 ] || { echo "Ereignis: erwartet sechs Parameter" >&2; return 1; }
  local file="$1/${DEPLOY_EVENTS_FILE_NAME}" code="$2" decision="$3" run="$4" commit="$5" previous="$6"
  local event now previous_json="null" lead=""

  # Vor der Entscheidung (Voraussetzung, Sperre, Nachweis) ist nichts passiert.
  [ -n "${decision}" ] || return 0

  if [ -L "${file}" ] || { [ -e "${file}" ] && [ ! -f "${file}" ]; }; then
    echo "Ereignis: Protokoll ist keine gewoehnliche Datei" >&2
    return 1
  fi
  deploy_events_last "${file}" || { echo "Ereignis: Protokoll nicht lesbar" >&2; return 1; }
  event="$(deploy_events_name "${code}" "${decision}" "${LAST_EVENT}")"
  [ -n "${event}" ] || return 0
  if [ "${event}" = "${LAST_EVENT}" ] && [ "${run}" = "${LAST_RUN}" ]; then return 0; fi

  release_state_valid_run "${run}" || { echo "Ereignis: ungueltige Run-ID" >&2; return 1; }
  release_state_valid_commit "${commit}" || { echo "Ereignis: ungueltiger Commit" >&2; return 1; }
  if [ -n "${previous}" ] && [ "${previous}" != "${commit}" ]; then
    release_state_valid_commit "${previous}" || { echo "Ereignis: ungueltiger vorheriger Commit" >&2; return 1; }
    previous_json="\"${previous}\""
  fi
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)" || { echo "Ereignis: Uhrzeit nicht lesbar" >&2; return 1; }

  # Abgeschnittene letzte Zeile (Absturz, voller Datentraeger): erst
  # abschliessen, sonst waere auch die neue Zeile unlesbar. $(...) entfernt
  # ein Zeilenende; bleibt etwas uebrig, fehlte es.
  if [ -s "${file}" ] && [ -n "$(tail -c 1 -- "${file}")" ]; then lead=$'\n'; fi

  if ! printf '%s{"v":1,"time":"%s","event":"%s","run":"%s","commit":"%s","previous":%s,"exit":%s}\n' \
    "${lead}" "${now}" "${event}" "${run}" "${commit}" "${previous_json}" "${code}" >>"${file}"; then
    echo "Ereignis: Protokoll nicht schreibbar" >&2
    return 1
  fi
  echo "Ereignis: ${event} (run ${run})"
}
