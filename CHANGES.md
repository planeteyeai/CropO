# What changed in this package

Built from your `rightnowtheworking versio` project. Of its 327 files, 322 are
untouched; only the 5 below changed.

## Changed files

| File | What changed and why |
|---|---|
| `fruit_proxy_server.js` | **Bug fix.** It only loaded Node's `http` module, so the first upload to any `https` host (every real scanner address) threw `ERR_INVALID_PROTOCOL` and crashed the proxy. It now uses `https` for https targets. It also defaults to `https://api.crop-o.com` (was the old Hugging Face space), reads `HF_SCANNER_BASE_URL` from `assets/app.env` (the old README promised a `.env` the script never read), strips the browser `Origin` header, echoes the preflight request headers, and returns a clean 502 instead of dying if the scanner is down. |
| `lib/screens/side_panels.dart` | CROPO CAM sent a custom `ngrok-skip-browser-warning` header on every request. Only ngrok needs it. On Chrome a custom header forces a CORS preflight, which can make the browser block the call. It is now sent only to ngrok hosts. |
| `lib/config/app_env.dart` | **CROPO CAM now uses https://api.crop-o.com in Chrome too.** In a browser it was forced to `http://localhost:3001/api/fruit` (a local proxy); if the proxy wasn't running every scan failed with "Unable to connect". The proxy is now opt-in: used on web only if `FRUIT_PROXY_BASE_URL` is set. |
| `assets/app.env` | Scanner and AI Scan configuration stays separate from the chatbot backend. |
| `README.md` | The proxy section was out of date; rewritten to match how it actually works. |

## Left out on purpose
- `.flutter-plugins-dependencies` — generated, machine-specific; `flutter pub get` recreates it.
- `assets/.env` — stale file (the app loads `assets/app.env`, see `lib/main.dart:85`) that holds real API keys. Keep your local copy; do not share or commit it.
- Caches/build output: `.dart_tool`, `android/.gradle`, `android/.kotlin`, `build`.

## CROPO CAM and AI Scan in Chrome
Both call https://api.crop-o.com directly — nothing to start. If Chrome shows the request as a **CORS error** in DevTools > Network, the server needs to allow browser requests; as a workaround run `node fruit_proxy_server.js` and uncomment `FRUIT_PROXY_BASE_URL` in `assets/app.env` (see README). Phones never need the proxy.

## Settings that make features look "down" (no code change needed)
| Setting in `assets/app.env` | Currently | Effect |
|---|---|---|
| `OPENWEATHER_API_KEY` | empty | The app shows built-in MOCK weather (fixed values), not real weather. |
| `AGMARKNET_API_KEY` | empty | Mandi ticker uses built-in sample data. |
| `GEMINI_API_KEY` | placeholder | AI plan / advice / soil-photo features report a missing key. |
| `GOOGLE_PLACES_API_KEY` | placeholder | Market and warehouse search unavailable. |

The old `assets/.env` holds values for three of these (Agmarknet, Gemini, Places); copy them into `assets/app.env`. OpenWeather is empty in both files.

## CropO chatbot routing

- The dashboard's “Ask CropO” popup opens the same CropO AskO sheet as the chatbot button.
- Chat messages and AI recommendation requests use `CHATBOT_BACKEND_URL` and the CropO `/chat` SSE endpoint.
- Removed the separate legacy chatbot screen, endpoint, and Gradio fallback.

`FIELD_BOUNDARY_BASE_URL` points at the Django backend, but the app calls `POST /detect` there, and the backend source reviewed contains no such route — boundary auto-detection will likely get a 404 until it points at the server that actually hosts the boundary detector.

## Security note
A Google Places API key appears in `.env.example`, `assets/.env.example` and `.github/workflows/deploy.yml`. Example files should hold placeholders. Restrict that key in Google Cloud Console (limit it to the Places API and your app) or rotate it.

## Not included here
The dotted-path-to-a-marked-point feature is in the separate optional zip: it has not been compiled yet and is kept apart so it cannot affect this build.

## Weather data-source standardisation (2026-10-08)

The weather pipeline now uses the requested split sources without changing the existing water-balance/GPS work in this package:

- **All main/current air-temperature values** exposed through `WeatherData.tempC` are taken from CropO's `/current-temperature` + `/temperature-forecast` data via `TemperatureApi`.
- **Hourly and daily forecast temperatures** in the weather sheet remain CropO-only; Open-Meteo is used only for non-temperature companion data such as weather-code icons, rain probability and UV.
- **Humidity, wind speed/direction, weather condition and rain observation** remain from the existing OpenWeather source.
- **Solar radiation** is no longer a locally estimated sine/cloud-cover value. It now uses Open-Meteo hourly `shortwave_radiation` (GHI) in W/m².
- The market/weather ticker now follows the same temperature/wind split instead of displaying an independent Open-Meteo temperature/wind value.
- The live weather sheet refresh now forces a fresh weather/temperature fetch so the current CropO temperature does not remain stuck on the initial cached value.
- If CropO or the external solar source is temporarily unavailable, the existing weather fallback remains available rather than crashing the screen; unavailable solar is displayed as `-- W/m²` instead of a fabricated estimate.

`Feels like` remains the separate OpenWeather-derived apparent-temperature metric; the standard air-temperature value shown throughout the app is the CropO temperature.

## 2026-10-08 Weather consistency + map wind flow
- All displayed current temperatures on the dashboard/weather sheet now use the CropO TemperatureApi current-temperature value, with a single fallback only if CropO is unavailable.
- Weather humidity, wind, and condition/icon remain sourced from OpenWeather.
- The dashboard lower map weather readout now shows wind as `speed m/s  FROM → TO` and animates the flow arrow using OpenWeather meteorological wind direction.
- The weather sheet receives the same CropO current temperature used by the dashboard, so the hero card and temperature metric remain synchronized.
