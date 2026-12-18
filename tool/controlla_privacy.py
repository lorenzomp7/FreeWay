#!/usr/bin/env python3
"""Controlla la pagina privacy di FreeWay (voce 106). Solo libreria standard.

Uso:
  python3 tool/controlla_privacy.py web/privacy/index.html
  python3 tool/controlla_privacy.py --url https://lorenzomp7.github.io/FreeWay/privacy/

Esce con 1 e l'elenco di cosa manca.
"""
import re
import sys
import urllib.request

EMAIL = "lorenzomainettipm@gmail.com"
PAROLE = ["Garante", "Firebase", "HERE", "Oracle", "Render"]


def leggi_url(url):
    with urllib.request.urlopen(url, timeout=20) as risposta:
        if risposta.status != 200:
            raise RuntimeError(f"{url} risponde {risposta.status}")
        return risposta.read().decode("utf-8")


def controlla(html):
    errori = []
    split = html.find('<section lang="en"')
    if split < 0:
        return ["manca la sezione inglese (<section lang=\"en\">)"]
    it, en = html[:split], html[split:]
    if html.count(EMAIL) < 2 or EMAIL not in it or EMAIL not in en:
        errori.append(f"l'email {EMAIL} deve comparire in italiano e in inglese")
    if not re.search(r"In vigore dal\s+\d{1,2}\s+\w+\s+\d{4}", it):
        errori.append("manca «In vigore dal» seguito da una data")
    if not re.search(r"Effective date\s+\d{1,2}\s+\w+\s+\d{4}", en):
        errori.append("manca «Effective date» seguito da una data")
    for parte, titolo, nome in ((it, "In breve", "italiano"), (en, "In short", "inglese")):
        h2 = re.search(r"<h2[^>]*>(.*?)</h2>", parte, re.S)
        if not h2 or titolo not in h2.group(1):
            errori.append(f"in {nome} il primo h2 deve essere «{titolo}»")
    for parola in PAROLE:
        if parola not in html:
            errori.append(f"manca «{parola}»")
    return errori


def main(argv):
    try:
        if len(argv) == 3 and argv[1] == "--url":
            html = leggi_url(argv[2])
        elif len(argv) == 2:
            with open(argv[1], encoding="utf-8") as f:
                html = f.read()
        else:
            print(__doc__)
            return 2
    except Exception as e:  # rete, file mancante
        print(f"Impossibile leggere la pagina: {e}")
        return 1
    errori = controlla(html)
    if errori:
        print("Pagina privacy non valida:")
        for e in errori:
            print(f"- {e}")
        return 1
    print("Pagina privacy ok")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
