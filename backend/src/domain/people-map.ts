import { createHmac } from 'node:crypto';

/**
 * The Map tab. Stored positions are already rounded (~1 km); a point shown on
 * the map is generalised further: the position is snapped to a grid cell of
 * about `cellKm` and drawn somewhere inside that cell, at an offset that is
 * fixed per member and per cell (an HMAC), so it does not move between views
 * and averaging many views reveals nothing finer than the cell. Members who
 * chose "nearby" never become a point at all — only a rounded distance.
 */

const KM_PER_DEG_LAT = 111.32;

/** Size of one cell in degrees at this latitude (longitude cells widen towards the poles). */
export function cellSize(lat: number, cellKm: number): { dLat: number; dLng: number } {
  const dLat = cellKm / KM_PER_DEG_LAT;
  const cos = Math.max(0.2, Math.cos((lat * Math.PI) / 180));
  return { dLat, dLng: cellKm / (KM_PER_DEG_LAT * cos) };
}

/** The approximate point for a member: inside their cell, never the stored position. */
export function approximatePoint(secret: string, userId: string, lat: number, lng: number, cellKm: number): { lat: number; lng: number } {
  const { dLat } = cellSize(lat, cellKm);
  const row = Math.floor(lat / dLat);
  // the longitude grid is computed at the cell's own latitude, so it is the same for everyone in the row
  const rowLat = (row + 0.5) * dLat;
  const { dLng } = cellSize(rowLat, cellKm);
  const col = Math.floor(lng / dLng);
  const h = createHmac('sha256', secret).update(`map:${userId}:${row}:${col}`).digest();
  // 15 %…85 % across the cell, so two members in one cell rarely overlap and nobody sits on the edge
  const fx = 0.15 + (h.readUInt16BE(0) / 0xffff) * 0.7;
  const fy = 0.15 + (h.readUInt16BE(2) / 0xffff) * 0.7;
  return { lat: round5((row + fy) * dLat), lng: round5((col + fx) * dLng) };
}

const round5 = (x: number) => Math.round(x * 1e5) / 1e5;

/** The viewer's own centre on the map: their cell's centre (their own exact spot never leaves their phone either). */
export function cellCentre(lat: number, lng: number, cellKm: number): { lat: number; lng: number } {
  const { dLat } = cellSize(lat, cellKm);
  const row = Math.floor(lat / dLat);
  const { dLng } = cellSize((row + 0.5) * dLat, cellKm);
  const col = Math.floor(lng / dLng);
  return { lat: round5((row + 0.5) * dLat), lng: round5((col + 0.5) * dLng) };
}
