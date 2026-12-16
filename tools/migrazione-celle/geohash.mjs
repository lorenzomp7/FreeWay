// Geohash di FreeWay: lo stesso algoritmo di lib/services/obstacle_cells.dart.
// Alfabeto base32 del geohash (senza a, i, l, o).
const BASE32 = '0123456789bcdefghjkmnpqrstuvwxyz';

export const CELL_PRECISION = 5;

/** Geohash di [lat], [lng] con [precision] caratteri. */
export function geohash(lat, lng, precision = CELL_PRECISION) {
  let south = -90, north = 90, west = -180, east = 180;
  let out = '';
  let bit = 0, ch = 0, evenBit = true;
  while (out.length < precision) {
    if (evenBit) {
      const mid = (west + east) / 2;
      if (lng >= mid) { ch = (ch << 1) | 1; west = mid; } else { ch <<= 1; east = mid; }
    } else {
      const mid = (south + north) / 2;
      if (lat >= mid) { ch = (ch << 1) | 1; south = mid; } else { ch <<= 1; north = mid; }
    }
    evenBit = !evenBit;
    if (++bit === 5) { out += BASE32[ch]; bit = 0; ch = 0; }
  }
  return out;
}

/** Riquadro della cella [cell]. */
export function cellBounds(cell) {
  let south = -90, north = 90, west = -180, east = 180;
  let evenBit = true;
  for (const c of cell) {
    const value = BASE32.indexOf(c);
    for (let mask = 16; mask > 0; mask >>= 1) {
      const set = (value & mask) !== 0;
      if (evenBit) {
        const mid = (west + east) / 2;
        if (set) west = mid; else east = mid;
      } else {
        const mid = (south + north) / 2;
        if (set) south = mid; else north = mid;
      }
      evenBit = !evenBit;
    }
  }
  return { south, west, north, east };
}

/** Celle in [after] ma non in [before] (da aprire) e viceversa (da chiudere). */
export function diffCells(before, after) {
  const b = new Set(before), a = new Set(after);
  return { add: new Set([...a].filter(c => !b.has(c))), drop: new Set([...b].filter(c => !a.has(c))) };
}
