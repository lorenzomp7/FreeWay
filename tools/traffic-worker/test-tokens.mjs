// Token di Firebase finti per i test: una coppia di chiavi RSA creata al
// momento, le «chiavi di Google» con la parte pubblica e token firmati con
// quella privata. Nessuna chiave vera.

import { JWKS_URL } from './auth.mjs';

export const PROJECT = 'progetto-di-prova';

const pair = await crypto.subtle.generateKey(
  { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
  true,
  ['sign', 'verify'],
);
const other = await crypto.subtle.generateKey(
  { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
  true,
  ['sign', 'verify'],
);

export const jwks = {
  keys: [{ ...(await crypto.subtle.exportKey('jwk', pair.publicKey)), kid: 'chiave-1', alg: 'RS256', use: 'sig' }],
};

const b64url = (bytes) =>
  btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const part = (obj) => b64url(new TextEncoder().encode(JSON.stringify(obj)));

/** Token firmato; [claims] e [header] cambiano i campi predefiniti. */
export async function token(claims = {}, { header = {}, wrongKey = false } = {}) {
  const now = Math.floor(Date.now() / 1000);
  const body = {
    iss: `https://securetoken.google.com/${PROJECT}`,
    aud: PROJECT,
    sub: 'utente-1',
    iat: now - 10,
    auth_time: now - 10,
    exp: now + 3600,
    firebase: { sign_in_provider: 'password' },
    ...claims,
  };
  const head = { alg: 'RS256', kid: 'chiave-1', typ: 'JWT', ...header };
  const unsigned = `${part(head)}.${part(body)}`;
  const signature = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    (wrongKey ? other : pair).privateKey,
    new TextEncoder().encode(unsigned),
  );
  return `${unsigned}.${b64url(signature)}`;
}

/** Risposta finta all'indirizzo delle chiavi di Google. */
export function jwksResponse(url) {
  if (String(url) !== JWKS_URL) return null;
  return new Response(JSON.stringify(jwks), { headers: { 'Cache-Control': 'public, max-age=3600' } });
}

/**
 * Risposta finta di Firestore (lettura REST di un documento) agli indirizzi
 * di utenti/{uid} e amministratori/{uid}; null per ogni altro indirizzo.
 * [utenti] è {uid: stato}: chi non c'è risponde 404; senza [utenti] ogni
 * persona è approvata. [amministratori] è l'elenco degli uid amministratori.
 */
export function firestoreResponse(url, { utenti = null, amministratori = [] } = {}) {
  const prefix = `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents/`;
  const u = String(url);
  if (!u.startsWith(prefix)) return null;
  const [collection, uid] = u.slice(prefix.length).split('/').map(decodeURIComponent);
  if (collection === 'utenti') {
    const stato = utenti === null ? 'approvato' : utenti[uid];
    if (stato) return new Response(JSON.stringify({ fields: { stato: { stringValue: stato } } }), { status: 200 });
  }
  if (collection === 'amministratori' && amministratori.includes(uid)) {
    return new Response(JSON.stringify({ fields: {} }), { status: 200 });
  }
  return new Response('{"error":{"code":404}}', { status: 404 });
}
