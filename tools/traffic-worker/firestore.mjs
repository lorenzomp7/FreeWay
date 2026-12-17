// Firestore dal server delle foto (foto.mjs), via REST e con il token di
// accesso della persona che chiede: nessuna chiave di servizio. Le regole di
// firestore.rules decidono cosa si può leggere e scrivere, come per l'app.

/** Indirizzo base dei documenti del progetto [projectId]. */
export function documentsUrl(projectId) {
  return `https://firestore.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/databases/(default)/documents`;
}

/** Un valore di Firestore (booleanValue, stringValue, mapValue...) come valore JS. */
export function fromValue(value) {
  if (value === null || typeof value !== 'object') return null;
  if ('booleanValue' in value) return value.booleanValue === true;
  if ('stringValue' in value) return String(value.stringValue);
  if ('integerValue' in value) return Number(value.integerValue);
  if ('doubleValue' in value) return Number(value.doubleValue);
  if ('timestampValue' in value) return String(value.timestampValue);
  if ('mapValue' in value) return fromFields(value.mapValue?.fields ?? {});
  if ('arrayValue' in value) return (value.arrayValue?.values ?? []).map(fromValue);
  return null;
}

/** I campi di un documento di Firestore come oggetto JS. */
export function fromFields(fields) {
  const result = {};
  for (const [name, value] of Object.entries(fields ?? {})) result[name] = fromValue(value);
  return result;
}

function authHeaders(idToken) {
  return idToken ? { Authorization: `Bearer ${idToken}` } : {};
}

/**
 * I campi di segnalazioni/[id], o null se non esiste. Con [idToken] la lettura
 * è a nome di quella persona; senza è pubblica (le segnalazioni si leggono
 * senza account). Lancia un errore se Firestore non risponde.
 */
export async function getReport(projectId, id, idToken = null) {
  const response = await fetch(`${documentsUrl(projectId)}/segnalazioni/${encodeURIComponent(id)}`, {
    headers: authHeaders(idToken),
  });
  if (response.status === 404) return null;
  if (!response.ok) throw new Error(`Firestore ${response.status}`);
  return fromFields((await response.json()).fields);
}

/**
 * Scrive su segnalazioni/[id] la foto ({file, larghezza, altezza}) e
 * hasPhoto: true, a nome di chi ha mandato [idToken]. Le regole lo ammettono
 * solo all'autore e solo se la segnalazione non ha ancora una foto. true se
 * Firestore ha accettato la scrittura.
 */
export async function attachPhoto(projectId, id, idToken, { file, larghezza, altezza }) {
  const url =
    `${documentsUrl(projectId)}/segnalazioni/${encodeURIComponent(id)}` +
    '?updateMask.fieldPaths=foto&updateMask.fieldPaths=hasPhoto&currentDocument.exists=true';
  try {
    const response = await fetch(url, {
      method: 'PATCH',
      headers: { ...authHeaders(idToken), 'Content-Type': 'application/json' },
      body: JSON.stringify({
        fields: {
          foto: {
            mapValue: {
              fields: {
                file: { stringValue: file },
                larghezza: { integerValue: String(larghezza) },
                altezza: { integerValue: String(altezza) },
              },
            },
          },
          hasPhoto: { booleanValue: true },
        },
      }),
    });
    await response.arrayBuffer().catch(() => {});
    return response.ok;
  } catch {
    return false;
  }
}

/** [uid] ha un documento amministratori/[uid] (lo legge solo lui, con il suo token). */
export async function isAdmin(projectId, uid, idToken) {
  try {
    const response = await fetch(`${documentsUrl(projectId)}/amministratori/${encodeURIComponent(uid)}`, {
      headers: authHeaders(idToken),
    });
    await response.arrayBuffer().catch(() => {});
    return response.status === 200;
  } catch {
    return false;
  }
}
