/**
 * Basemap tiles, in one place so the two maps can't drift apart.
 *
 * Esri's Gray Canvas for both themes. The requirement that picked CARTO still
 * holds and is the reason this is not OpenStreetMap's standard layer: OSM
 * labels places in the local script — Devanagari, Chinese, Arabic, Korean,
 * Bengali — so the same map reads differently depending on where you panned.
 * Esri's Light Gray and Dark Gray Canvas label in Latin throughout and are a
 * near match for Positron and Dark Matter, so a network map of India stays
 * legible to everyone looking at it.
 *
 * CARTO was the original choice and had to go: basemaps.cartocdn.com now
 * requires an API key, and it does not fail the way a dead endpoint fails.
 * Every tile still returns 200 with a valid PNG — the PNG is a placeholder
 * reading "API KEY REQUIRED" on a blank background. Nothing throws, nothing
 * logs, the map draws, and the markers sit on top of a watermark. So do not
 * reach for CARTO again without a key, and do not expect a status check to
 * catch it if someone does.
 *
 * Two shape differences from the CARTO URLs, both load-bearing:
 *   - the path is {z}/{y}/{x}, NOT {z}/{x}/{y}. Transposed, it serves tiles
 *     from the wrong place rather than erroring.
 *   - there is no {s} subdomain and no {r} retina suffix. Leaflet leaves any
 *     placeholder it cannot fill as literal text in the URL, so a stray {r}
 *     turns every tile into a 404.
 */

export const TILE_ATTRIBUTION =
  '&copy; <a href="https://www.esri.com">Esri</a> — Esri, DeLorme, NAVTEQ';

const ESRI_CANVAS =
  'https://server.arcgisonline.com/ArcGIS/rest/services/Canvas';

export const TILE_URL_LIGHT = `${ESRI_CANVAS}/World_Light_Gray_Base/MapServer/tile/{z}/{y}/{x}`;
export const TILE_URL_DARK = `${ESRI_CANVAS}/World_Dark_Gray_Base/MapServer/tile/{z}/{y}/{x}`;

/**
 * Esri's Canvas basemaps stop at zoom 16. Leaflet's default maxZoom is 18, and
 * past the last real level it requests tiles that do not exist and paints the
 * gaps blank. Pass this to TileLayer so it upscales level 16 instead.
 */
export const TILE_MAX_ZOOM = 16;

export const tileUrlFor = (isDark: boolean) => (isDark ? TILE_URL_DARK : TILE_URL_LIGHT);
