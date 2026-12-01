#!/usr/bin/env bash
# Eseguito sulla VM dal workflow «Deploy backend» di FreeWay: prepara la VM se
# serve, ricostruisce e avvia SOLO il container di FreeWay e pubblica SOLO il
# suo indirizzo su Caddy. Non tocca i container né i file degli altri progetti.
set -euo pipefail
APP=freeway
DIR="/opt/apps/$APP"
SITE="/opt/caddy/sites/$APP.caddy"

bash "$DIR/deploy/bootstrap.sh"
cd "$DIR"
sudo docker compose -p "$APP" -f deploy/compose.yml up -d --build --remove-orphans

# Il file Caddy di FreeWay entra solo se la configurazione resta valida:
# altrimenti si rimette quello di prima e Caddy continua come prima.
backup=""
if [ -f "$SITE" ]; then backup="$(mktemp)"; sudo cp "$SITE" "$backup"; fi
sudo install -m 644 deploy/site.caddy "$SITE"
if ! sudo docker exec caddy caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
  echo "Configurazione Caddy non valida: rimetto quella di prima." >&2
  if [ -n "$backup" ]; then sudo install -m 644 "$backup" "$SITE"; else sudo rm -f "$SITE"; fi
  exit 1
fi
sudo docker exec caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile
sudo docker compose -p "$APP" -f deploy/compose.yml ps
