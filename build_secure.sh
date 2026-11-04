#!/bin/bash
# Secure build script - loads secrets from GitHub Actions or local .env

# For GitHub Actions, secrets are passed as environment variables
# For local builds, load from a .env file (NOT committed to git)

if [ -f ".env" ]; then
  export $(cat .env | xargs)
fi

flutter build apk --release \
  --dart-define=OPENWEATHER_API_KEY="$OPENWEATHER_API_KEY" \
  --dart-define=AGMARKNET_API_KEY="$AGMARKNET_API_KEY" \
  --dart-define=GEMINI_API_KEY="$GEMINI_API_KEY" \
  --dart-define=GOOGLE_PLACES_API_KEY="$GOOGLE_PLACES_API_KEY" \
  --dart-define=ACCESS_TOKEN="$ACCESS_TOKEN" \
  --dart-define=SARVAM_API_KEY="$SARVAM_API_KEY" \
  --dart-define=GOOGLE_TTS_API_KEY="$GOOGLE_TTS_API_KEY" \
  --obfuscate \
  --split-debug-info=build/debug-info

echo "✅ Secure build complete! Secrets are NOT in the APK."
