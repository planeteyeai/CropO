# CropO weather layout and live UV details fix

- Fixed the lower map weather readout's horizontal layout by constraining the temperature and weather-stat columns to the available width.
- Made the animated wind flow row use flexible, ellipsized text so the speed and direction cannot paint beyond the readout and trigger Flutter's yellow/black RenderFlex overflow indicator.
- Made the UV Index metric tappable. It opens a live details sheet showing the CropO temperature (to keep temperature readings consistent across CropO), the existing weather humidity, current UV index and UV level, solar radiation in W/m2, and lux only if the provider supplies it.
- Current UV index and solar radiation are fetched from Open-Meteo current conditions at the field coordinates and refreshed every five minutes. Open-Meteo does not provide lux, so the UI explicitly reports that it is unavailable instead of inventing a value.
