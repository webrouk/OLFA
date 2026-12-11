/// Map tiles for the location step. Set at build time — no key in the code:
///   --dart-define=MAP_TILE_URL=https://api.maptiler.com/maps/streets-v2/{z}/{x}/{y}.png?key=…
///   --dart-define=MAP_ATTRIBUTION="© MapTiler © OpenStreetMap contributors"
/// The default (OpenStreetMap's own tiles) is fine for development and low
/// traffic only; production must use a tile provider (OSM tile usage policy).
const mapTileUrl = String.fromEnvironment('MAP_TILE_URL', defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png');
const mapAttribution = String.fromEnvironment('MAP_ATTRIBUTION', defaultValue: '© OpenStreetMap contributors');
const mapUserAgentPackage = 'com.olfa.app';
