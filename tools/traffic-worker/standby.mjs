// Staffetta di HERE e TomTom fra il server principale (VM Oracle) e quello di
// riserva (Render), come la staffetta di aisstream di BoatRadar (standby.js).
//
// Su Render il disco è temporaneo: i contatori dei tetti ripartono a ogni
// sonno o riavvio, e chiunque conosca l'indirizzo pubblico di Render potrebbe
// svegliarlo e spendere la quota di HERE anche con la VM accesa. Per questo la
// riserva usa HERE e TomTom solo quando il principale non risponde da downMs,
// e li lascia quando il principale risponde di nuovo da upMs.
//
// Qui c'è solo la logica, senza timer né rete: server.mjs controlla la /health
// della VM ogni checkMs e chiama check(ok, now) dopo ogni controllo; worker.mjs
// legge active per decidere se servire le richieste HERE e TomTom.

/** Tempi predefiniti di FreeWay, in millisecondi. */
export const STANDBY_DEFAULTS = Object.freeze({
  checkMs: 30000, // ogni quanto si controlla il principale
  downMs: 60000, // principale giù da 1 min → la riserva risponde con HERE e TomTom
  upMs: 120000, // principale di nuovo su da 2 min → la riserva torna in attesa
  timeoutMs: 10000, // tempo massimo di un controllo
});

export class Standby {
  /**
   * [opts] ha gli stessi nomi di STANDBY_DEFAULTS. Valgono anche le stringhe
   * numeriche (le variabili STANDBY_*); un valore mancante, vuoto, non
   * numerico o negativo lascia quello predefinito.
   */
  constructor(opts = {}) {
    const o = { ...STANDBY_DEFAULTS };
    for (const k of Object.keys(STANDBY_DEFAULTS)) {
      const v = Number(opts[k]);
      if (opts[k] != null && opts[k] !== '' && Number.isFinite(v) && v >= 0) o[k] = v;
    }
    this.o = o;
    this.active = false; // true = la riserva risponde con HERE e TomTom
    this.okSince = null; // primo controllo riuscito di fila
    this.failSince = null; // primo controllo fallito di fila
    this.checks = 0;
    this.lastCheck = null;
    this.lastOk = null;
    this.takes = 0;
    this.releases = 0;
  }

  /**
   * [ok] = il principale ha risposto bene; [now] in millisecondi (un valore
   * non finito si ignora e non si conta). Restituisce 'take' (la riserva
   * comincia a rispondere), 'release' (torna in attesa) o null.
   */
  check(ok, now) {
    if (!Number.isFinite(now)) return null;
    this.checks++;
    this.lastCheck = now;
    if (ok) {
      this.lastOk = now;
      this.failSince = null;
      if (this.okSince == null) this.okSince = now;
      if (this.active && now - this.okSince >= this.o.upMs) {
        this.active = false;
        this.releases++;
        return 'release';
      }
      return null;
    }
    this.okSince = null;
    if (this.failSince == null) this.failSince = now;
    if (!this.active && now - this.failSince >= this.o.downMs) {
      this.active = true;
      this.takes++;
      return 'take';
    }
    return null;
  }

  /** Stato e orari per /health: nessun indirizzo, nessuna chiave. */
  stats() {
    return {
      active: this.active,
      checks: this.checks,
      lastCheck: this.lastCheck,
      lastOk: this.lastOk,
      failSince: this.failSince,
      okSince: this.okSince,
      takes: this.takes,
      releases: this.releases,
    };
  }
}
