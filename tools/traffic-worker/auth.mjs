// Accesso obbligatorio: il Worker risponde solo a chi ha fatto l'accesso a
// FreeWay con un account (email o Google). L'app manda il token di Firebase
// Authentication nell'intestazione «Authorization: Bearer <token>»; qui se ne
// controllano firma (chiavi pubbliche di Google), progetto e scadenza, come
// descritto nella guida «Verify ID tokens using a third-party JWT library» di
// Firebase. Gli account anonimi (vecchi ospiti) non bastano.

export const JWKS_URL =
  'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';

export class AuthError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

let cached = null; // { keys: Map<kid, CryptoKey>, expires: ms }

/** Dimentica le chiavi in memoria (solo per i test). */
export function resetKeyCache() {
  cached = null;
}

function bytesFromBase64Url(text) {
  let s = String(text).replace(/-/g, '+').replace(/_/g, '/');
  while (s.length % 4) s += '=';
  const bin = atob(s);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

function jsonPart(part) {
  return JSON.parse(new TextDecoder().decode(bytesFromBase64Url(part)));
}

/** Chiavi pubbliche di Google, tenute per il tempo indicato da max-age. */
export async function googleKeys(fetchFn = fetch, now = Date.now()) {
  if (cached && cached.expires > now) return cached.keys;
  const response = await fetchFn(JWKS_URL);
  if (!response.ok) throw new AuthError(503, 'Chiavi di Google non disponibili');
  const maxAge = Number(/max-age=(\d+)/.exec(response.headers.get('Cache-Control') ?? '')?.[1] ?? 3600);
  const { keys = [] } = await response.json();
  const map = new Map();
  for (const jwk of keys) {
    if (!jwk.kid) continue;
    map.set(
      jwk.kid,
      await crypto.subtle.importKey('jwk', jwk, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']),
    );
  }
  cached = { keys: map, expires: now + maxAge * 1000 };
  return map;
}

/** Il token dopo «Bearer», o null. */
export function bearerToken(request) {
  const match = /^Bearer\s+(\S+)$/.exec(request.headers.get('Authorization') ?? '');
  return match ? match[1] : null;
}

/**
 * Controlla un token di Firebase e restituisce { uid }. Lancia AuthError con
 * 401 (token assente, non valido o scaduto) o 403 (account anonimo).
 */
export async function verifyIdToken(token, projectId, { keys, now = Date.now() }) {
  if (!token) throw new AuthError(401, 'Accesso richiesto');
  if (!projectId) throw new AuthError(503, 'Progetto Firebase non configurato');
  const parts = String(token).split('.');
  if (parts.length !== 3) throw new AuthError(401, 'Token non valido');
  let header;
  let payload;
  try {
    header = jsonPart(parts[0]);
    payload = jsonPart(parts[1]);
  } catch {
    throw new AuthError(401, 'Token non valido');
  }
  if (header.alg !== 'RS256' || typeof header.kid !== 'string') throw new AuthError(401, 'Token non valido');
  const key = keys.get(header.kid);
  if (!key) throw new AuthError(401, 'Token non valido');
  let valid = false;
  try {
    valid = await crypto.subtle.verify(
      'RSASSA-PKCS1-v1_5',
      key,
      bytesFromBase64Url(parts[2]),
      new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
    );
  } catch {
    valid = false;
  }
  if (!valid) throw new AuthError(401, 'Token non valido');
  const seconds = Math.floor(now / 1000);
  const skew = 60;
  if (payload.aud !== projectId || payload.iss !== `https://securetoken.google.com/${projectId}`) {
    throw new AuthError(401, 'Token di un altro progetto');
  }
  if (!(payload.exp > seconds)) throw new AuthError(401, 'Token scaduto');
  if (!(payload.iat <= seconds + skew) || !(payload.auth_time <= seconds + skew)) {
    throw new AuthError(401, 'Token non valido');
  }
  if (typeof payload.sub !== 'string' || payload.sub.length === 0 || payload.sub.length > 128) {
    throw new AuthError(401, 'Token non valido');
  }
  if (payload.firebase?.sign_in_provider === 'anonymous') {
    throw new AuthError(403, 'Serve un account con email o Google');
  }
  return { uid: payload.sub };
}
