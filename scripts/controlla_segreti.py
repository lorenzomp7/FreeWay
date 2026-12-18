#!/usr/bin/env python3
"""Controlla che nei file tracciati da git non ci siano chiavi scritte per sbaglio.

A cosa serve: le chiavi vere stanno nei secret di GitHub; se una finisce in un
file della repo (pubblica) resta visibile a tutti. Lo script legge i file
tracciati (`git ls-files`) e fallisce (uscita 1) se trova chiavi private, token
GitHub, chiavi OpenAI, OpenRouter, xAI e Google, service account e le chiavi
dei servizi di Lorenzo (openrouteservice, HERE, TomTom, CARTO).

Solo libreria standard. Lo script è identico in tutte le repo: modelli comuni
più le chiavi dei servizi di Lorenzo. Un modello non si toglie mai: se un file
è un falso positivo si dichiara un'eccezione.

Come aggiungere un'eccezione: una riga in ECCEZIONI con file, tipo di chiave e
il motivo. Un'eccezione vale solo per quel file e per quel tipo.

Uso: python3 scripts/controlla_segreti.py [--radice DIR]
Nei messaggi compaiono al massimo i primi 4 caratteri della chiave (i log
delle Actions sono pubblici).
"""

import argparse
import os
import re
import subprocess
import sys

QUESTO_FILE = "scripts/controlla_segreti.py"

# (nome del tipo, espressione regolare). Compilate una volta sola.
MODELLI = [
    ("chiave privata", r"-----BEGIN (?:RSA |EC |DSA |OPENSSH |ENCRYPTED |PGP )?PRIVATE KEY(?: BLOCK)?-----", 0),
    ("token GitHub", r"\bghp_[A-Za-z0-9]{36}\b", 0),
    ("token GitHub", r"\bgithub_pat_[A-Za-z0-9_]{22,}", 0),
    # sk-or- ha il suo modello
    ("chiave OpenAI", r"\bsk-(?!or-)(?:proj-|svcacct-|admin-)?[A-Za-z0-9_-]{20,}", 0),
    ("chiave OpenRouter", r"\bsk-or-v1-[0-9a-f]{64}\b", 0),
    ("chiave xAI", r"\bxai-[A-Za-z0-9]{40,}\b", 0),
    ("chiave Google", r"\bAIza[0-9A-Za-z_-]{35}\b", 0),
    ("service account", r"\"private_key\"\s*:\s*\"-----BEGIN", 0),
    ("chiave openrouteservice", r"\b5b3ce3597851110001cf6248[0-9a-f]{32}\b", 0),
    ("chiave openrouteservice", r"\beyJvcmciOi[A-Za-z0-9+/=_-]{20,}", 0),
    # HERE, TomTom e CARTO non hanno un prefisso: si riconoscono dal contesto
    # (nome della variabile o indirizzo). `...`, `%s` e `${{ secrets.X }}` non
    # corrispondono.
    # (?!AIza): un valore che inizia così è una chiave Google, già coperta sopra
    ("chiave HERE", r"\b(?:HERE_API_KEY|apiKey)\b[\"']?\s*[:=]\s*[\"']?(?!AIza)[A-Za-z0-9_-]{30,}", re.I),
    ("chiave TomTom", r"\bTOMTOM_KEY\b[\"']?\s*[:=]\s*[\"']?[A-Za-z0-9]{32}\b", re.I),
    ("chiave TomTom", r"api\.tomtom\.com\S*[?&]key=[A-Za-z0-9]{32}\b", 0),
    ("chiave CARTO", r"\bCARTO_KEY\b[\"']?\s*[:=]\s*[\"']?[A-Za-z0-9_.-]{20,}", re.I),
    ("chiave CARTO", r"basemaps\.cartocdn\.com\S*[?&]key=[A-Za-z0-9_.-]{20,}", 0),
]
COMPILATI = [(nome, re.compile(modello, flag)) for nome, modello, flag in MODELLI]

# Un service account di Google ha "type": "service_account" e "private_key"
# nello stesso file.
SA_TIPO = re.compile(r"\"type\"\s*:\s*\"service_account\"")
SA_CHIAVE = re.compile(r"\"private_key\"")

# (file, tipo, motivo)
ECCEZIONI = [
    (
        "lib/firebase_options.dart",
        "chiave Google",
        "apiKey di Firebase: è pubblica per come funziona Firebase; la protezione "
        "è nelle regole di Firestore e in App Check",
    ),
]


def file_tracciati(radice):
    risultato = subprocess.run(
        ["git", "ls-files", "-z"], cwd=radice, capture_output=True, check=True
    )
    return [p.decode("utf-8", "surrogateescape") for p in risultato.stdout.split(b"\0") if p]


def leggi(radice, percorso):
    """Testo del file, o None se è binario o non c'è più sul disco."""
    try:
        with open(os.path.join(radice, percorso), "rb") as f:
            dati = f.read()
    except OSError:
        return None
    if b"\0" in dati[:8192]:
        return None
    return dati.decode("utf-8", "replace")


def ammesso(percorso, tipo):
    return any(p == percorso and t == tipo for p, t, _ in ECCEZIONI)


def controlla(radice):
    """Elenco di (percorso, riga, tipo, inizio) e numero di file letti."""
    trovati = []
    letti = 0
    for percorso in file_tracciati(radice):
        if percorso == QUESTO_FILE:
            continue
        testo = leggi(radice, percorso)
        if testo is None:
            continue
        letti += 1
        righe = testo.splitlines()
        for numero, riga in enumerate(righe, 1):
            for tipo, modello in COMPILATI:
                if ammesso(percorso, tipo):
                    continue
                m = modello.search(riga)
                if m:
                    # Solo l'ultima parola del riscontro (la chiave), 4 caratteri.
                    chiave = re.split(r"[\s:=\"'?&]+", m.group(0))[-1]
                    trovati.append((percorso, numero, tipo, chiave[:4]))
        if not ammesso(percorso, "service account") and SA_TIPO.search(testo) and SA_CHIAVE.search(testo):
            numero = next((i for i, r in enumerate(righe, 1) if SA_TIPO.search(r)), 1)
            if not any(t[0] == percorso and t[2] == "service account" for t in trovati):
                trovati.append((percorso, numero, "service account", ""))
    return trovati, letti


def main():
    parser = argparse.ArgumentParser(description="Cerca chiavi nei file tracciati da git.")
    parser.add_argument("--radice", default=".", help="cartella della repo (predefinita: quella corrente)")
    args = parser.parse_args()
    trovati, letti = controlla(args.radice)
    if not trovati:
        print(f"Nessuna chiave nei {letti} file tracciati.")
        return 0
    for percorso, riga, tipo, inizio in trovati:
        mostra = f" ({inizio}…)" if inizio else ""
        print(f"{percorso}:{riga}: {tipo}{mostra}")
    print(
        f"Trovate {len(trovati)} possibili chiavi. Toglile dal file (e rigenerale se "
        "sono vere); se è un falso positivo aggiungi un'eccezione motivata in "
        "scripts/controlla_segreti.py.",
        file=sys.stderr,
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())
