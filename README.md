# Tonada

App de música para iPhone (SwiftUI) con descarga de canciones a través de un bot de Telegram.

## Compilar sin Mac (GitHub Actions)

1. En el repositorio: Settings > Secrets and variables > Actions > New repository secret.
   - `TG_API_ID`: tu api_id de https://my.telegram.org
   - `TG_API_HASH`: tu api_hash
2. Pestaña Actions > "Build IPA" > Run workflow.
3. Cuando termine (unos 10-15 min), descarga el artefacto `Tonada-ipa`, descomprime y obtén `Tonada.ipa`.
4. Instálalo con SideStore, AltStore o Sideloadly usando tu Apple ID.
