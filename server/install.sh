#!/bin/sh
# Modlight server: install or update with Docker Compose, then show how to connect.
#
#   curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | sh
#
# `docker compose up -d` starts the container in the background and never shows its log, so the
# box with address and pairing code stays out of sight. This script pulls the current image,
# starts the server, waits until it answers and prints the box.
#
# It works in the current folder when its compose file already holds the Modlight server, and
# otherwise in ./modlight, where it puts the compose file from the repository. Running it again
# updates the server; the data volume and the pairing stay.
#
# Optional, as environment variables:
#   MODLIGHT_DIR   the folder to use
#   MODLIGHT_LANG  de or en, for this script and the server (default: this machine's language)
#   MODLIGHT_PORT  the port on this machine (default: 7636, or the next free one)
#   HOST_IP        this machine's address in your network (default: found out, private ones only)
#   MODLIGHT_CLOUD_CODE  an activation code from modlight.cloud: the server is then reachable at
#                  https://<name>.modlight.cloud through a tunnel, without a public IP or open port
#
# Everything is wrapped in main() so that `curl … | sh` reads the whole script before running it.

main() {
  set -eu

  RAW=${MODLIGHT_RAW:-https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server}
  SERVICE=${MODLIGHT_SERVICE:-modlight}

  case "${MODLIGHT_LANG:-${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}}" in de*|DE*) LANGUAGE=de ;; *) LANGUAGE=en ;; esac
  # Given for this run: wins over what an earlier run wrote into .env.
  given_lang=${MODLIGHT_LANG:-}
  given_port=${MODLIGHT_PORT:-}
  case "$given_port" in
    *[!0-9]*) fail "MODLIGHT_PORT must be a number, e.g. 7636." "MODLIGHT_PORT muss eine Zahl sein, z. B. 7636." ;;
  esac

  command -v docker >/dev/null 2>&1 || fail "Docker is not installed. See https://docs.docker.com/engine/install/" \
                                            "Docker ist nicht installiert. Siehe https://docs.docker.com/engine/install/"
  if docker compose version >/dev/null 2>&1; then COMPOSE="docker compose"
  elif command -v docker-compose >/dev/null 2>&1; then COMPOSE="docker-compose"
  else fail "Docker Compose is missing (the docker-compose-plugin package)." \
            "Docker Compose fehlt (Paket docker-compose-plugin)."
  fi
  docker info >/dev/null 2>&1 || fail "Docker does not answer. Is it running, and may this user use it (root or the docker group)?" \
                                      "Docker antwortet nicht. Läuft es, und darf dieser Benutzer es nutzen (root oder Gruppe docker)?"

  # The folder: given, here when this compose file already runs Modlight, otherwise ./modlight.
  if [ -n "${MODLIGHT_DIR:-}" ]; then dir=$MODLIGHT_DIR
  elif compose_file . >/dev/null; then dir=.
  else dir=./modlight
  fi
  mkdir -p "$dir"
  cd "$dir"
  if ! compose_file . >/dev/null; then
    for f in compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
      [ -f "$f" ] && fail "$(pwd)/$f belongs to something else. Choose another folder with MODLIGHT_DIR=…" \
                          "$(pwd)/$f gehört zu etwas anderem. Wähle mit MODLIGHT_DIR=… einen anderen Ordner."
    done
    say "Fetching docker-compose.yml into $(pwd) …" "Lade docker-compose.yml nach $(pwd) …"
    download "$RAW/docker-compose.yml" docker-compose.yml
  fi

  # The server's language: given now, chosen at an earlier run, or German because this machine is.
  # An English machine says little about who uses it (most servers are), so then it stays open: the
  # box is in English with a line in German, and later the server speaks the language of the app.
  if [ -n "$given_lang" ] || { [ "$LANGUAGE" = de ] && [ -z "$(env_value MODLIGHT_LANG)" ]; }; then
    replace_env MODLIGHT_LANG "$LANGUAGE"
  else
    case "$(env_value MODLIGHT_LANG)" in de) LANGUAGE=de ;; en) LANGUAGE=en ;; esac
  fi
  server_lang=$(env_value MODLIGHT_LANG)
  export MODLIGHT_LANG="$server_lang"

  choose_port

  # The address in your network: the container cannot see it, so it goes into .env as HOST_IP.
  host_ip=${HOST_IP:-$(env_value HOST_IP)}
  [ -n "$host_ip" ] || host_ip=$(private_ip)
  [ -n "$host_ip" ] && set_env HOST_IP "$host_ip"

  say "Fetching the current Modlight server image …" "Lade das aktuelle Image des Modlight-Servers …"
  $COMPOSE pull "$SERVICE" </dev/null
  $COMPOSE up -d </dev/null \
    || fail "Docker could not start the server (see above). If the port is taken, choose another: MODLIGHT_PORT=7640 before sh." \
            "Docker konnte den Server nicht starten (siehe oben). Ist der Port belegt, wähle einen anderen: MODLIGHT_PORT=7640 vor sh."

  say "Waiting for the server to answer …" "Warte, bis der Server antwortet …"
  tries=0
  until $COMPOSE exec -T "$SERVICE" node -e \
      "fetch('http://127.0.0.1:'+(process.env.PORT||8080)+'/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" \
      </dev/null >/dev/null 2>&1; do
    tries=$((tries + 1))
    if [ "$tries" -ge 90 ]; then
      $COMPOSE logs --tail 40 "$SERVICE" </dev/null || true
      fail "The server did not answer within 90 seconds; its log is above." \
           "Der Server hat nach 90 Sekunden nicht geantwortet; sein Log steht oben."
    fi
    sleep 1
  done

  # ModLight Cloud: only when a code is given for this run, so an update does not activate again.
  if [ -n "${MODLIGHT_CLOUD_CODE:-}" ]; then
    say "Activating ModLight Cloud …" "Aktiviere ModLight Cloud …"
    $COMPOSE exec -T -e "MODLIGHT_LANG=$server_lang" "$SERVICE" modlight-cloud "$MODLIGHT_CLOUD_CODE" </dev/null \
      || say "ModLight Cloud was not activated (see above). Later: $COMPOSE exec $SERVICE modlight-cloud <CODE>" \
             "ModLight Cloud wurde nicht aktiviert (siehe oben). Später: $COMPOSE exec $SERVICE modlight-cloud <CODE>"
    # The server starts the tunnel on its next round, within 30 seconds; the box shows the address.
  fi

  # The box, with what only the host knows: its address and the port it publishes.
  published=$($COMPOSE port "$SERVICE" 8080 </dev/null 2>/dev/null | head -n 1 | sed 's/.*://') || published=""
  set -- -e "MODLIGHT_LANG=$server_lang"
  [ -n "$host_ip" ] && set -- "$@" -e "HOST_IP=$host_ip"
  [ -n "$published" ] && set -- "$@" -e "HOST_PORT=$published"
  printf '\n'
  $COMPOSE exec -T "$@" "$SERVICE" modlight-info </dev/null \
    || fail "This server image is older than 0.8.0 and has no modlight-info. Check the image line in the compose file." \
            "Dieses Server-Image ist älter als 0.8.0 und kennt modlight-info nicht. Prüfe die image-Zeile in der Compose-Datei."
  printf '\n'
  say "Show this again:  cd $(pwd) && $COMPOSE exec $SERVICE modlight-info" \
      "Erneut anzeigen:  cd $(pwd) && $COMPOSE exec $SERVICE modlight-info"
  say "New pairing code: cd $(pwd) && $COMPOSE exec $SERVICE modlight-code" \
      "Neuer Kopplungscode: cd $(pwd) && $COMPOSE exec $SERVICE modlight-code"
  say "ModLight Cloud:   cd $(pwd) && $COMPOSE exec $SERVICE modlight-cloud status" \
      "ModLight Cloud:   cd $(pwd) && $COMPOSE exec $SERVICE modlight-cloud status"
}

say() { if [ "$LANGUAGE" = de ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi; }
fail() { say "modlight: $1" "modlight: $2" >&2; exit 1; }

# Prints the compose file in $1 that runs the Modlight server image; fails when there is none.
compose_file() {
  for f in compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
    if [ -f "$1/$f" ] && grep -q 'modlight-server' "$1/$f"; then printf '%s\n' "$f"; return 0; fi
  done
  return 1
}

download() {
  if command -v curl >/dev/null 2>&1; then curl -fsSL "$1" -o "$2"
  elif command -v wget >/dev/null 2>&1; then wget -qO "$2" "$1"
  else fail "Neither curl nor wget is installed." "Weder curl noch wget ist installiert."
  fi
}

# Which port the server gets on this machine. A server that is already installed keeps its port, so
# its address stays the same; a new one gets 7636, or the next free port.
choose_port() {
  file=$(compose_file .)
  # Compose files from before 0.17 publish 8080 itself. Only MODLIGHT_PORT moves them.
  if grep -q '"8080:8080"' "$file"; then
    if [ -n "$given_port" ]; then
      # Also tells the server its port for the box, where this repository's compose file has the line.
      awk '{ sub(/"8080:8080"/, "\"${MODLIGHT_PORT:-7636}:8080\""); print }
           /- MODLIGHT_LANG=/ { print "      - HOST_PORT=${MODLIGHT_PORT:-7636}" }' "$file" > "$file.new"
      cat "$file.new" > "$file" && rm "$file.new"
    else
      say "This server stays on port 8080. To move it to 7636, run this again with MODLIGHT_PORT=7636 before sh, then change the address in the app." \
          "Dieser Server bleibt auf Port 8080. Mit MODLIGHT_PORT=7636 vor sh zieht er beim nächsten Aufruf um; danach änderst du die Adresse in der App."
      return 0
    fi
  fi
  grep -q 'MODLIGHT_PORT' "$file" || return 0
  port=${given_port:-$(env_value MODLIGHT_PORT)}
  if [ -z "$port" ]; then
    port=7636
    # Running already, so 7636 is taken by this very server.
    if [ -z "$($COMPOSE ps -q "$SERVICE" </dev/null 2>/dev/null || true)" ]; then
      while port_taken "$port" && [ "$port" -lt 7656 ]; do port=$((port + 1)); done
      [ "$port" = 7636 ] || say "Port 7636 is taken on this machine, so the server gets $port." \
                                "Port 7636 ist auf diesem Rechner belegt, der Server bekommt $port."
    fi
  fi
  replace_env MODLIGHT_PORT "$port"
  export MODLIGHT_PORT="$port"
}

# Whether something listens on port $1: asked of the system, and of Docker, whose published ports
# the system does not always show. Nothing to ask with counts as free; Docker then says so itself.
port_taken() {
  { ss -ltn 2>/dev/null || netstat -an 2>/dev/null | grep -i listen; } | grep -Eq "[:.]$1[[:space:]]" && return 0
  docker ps --format '{{.Ports}}' 2>/dev/null | grep -Eq "[:]$1->" && return 0
  return 1
}

env_value() { [ -f .env ] && sed -n "s/^$1=//p" .env | tail -n 1 || true; }

# Adds KEY=value to .env unless KEY is there already: what someone set by hand stays.
set_env() {
  if [ -f .env ] && grep -q "^$1=" .env; then return 0; fi
  printf '%s=%s\n' "$1" "$2" >> .env
}

# Sets KEY=value in .env, whatever it was before.
replace_env() {
  if [ -f .env ] && grep -q "^$1=" .env; then
    sed "s|^$1=.*|$1=$2|" .env > .env.new && cat .env.new > .env && rm .env.new
  else
    printf '%s=%s\n' "$1" "$2" >> .env
  fi
}

# The address this machine uses towards the internet, when it is a private one (10/8,
# 172.16/12, 192.168/16): a public address would be offered as plain http, which the app refuses.
private_ip() {
  ip=$( (ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "src") { print $(i + 1); exit }}') || true)
  [ -n "$ip" ] || ip=$( (hostname -I 2>/dev/null | awk '{print $1}') || true)
  case "$ip" in
    10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) printf '%s\n' "$ip" ;;
  esac
}

LANGUAGE=en
main "$@"
