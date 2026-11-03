# CropO Handover

## Project snapshot

- CropO is a Flutter/Dart farm management app (`pubspec.yaml`, package `cropo`). The workspace contains the client app and local proxy helpers; no Django/API backend or `.git` directory is present here.
- Main app areas include farmer onboarding and plots, dashboard/weather, crop journey and batch tracking, rack/vehicle logistics, warehouse management, and wholesaler views.
- This handover is based on files currently present. No prior Codex conversation, Git history, or `codex-changes.patch` was available, so attribution of changes to a particular Codex session is unconfirmed.

## Work documented in this workspace

`CHANGES.md` records a prior package change set involving `fruit_proxy_server.js`, `lib/screens/side_panels.dart`, `lib/config/app_env.dart`, `assets/app.env`, and `README.md`: HTTPS-aware scanner proxy behavior, making the fruit proxy opt-in on web, limiting the ngrok warning header to ngrok hosts, and separating scanner and chatbot configuration. The same file documents weather source decisions and known configuration limitations. These notes are repository documentation, not a Git diff; verify each item against the actual change history before treating it as a new task.

`CHANGES_weather_overflow_uv_details.md` documents a weather readout overflow fix and a live UV/environment details sheet. Current source includes the corresponding weather/environment service and UI components.

The app also contains a database-backed crop journey client in `lib/services/crop_journey_service.dart` and a corresponding farmer/warehouse workflow in `lib/screens/farmer_crop_journey_screen.dart`, `lib/screens/batch_tracking_screen.dart`, and warehouse screens. Backend routes are described as a client contract in `BACKEND_SUPPLY_CHAIN_API.md`; the backend itself is not included, so route availability and response compatibility are unverified.

## Important files

- `lib/main.dart` — app startup and top-level navigation.
- `lib/config/app_env.dart` — reads app configuration and supplies defaults.
- `lib/services/api_service.dart` — farmer API/authentication and warehouse, wholesaler, and transport service classes.
- `lib/services/crop_journey_service.dart` — batch journeys and warehouse arrival, quality inspection, and dispatch-related API calls.
- `lib/services/weather_service.dart` — weather aggregation, CropO temperature integration, and live UV/solar data.
- `lib/screens/farmer_crop_journey_screen.dart`, `lib/screens/batch_tracking_screen.dart` — farmer crop journey and batch tracking UI.
- `lib/screens/manage_warehouse_screen.dart`, `lib/screens/warehouse_manager_screen.dart` — warehouse UI.
- `lib/screens/wholesaler_screen.dart` — wholesaler UI.
- `assets/app.env.example`, `.env.example` — configuration examples. Do not print, copy, or commit real secret values.
- `README.md`, `CHANGES.md`, `CHANGES_weather_overflow_uv_details.md`, `BACKEND_SUPPLY_CHAIN_API.md` — setup, change notes, and frontend/backend contract documentation.

## Authentication and service configuration

- Farmer API calls use `ApiService` and send `Authorization: Bearer <access token>` when authenticated. Farmer refresh is documented in source at `POST /api/farmers/token/refresh/`.
- Warehouse manager credentials are maintained separately by `WarehouseManagerService` (separate access and refresh tokens in shared preferences); wholesaler and transport also have role-specific service state. Preserve role-specific auth and do not accidentally send one role's token for another role's requests.
- `AppEnv` reads `assets/app.env` loaded by app startup. `README.md` currently documents the Django API host as `https://dill-skillful-tag.ngrok-free.dev`; configuration files may override it. Do not assume a temporary ngrok hostname remains active.
- Source adds `ngrok-skip-browser-warning` for ngrok-backed calls. Browser API access also depends on server CORS configuration; a `401` indicates auth failure, while a browser CORS block is a separate integration issue.
- Scanner/AI Scan services use separate configured hosts from the main app API. The fruit proxy is optional for web and should only be enabled when browser CORS requires it and the local Node proxy is running.

## Supply-chain API surface and dependencies

The Flutter source calls farmer routes for crop batches (`/api/farmers/crop-batches/`), warehouse management under `/api/farmers/warehouse/manage/`, and role-specific warehouse and wholesaler routes under `/api/farmers/warehouse/` and `/api/farmers/wholesaler/`. See `BACKEND_SUPPLY_CHAIN_API.md` for route and payload details. That file describes expected/needed backend behavior; it is not proof those endpoints are deployed. Confirm endpoints and payloads against the actual backend before changing client contracts or claiming a workflow is complete.

Stable `batch_id` values are important for journey and traceability. The app has compatibility parsing for several response envelopes and identifiers, but do not substitute a database row ID for a public batch ID without confirming the backend contract.

## Pending work and risks

- Obtain the previous Codex summary and/or a real Git checkout/diff to establish exactly which files changed and what was reported fixed. `codex-changes.patch` is not present in this workspace.
- Check API route availability, role permissions, token refresh behavior, CORS, and response shapes against a reachable backend. The backend is not included here.
- Complete/verify the wholesaler inventory-to-order workflow against the live backend; the API contract document explicitly describes parts of this as work still needed.
- `CHANGES.md` records configuration-dependent fallbacks (for example weather/market sample data when keys are unset) and a field-boundary route concern. Recheck these notes against current configuration and backend before diagnosing production behavior.
- Compile-time and runtime status is unknown: no analyzer, build, or app run was performed for this handover. There are no confirmed compile errors listed here.

## Constraints for future sessions

- Inspect the current files and any supplied patch before editing; do not overwrite or revert existing work based only on this note.
- Keep API paths, request payloads, and response assumptions aligned with the backend. Do not invent endpoints or alter contracts without confirmation.
- Keep credentials and `.env` contents private. Use placeholders in documentation and examples.
- Preserve separate farmer, warehouse, wholesaler, and transport authentication state.
- Validate changes with the relevant Flutter analyzer/build and integration checks when requested and when the needed backend/configuration is available.

## Wholesaler dashboard update (2026-10-29)

The wholesaler dashboard now has six sections: Dashboard, Marketplace, Warehouses, Farmers, Crop Summary, and Orders & History. Marketplace provides a crop search and a Farmers / Warehouses with stock toggle. Warehouse stock search calls `GET /api/farmers/wholesaler/inventory/?page_size=100&crop=<query>` and purchase requests use the documented `POST /api/farmers/wholesaler/orders/` contract with warehouse ID, stable batch ID, quantity, unit, and offer price. Order cards show current status and display payment/history fields only if the API returns them.

Important backend dependency: `BACKEND_SUPPLY_CHAIN_API.md` lists the inventory endpoint as needed by the app, so its live availability and response shape must be verified. The guide does not define a payment creation/settlement endpoint. Therefore the frontend does not initiate payments or invent financial values; payment summary is explicitly conditional on payment fields present in order responses. Farmer listings must include crop identifiers/names for accurate crop-specific filtering. No backend source is included in this project ZIP.

Validation limitation: Flutter/Dart SDK was not available in the editing environment, so `flutter analyze`, web build, and live API integration were not run. Run these checks in the project environment before deployment.
