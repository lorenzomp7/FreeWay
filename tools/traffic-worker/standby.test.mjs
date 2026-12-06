// Test della staffetta (standby.mjs): node --test tools/traffic-worker/standby.test.mjs
// Solo la logica; il controllo vero della VM è in server.test.mjs.
import test from 'node:test';
import assert from 'node:assert/strict';

import { STANDBY_DEFAULTS, Standby } from './standby.mjs';

test('Standby: entra dopo downMs di errori di fila ed esce dopo upMs di risposte di fila', () => {
  const s = new Standby({ downMs: 1000, upMs: 500 });
  assert.equal(s.active, false);
  assert.equal(s.check(true, 0), null, 'principale su: niente');
  assert.equal(s.check(false, 100), null, 'primo errore');
  assert.equal(s.check(false, 900), null, 'giù da 800 ms');
  assert.equal(s.check(true, 950), null, 'una risposta azzera il conto');
  assert.equal(s.check(false, 1000), null);
  assert.equal(s.check(false, 1999), null);
  assert.equal(s.check(false, 2000), 'take', 'giù da 1000 ms di fila');
  assert.equal(s.active, true);
  assert.equal(s.check(false, 3000), null, 'già attiva');
  assert.equal(s.check(true, 3100), null, 'prima risposta');
  assert.equal(s.check(false, 3200), null, 'un errore azzera il conto delle risposte');
  assert.equal(s.check(true, 3300), null);
  assert.equal(s.check(true, 3799), null);
  assert.equal(s.check(true, 3800), 'release', 'su da 500 ms di fila');
  assert.equal(s.active, false);
  const st = s.stats();
  assert.equal(st.takes, 1);
  assert.equal(st.releases, 1);
  assert.equal(st.checks, 13);
  assert.equal(st.lastCheck, 3800);
  assert.equal(st.lastOk, 3800);
  assert.equal(st.okSince, 3300);
  assert.equal(st.failSince, null);
});

test('Standby: valori predefiniti di FreeWay, valori dalle variabili e valori non validi', () => {
  assert.deepEqual(new Standby().o, { checkMs: 30000, downMs: 60000, upMs: 120000, timeoutMs: 10000 });
  assert.deepEqual(new Standby().o, { ...STANDBY_DEFAULTS });
  // Le variabili d'ambiente arrivano come stringhe.
  const env = new Standby({ checkMs: '50', downMs: '200', upMs: '0', timeoutMs: '300' });
  assert.deepEqual(env.o, { checkMs: 50, downMs: 200, upMs: 0, timeoutMs: 300 });
  const bad = new Standby({ downMs: 'x', upMs: -1, checkMs: '', timeoutMs: undefined });
  assert.deepEqual(bad.o, { ...STANDBY_DEFAULTS });
  assert.equal(bad.check(false, NaN), null, 'ora non finita ignorata');
  assert.equal(bad.check(false, Infinity), null);
  assert.equal(bad.checks, 0, 'e non contata');
  assert.equal(bad.lastCheck, null);
});

test('Standby: stats ha solo stato e orari', () => {
  const s = new Standby();
  assert.deepEqual(s.stats(), {
    active: false,
    checks: 0,
    lastCheck: null,
    lastOk: null,
    failSince: null,
    okSince: null,
    takes: 0,
    releases: 0,
  });
  s.check(false, 10);
  assert.deepEqual(Object.keys(s.stats()), [
    'active',
    'checks',
    'lastCheck',
    'lastOk',
    'failSince',
    'okSince',
    'takes',
    'releases',
  ]);
});
