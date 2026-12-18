// Punto 95: HERE e TomTom rispondono solo a chi è stato approvato da un
// amministratore. Lo stato sta in Firestore (utenti/{uid}, scritto dall'app);
// qui si legge con l'API REST usando il token dell'utente stesso, quindi
// valgono le stesse regole dell'app (firestore.rules): ognuno legge il proprio
// documento e il proprio amministratori/{uid}. Nessuna chiave di servizio.

import { AuthError } from './auth.mjs';

export const APPROVAL_TTL_MS = 10 * 60 * 1000;
export const APPROVAL_MAX_ENTRIES = 5000;
const TIMEOUT_MS = 5000;

const cache = new Map(); // uid -> { ok, until }

/** Dimentica gli esiti in memoria (solo per i test). */
export function resetApprovalCache() {
  cache.clear();
}

async function readDocument(path, token, projectId, fetchFn) {
  const url =
    `https://firestore.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/databases/(default)/documents/${path}`;
  let response;
  try {
    response = await fetchFn(url, {
      headers: { Authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
  } catch {
    throw new AuthError(503, 'Accesso non verificabile');
  }
  if (response.status === 404) return null;
  if (!response.ok) throw new AuthError(503, 'Accesso non verificabile');
  try {
    return await response.json();
  } catch {
    throw new AuthError(503, 'Accesso non verificabile');
  }
}

/**
 * true se la persona è approvata (utenti/{uid}.stato == 'approvato') o è
 * amministratore (amministratori/{uid}); false se non lo è ('in_attesa',
 * 'rifiutato' o nessun documento). Se Firestore non risponde lancia
 * AuthError(503) e non memorizza nulla. L'esito resta in memoria 10 minuti.
 */
export async function checkApproval(uid, token, projectId, { fetchFn = fetch, now = Date.now() } = {}) {
  const hit = cache.get(uid);
  if (hit && hit.until > now) return hit.ok;

  const user = await readDocument(`utenti/${encodeURIComponent(uid)}`, token, projectId, fetchFn);
  let ok = user?.fields?.stato?.stringValue === 'approvato';
  if (!ok) {
    ok = (await readDocument(`amministratori/${encodeURIComponent(uid)}`, token, projectId, fetchFn)) !== null;
  }

  cache.delete(uid);
  cache.set(uid, { ok, until: now + APPROVAL_TTL_MS });
  while (cache.size > APPROVAL_MAX_ENTRIES) cache.delete(cache.keys().next().value);
  return ok;
}
