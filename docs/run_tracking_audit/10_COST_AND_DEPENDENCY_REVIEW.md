# 10 — Cost & Dependency Review (Phase 8)

## 1. Existing Dependencies (Zero New Packages Required for Phases 1–3)
| Dependency | Licence | Cost | Notes |
|---|---|---|---|
| `geolocator` (`^13.0.1`) | MIT | Free | Uses Android FusedLocationProvider; no API key. |
| `flutter_map` (`^7.0.2`) | BSD-3-Clause | Free | Pure Flutter map renderer. |
| `latlong2` (`^0.9.1`) | Apache-2.0 | Free | Coordinate math. |
| `drift` / `drift_flutter` | MIT | Free | Local SQLite, 100% offline. |
| `flutter_riverpod` | MIT | Free | State management. |
| `permission_handler` | MIT | Free | Runtime permissions. |

## 2. Optional Future Dependencies
- **`maplibre` (`0.3.x`)**: BSD-3-Clause (free open-source software). Only evaluate in isolated Phase 4 POC; adds native `.so` binary size.

## 3. Map Data Providers & Usage Limits
| Provider | Category | API Key | Free Limit & Policy | Offline |
|---|---|---|---|---|
| **OpenStreetMap Standard Tiles** (`tile.openstreetmap.org`) | Free hosted service (ODbL) | None | Fair-use / moderate app traffic only; **not** unlimited commercial scale; requires `User-Agent` & `© OpenStreetMap contributors`. | Tiles fail gracefully; GPS recording continues offline. |
| **CARTO Dark Matter** (`basemaps.cartocdn.com`) | Free tier hosted service | Free API key (`CARTO_API_KEY`) | Up to **5M tile requests/month** free; shows watermark without key; requires `© OpenStreetMap contributors • © CARTO`. | Same as above. |
| **OpenFreeMap Vector Styles** (`tiles.openfreemap.org`) | Free hosted service (for MapLibre POC) | None | Community-hosted fair-use limits; for heavy scale, self-host vector tiles. | Same as above. |
| **Google Maps SDK** | Paid usage-based | Required + billing | **Avoided** per cost-control rules. | N/A |
