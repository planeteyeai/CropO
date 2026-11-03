# CropO supply chain workflow and backend API contract

This repository contains the Flutter client, not the Django/API backend. The
routes below describe the contract the app expects; implement them on the API
server and keep the response aliases documented here during migration.

## Workflow and ownership

1. **Farmer harvest**: farmer registers a harvest as a crop batch. The server
   creates an immutable, unique `batch_id` and links the batch to the farmer.
2. **Warehouse relationship**: farmer requests a warehouse/rack arrangement.
   Warehouse accepts it. The accepted relationship is the authorization link
   used to list that farmer's batches at that warehouse. A relationship alone
   must not fabricate a batch.
3. **Transport**: farmer requests a vehicle for one or more batch IDs. A
   transport/warehouse operator quotes and accepts; the farmer confirms. Driver
   pickup records vehicle, quantity, time and optional quality photos.
4. **Warehouse receipt**: warehouse sees batches assigned to its accepted
   relationships and active transport bookings, records received quantity,
   grade, photos and arrival time, then records storage/inventory changes.
5. **Wholesale order**: wholesaler browses available warehouse inventory,
   creates an order/reservation, warehouse confirms and dispatches it, and
   wholesaler records receipt. Every status change is an auditable event.
6. **Traceability and communication**: all roles can read the permitted batch
   timeline. Farmer and warehouse chat is scoped to an accepted rack booking;
   transport and wholesale communication should be scoped to their own booking
   or order, not reused as a rack-booking chat.

Recommended batch statuses: `registered`, `transport_requested`,
`transport_accepted`, `in_transit_to_warehouse`, `received_at_warehouse`,
`in_storage`, `reserved_for_order`, `in_transit_to_buyer`, `delivered`,
`rejected`, `cancelled`. Validate transitions server-side and make event POSTs
idempotent by client request key or `(batch_id, event_type, booking_id)`.

## Required data relationships

- `CropBatch.batch_id`: unique public ID (for example `CROP-2026-000123`),
  distinct from the database primary key `id`.
- `CropBatch.farmer_id`, optional `warehouse_relationship_id`, current status,
  crop, variety, harvest date, quantity and unit.
- `WarehouseRelationship`: farmer, warehouse, rack/terms, status and timestamps.
- `TransportBooking`: farmer, vehicle/provider, batch IDs, quote, pickup and
  delivery details, status.
- `WarehouseInventory`: warehouse, batch, received/available/reserved quantity,
  quality grade and storage location.
- `WholesaleOrder` and order lines: wholesaler, warehouse, batch, quantity,
  price, payment/delivery state.
- Append-only `SupplyChainEvent`: batch, actor, role, event type, timestamp,
  location, payload, evidence URLs, previous/current status and optional chain
  transaction metadata.

## API routes consumed or needed by this app

All authenticated routes use `Authorization: Bearer <JWT>` and JSON unless
marked multipart. Responses may use `{ "success": true, "data": ... }`; list
routes should include `count`, `next`, `previous`, and `results` (the current
client accepts direct lists and common wrappers).

### Flutter Web CORS

For browser calls from `http://localhost:<port>` to the API, answer `OPTIONS`
and include CORS headers on both preflight and actual responses. Allow the
origin (localhost on any development port), methods `GET, POST, PUT, PATCH,
DELETE, OPTIONS`, and request headers `Authorization`, `Content-Type`,
`Accept`, and `ngrok-skip-browser-warning`. Set `Access-Control-Max-Age` to
cache preflight results. Do not return an ngrok warning HTML page to API calls.
The Flutter client sends `ngrok-skip-browser-warning: true` for ngrok hosts.
An HTTP `401` response is an authentication failure, not a CORS failure; the
actual request and its response must remain visible to the browser.

### Farmer batches

| Method and route | Purpose |
|---|---|
| `GET /api/farmers/crop-batches/` | Farmer's own batches. |
| `POST /api/farmers/crop-batches/` | Register harvest; return generated `batch_id`. |
| `GET /api/farmers/crop-batches/{batch_id}/journey/` | Batch, events and linked bookings. |
| `GET /api/farmers/crop-batches/{batch_id}/` | Batch details/editable pre-dispatch fields. |

Create request example: `{"crop_name":"Tomato","variety":"Hybrid",
"harvest_date":"2026-10-26","quantity":500,"unit":"kg",
"warehouse_relationship_id":42}`. Response `data` must include a nonempty
`batch_id`; do not require Flutter to infer it from `id`.

### Warehouse dashboard and batches

| Method and route | Purpose |
|---|---|
| `GET /api/farmers/warehouse/manage/?page_size=100` | Accepted farmer relationships for logged-in warehouse. |
| `GET /api/farmers/warehouse/manage/{relationship_id}/batches/` | Batches linked to that relationship and visible to this warehouse. |
| `GET /api/farmers/warehouse/manage/batches/{batch_id}/journey/` | Authorized batch journey and warehouse actions. |
| `POST /api/farmers/warehouse/manage/batches/{batch_id}/arrival/` | Receive/reject and record received quantity/time/notes. |
| `POST /api/farmers/warehouse/manage/batches/{batch_id}/quality-inspections/` | Multipart inspection; fields `quality_grade`, `inspection_status`, `notes`, `unit`, `received_quantity`, `images[]`. |
| `PATCH /api/farmers/warehouse/manage/batches/{batch_id}/delivery-estimate/` | Set expected onward-delivery time. |
| `GET /api/farmers/warehouse/inventory/` | Available inventory with batch and quantity. |
| `PATCH /api/farmers/warehouse/inventory/{batch_id}/` | Adjust stock with reason and audit event. |

`manage/` must return only relationships owned by the authenticated warehouse.
Each relationship should contain `relationship_id` (or `id`), `status`, a
nested `farmer`, and `batches` or `batch_summaries`. The nested batch objects
must contain `batch_id`; using only batch database IDs causes warehouse
traceability to fail. The batches endpoint must query by the relationship's
farmer and warehouse, not assume the relationship primary key equals a booking
ID.

### Chat

| Method and route | Purpose |
|---|---|
| `GET /api/chat/rooms/by-booking/{rack_booking_id}/` | Resolve or create a room only for an accepted rack booking and its two participants. |
| `GET /api/chat/rooms/{room_id}/messages/?page=&page_size=` | Oldest-to-newest history. |
| `POST /api/chat/rooms/{room_id}/messages/` | Send `{ "content": "..." }`; return created message. |
| `GET /api/chat/notifications/?page=&page_size=&is_read=` | Participant's chat notifications. |
| `POST /api/chat/notifications/{id}/read/` | Mark the participant's notification read. |

The room lookup response should be `{ "success": true, "data": {"id": 12,
"booking_id": 69, "booking_status":"accepted", "farmer_name":"...",
"warehouse_name":"..."}}`. For compatibility, the Flutter client also
accepts direct room objects and `{ "room": {...} }`. Return `404` when the
booking is not accepted or the caller is not a participant. Ensure both sides
resolve the same `booking_id`; do not expose phone numbers in room/message
payloads. REST send/history must work even when WebSocket/ASGI is unavailable.

### Transport dashboard

The farmer vehicle tab reads `/api/farmers/warehouse-vehicles/` and books via
`/api/farmers/vehicle-bookings/`. This feed includes active, available transport
vehicles and warehouse trucks. Each item returns a stable `asset_id` and
`asset_type` (`warehouse` or `transport`) accepted by the booking endpoint.
Optional list fields include `capacity`, `location`, `owner_phone`, and
`owner_contact`. `/api/farmers/transport-vehicles/` remains available for a
transport-only list. Registration alone does not publish a vehicle; the driver
sets availability through `/api/farmers/vehicle-availability/` using a
transport or warehouse JWT and an active availability record. Only active and
available vehicles should appear in the farmer feed.

`GET`, `PATCH`, and `PUT /api/transport/profile/` support `name`, `location`,
`phone_number`, and `vehicles`. `license_number` is optional. Optional aliases
`vehicle_number`, `vehicle_category`, `vehicle_name`, and `capacity` may be
sent; the backend writes those vehicle fields into `vehicles[]`.
`GET /api/farmers/transport/my-jobs/` accepts a transport or warehouse JWT and
returns accepted jobs with `booking_id`, status, `batch_id`/`batch_ids`,
pickup/destination, and farmer and warehouse names/phone numbers. Scope contact
details to the assigned driver and active job. Vehicle booking requests may
include `pickup_location`, `destination_location`, and `batch_ids`; retain
legacy `batch_id` support.

The client already uses
`/api/farmers/warehouse-vehicles/`,
`/api/farmers/vehicle-bookings/`, `/received/`, `/{id}/quote/`,
`/{id}/decision/`, `/api/farmers/vehicle-availability/` and farmer-side booking
routes. Extend booking records to accept and return `batch_ids` (and legacy
single `batch_id`) and enforce provider/driver ownership. Add:

| Method and route | Purpose |
|---|---|
| `GET /api/farmers/transport/my-jobs/` | Driver's accepted and active jobs. |
| `POST /api/farmers/transport/jobs/{booking_id}/pickup/` | Confirm loaded batch IDs, quantity, time, location and evidence. |
| `POST /api/farmers/transport/jobs/{booking_id}/delivery/` | Record warehouse/buyer handoff and proof. |
| `POST /api/farmers/transport/jobs/{booking_id}/location/` | Optional rate-limited location update. |

### Wholesaler dashboard

The app has wholesaler registration/login and farmer/crop discovery, but no
complete inventory-to-order flow yet. Add:

| Method and route | Purpose |
|---|---|
| `GET /api/farmers/crop-types/` | Public registration choices; return a list or `{data: [...]}` with stable integer `id` and display `name` for each crop. |
| `GET /api/farmers/wholesaler/warehouses/` | Authenticated wholesaler directory. Return active warehouses in a direct list or `{data: {results: [...]}}` (or `{data: [...]}`). Each item should include stable `id`/`warehouse_id`, `name`/`warehouse_name`, `city` or `location`, `address`, `status`/`is_active`, storage type, capacity and available capacity, supported crops, and buyer-facing contact details when permitted. |
| `GET /api/farmers/wholesaler/inventory/` | Search available warehouse lots by crop, area, grade and quantity. |
| `POST /api/farmers/wholesaler/orders/` | Place order with `warehouse_id`, `batch_id`, quantity, unit and offer. |
| `GET /api/farmers/wholesaler/orders/` | Wholesaler's orders and status history. |
| `POST /api/farmers/wholesaler/orders/{id}/decision/` | Warehouse accepts/rejects or proposes terms. |
| `POST /api/farmers/wholesaler/orders/{id}/dispatch/` | Warehouse dispatch confirmation and transport reference. |
| `POST /api/farmers/wholesaler/orders/{id}/receipt/` | Wholesaler confirms/reports quantity and quality received. |

## Authorization and reliability requirements

- Scope every query by authenticated role and ownership; validate transitions
  and quantities transactionally.
- Return `401` for expired auth, `403` for role/ownership failures, `404` for
  unavailable IDs, `409` for invalid state transitions, and field-level `400`
  errors for validation.
- Use the same stable `batch_id` in APIs, events, warehouse screens, QR labels
  and wholesaler inventory. Never silently substitute a DB row ID.
- Keep event history append-only; corrections should be compensating events.
- Add pagination, search filters, timestamps in ISO-8601 UTC, and explicit
  quantities/units to all inventory and booking APIs.
- Support REST chat and workflow updates without requiring WebSocket deployment.
