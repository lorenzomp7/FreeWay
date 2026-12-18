#!/usr/bin/env bash
# Prova di scripts/controlla_segreti.py in repo temporanee.
# Le chiavi finte nascono solo a runtime (per concatenazione): questo file non
# contiene nessun modello e passa il controllo della repo.
set -u

QUI="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$QUI/scripts/controlla_segreti.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ERRORI=0

ripeti() { printf "$1%.0s" $(seq 1 "$2"); }

nuova_repo() {
  rm -rf "$TMP/r" && mkdir -p "$TMP/r/scripts" "$TMP/r/lib"
  (cd "$TMP/r" && git init -q && git config user.email t@t && git config user.name t)
  cp "$SCRIPT" "$TMP/r/scripts/controlla_segreti.py"
}

esegui() { (cd "$TMP/r" && python3 scripts/controlla_segreti.py 2>&1); }
aggiungi() { (cd "$TMP/r" && git add -A && git -c commit.gpgsign=false commit -q -m p); }

ok() { echo "ok   - $1"; }
ko() { echo "FAIL - $1"; ERRORI=$((ERRORI + 1)); }

# attende(descrizione, uscita attesa, testo atteso nell'output o "", valore che NON deve comparire)
controlla() {
  local desc="$1" atteso="$2" testo="$3" vietato="$4" out code
  out="$(esegui)"; code=$?
  if [ "$code" -ne "$atteso" ]; then ko "$desc (uscita $code, attesa $atteso): $out"; return; fi
  if [ -n "$testo" ] && ! grep -qF -- "$testo" <<<"$out"; then ko "$desc (manca «$testo» nell'output): $out"; return; fi
  if [ -n "$vietato" ] && grep -qF -- "$vietato" <<<"$out"; then ko "$desc (il valore finto compare nell'output)"; return; fi
  ok "$desc"
}

# Prova di un tipo: scrive il valore in lib/prova.txt
tipo() {
  local nome="$1" valore="$2"
  nuova_repo
  printf 'riga di prova\n%s\n' "$valore" > "$TMP/r/lib/prova.txt"
  aggiungi
  controlla "rileva: $nome" 1 "$nome" "$valore"
}

A35="$(ripeti A 35)"
HEX64="$(ripeti a 64)"
HEX32="$(ripeti b 32)"
AL36="$(ripeti Z 36)"
AL40="$(ripeti Q 40)"
AL30="$(ripeti k 30)"

tipo "chiave privata" "-----BEGIN ""RSA PRIVATE KEY-----"
tipo "chiave privata" "-----BEGIN ""OPENSSH PRIVATE KEY-----"
tipo "token GitHub" "gh""p_${AL36}"
tipo "token GitHub" "github""_pat_$(ripeti B 30)"
tipo "chiave OpenAI" "sk""-proj-$(ripeti C 30)"
tipo "chiave OpenRouter" "sk""-or-v1-${HEX64}"
tipo "chiave xAI" "xa""i-${AL40}"
tipo "chiave Google" "AI""za${A35}"
tipo "service account" '"private_''key": "-----BE''GIN PRIVATE KEY-----'
tipo "chiave openrouteservice" "5b3ce3597851110001cf""6248${HEX32}"
tipo "chiave openrouteservice" "eyJvcmci""Oi$(ripeti D 24)"
tipo "chiave HERE" "HERE_API""_KEY=${AL30}"
tipo "chiave HERE" "https://x.example/v8?api""Key=${AL30}"
tipo "chiave TomTom" "TOMTOM""_KEY=${HEX32}"
tipo "chiave TomTom" "https://api.tomtom.com/x?ke""y=${HEX32}"
tipo "chiave CARTO" "CARTO""_KEY=${AL30}"

# Il riscontro mostra il riga e al massimo 4 caratteri
nuova_repo
printf 'x\n%s\n' "AI""za${A35}" > "$TMP/r/lib/prova.txt"; aggiungi
controlla "indica percorso e riga" 1 "lib/prova.txt:2:" ""

# Repo pulita e forme che non sono chiavi
nuova_repo
cat > "$TMP/r/lib/ok.txt" <<'X'
env: ORS_API_KEY: ${{ secrets.ORS_API_KEY }}
printf 'HERE_API_KEY=%s\n' "$HERE_API_KEY"
HERE_API_KEY: 'chiave-here-segreta'
apiKey: key,
HERE_API_KEY=...
X
aggiungi
controlla "repo pulita" 0 "Nessuna chiave nei" ""

# La repo attuale è pulita
out="$(cd "$QUI" && python3 scripts/controlla_segreti.py 2>&1)"; code=$?
if [ "$code" -eq 0 ]; then ok "la repo attuale è pulita"; else ko "la repo attuale non è pulita: $out"; fi

# Eccezione dichiarata: vale solo per quel file e quel tipo
nuova_repo
mkdir -p "$TMP/r/lib"
printf 'apiKey: %s\n' "AI""za${A35}" > "$TMP/r/lib/firebase_options.dart"; aggiungi
controlla "eccezione dichiarata: Google in firebase_options.dart" 0 "" ""
printf 'apiKey: %s\n' "AI""za${A35}" > "$TMP/r/lib/altro.dart"; aggiungi
controlla "la stessa chiave in un altro file" 1 "lib/altro.dart" ""
nuova_repo
printf '%s\n' "5b3ce3597851110001cf""6248${HEX32}" > "$TMP/r/lib/firebase_options.dart"; aggiungi
controlla "un altro tipo in firebase_options.dart" 1 "chiave openrouteservice" ""

# Esclude sé stesso, file non tracciati e file binari
nuova_repo
printf '# "AI""za%s"\n' "${A35}" >> "$TMP/r/scripts/controlla_segreti.py"; aggiungi
controlla "lo script esclude sé stesso" 0 "" ""
nuova_repo
printf '%s\n' "AI""za${A35}" > "$TMP/r/lib/nontracciato.txt"
controlla "file non tracciato ignorato" 0 "" ""
nuova_repo
printf 'a\0b %s\n' "AI""za${A35}" > "$TMP/r/lib/bin.dat"; aggiungi
controlla "file binario ignorato" 0 "" ""
nuova_repo
printf 'x\n' > "$TMP/r/lib/sparito.txt"; aggiungi; rm "$TMP/r/lib/sparito.txt"
controlla "file tracciato ma sparito dal disco ignorato" 0 "" ""

# QA: casi limite
# service account in un JSON su più righe (type e private_key su righe diverse)
nuova_repo
printf '{\n  "type": "service_''account",\n  "project_id": "x",\n  "private_''key": "x"\n}\n' > "$TMP/r/lib/sa.json"; aggiungi
controlla "service account su più righe" 1 "service account" ""
# chiavi con virgolette, in YAML, in JSON e in un URL di CARTO
tipo "chiave HERE" "{\"api""Key\" : \"${AL30}\"}"
tipo "chiave HERE" "export HERE_API""_KEY='${AL30}'"
tipo "chiave CARTO" "https://basemaps.cartocdn.com/x/{z}.png?ke""y=${AL30}"
tipo "chiave openrouteservice" "ORS_API_KEY: 5b3ce3597851110001cf""6248${HEX32}"
# più chiavi: si elencano tutte, ognuna con la sua riga
nuova_repo
printf 'a\n%s\nb\n%s\n' "AI""za${A35}" "gh""p_${AL36}" > "$TMP/r/lib/due.txt"; aggiungi
out="$(esegui)"
if grep -q "due.txt:2:" <<<"$out" && grep -q "due.txt:4:" <<<"$out"; then ok "più riscontri nello stesso file"; else ko "più riscontri: $out"; fi
# segnaposto e valori troppo corti non sono chiavi
nuova_repo
cat > "$TMP/r/lib/segnaposto.txt" <<'X'
HERE_API_KEY: ${{ secrets.HERE_API_KEY }}
TOMTOM_KEY: ${{ secrets.TOMTOM_KEY }}
CARTO_KEY="$CARTO_KEY"
ORS_API_KEY=
apiKey: 'abc123'
X
aggiungi
controlla "segnaposto e valori corti non sono chiavi" 0 "Nessuna chiave nei" ""
# un nome di file con spazi e accenti viene letto
nuova_repo
printf '%s\n' "AI""za${A35}" > "$TMP/r/lib/file con spazi è.txt"; aggiungi
controlla "nome di file con spazi e accenti" 1 "file con spazi è.txt" ""

# --radice (su una repo pulita)
nuova_repo; printf 'x\n' > "$TMP/r/lib/a.txt"; aggiungi
out="$(python3 "$SCRIPT" --radice "$TMP/r" 2>&1)"; code=$?
if [ "$code" -eq 0 ]; then ok "--radice"; else ko "--radice: $out"; fi

if [ "$ERRORI" -ne 0 ]; then echo "$ERRORI prove fallite"; exit 1; fi
echo "Tutte le prove sono riuscite."
