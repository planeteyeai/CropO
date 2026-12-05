#!/bin/bash
# Secure build script - loads secrets from GitHub Actions or local .env

# For GitHub Actions, secrets are passed as environment variables
# For local builds, load from a .env file (NOT committed to git)

if [ -f ".env" ]; then
  export $(cat .env | xargs)
fi

# Prefer AAB for Play: TARGET=appbundle ./build_secure.sh
TARGET="${TARGET:-apk}"

flutter build "$TARGET" --release \
  --dart-define=OPENWEATHER_API_KEY="$OPENWEATHER_API_KEY" \
  --dart-define=AGMARKNET_API_KEY="$AGMARKNET_API_KEY" \
  --dart-define=GEMINI_API_KEY="$GEMINI_API_KEY" \
  --dart-define=GOOGLE_PLACES_API_KEY="$GOOGLE_PLACES_API_KEY" \
  --dart-define=ACCESS_TOKEN="$ACCESS_TOKEN" \
  --dart-define=SARVAM_API_KEY="$SARVAM_API_KEY" \
  --dart-define=GOOGLE_TTS_API_KEY="$GOOGLE_TTS_API_KEY" \
  ${API_BASE_URL:+--dart-define=API_BASE_URL="$API_BASE_URL"} \
  ${PLOT_LAYER_BASE_URL:+--dart-define=PLOT_LAYER_BASE_URL="$PLOT_LAYER_BASE_URL"} \
  ${CROPO_HERO_URL:+--dart-define=CROPO_HERO_URL="$CROPO_HERO_URL"} \
  --obfuscate \
  --split-debug-info=build/debug-info

echo "Secure build complete ($TARGET). Keep .env / assets/app.env out of git."

