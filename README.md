# High-Concurrency Booking Engine: P1 and P2

| File | Purpose |
|---|---|
| `schema.sql` | P1: all `CREATE TABLE` statements (re-runnable) |
| `sample_data.sql` | P1: sample rows |
| `queries.sql` | P2: shows at a theatre on a date, plus the 7-day date-picker query |
| `concurrency.sql` | Locking strategy: hold, webhook, sweeper and audit transactions |

Run in this order: `schema.sql`, `sample_data.sql`, `queries.sql`.

---

## 1. Entities and relationships

```
city 1─∞ theatre 1─∞ screen 1─∞ seat ∞─1 seat_category
                       │
                       └1─∞ movie_show ∞─1 movie
                              │  ├─1─∞ show_price ∞─1 seat_category
                              │  └─1─∞ show_seat ∞─1 seat
app_user 1─∞ booking ∞─1 movie_show
booking 1─∞ booking_seat ∞─1 show_seat      (history / line items)
booking 1─∞ show_seat                       (current holder of a seat)
booking 1─∞ payment 1─∞ payment_webhook_event
```

## 2. Tables, attributes and example rows

`PK` = primary key, `FK` = foreign key, `UK` = unique key.

### city
| Attribute | Type | Key |
|---|---|---|
| city_id | INT, auto-increment | PK |
| name, state | VARCHAR(80) | UK (name, state) |

| city_id | name | state |
|---|---|---|
| 1 | Bengaluru | Karnataka |
| 2 | Hyderabad | Telangana |

### theatre
| Attribute | Type | Key |
|---|---|---|
| theatre_id | INT | PK |
| city_id | INT | FK → city |
| name, address | VARCHAR | UK (city_id, name) |

| theatre_id | city_id | name | address |
|---|---|---|---|
| 1 | 1 | PVR Orion Mall | Dr Rajkumar Rd, Rajajinagar, Bengaluru |
| 2 | 1 | INOX Garuda Mall | Magrath Rd, Ashok Nagar, Bengaluru |

### screen
| Attribute | Type | Key |
|---|---|---|
| screen_id | INT | PK |
| theatre_id | INT | FK → theatre |
| screen_name | VARCHAR(40) | UK (theatre_id, screen_name) |

| screen_id | theatre_id | screen_name |
|---|---|---|
| 1 | 1 | Screen 1 |
| 2 | 1 | Screen 2 |
| 3 | 2 | Screen 1 |

### seat_category
| category_id | name |
|---|---|
| 1 | SILVER |
| 2 | GOLD |
| 3 | RECLINER |

### seat (physical seats of a screen)
Attributes: `seat_id` (PK), `screen_id` (FK), `row_label`, `seat_number`, `category_id` (FK). UK (screen_id, row_label, seat_number).

| seat_id | screen_id | row_label | seat_number | category_id |
|---|---|---|---|---|
| 1 | 1 | A | 1 | 3 |
| 2 | 1 | A | 2 | 3 |
| 5 | 1 | B | 1 | 2 |

### movie
Attributes: `movie_id` (PK), `title`, `duration_min`, `certificate`, `release_date`. UK (title, release_date).

| movie_id | title | duration_min | certificate | release_date |
|---|---|---|---|---|
| 1 | Interstellar | 169 | UA | 2014-11-07 |
| 2 | Oppenheimer | 180 | A | 2023-07-21 |
| 3 | Inception | 148 | UA | 2010-07-16 |

### app_user
Attributes: `user_id` (PK), `name`, `email` (UK), `phone` (UK).

| user_id | name | email | phone |
|---|---|---|---|
| 1 | Asha Rao | asha@example.com | +91-9000000001 |
| 2 | Vikram Nair | vikram@example.com | +91-9000000002 |

### movie_show
Attributes: `show_id` (PK), `screen_id` (FK), `movie_id` (FK), `show_date`, `start_time`, `language`, `format`, `status`. UK (screen_id, show_date, start_time), so a screen cannot have two shows in the same slot. The table is not called `show` because that is a MySQL keyword.

| show_id | screen_id | movie_id | show_date | start_time | language | format | status |
|---|---|---|---|---|---|---|---|
| 1 | 1 | 1 | today | 10:00 | English | IMAX 2D | SCHEDULED |
| 2 | 1 | 1 | today | 14:00 | English | IMAX 2D | SCHEDULED |
| 4 | 2 | 3 | today | 11:15 | English | 2D | SCHEDULED |
| 5 | 2 | 3 | today | 21:45 | Hindi | 2D | SCHEDULED |

### show_price
PK (show_id, category_id), attribute `price`.

| show_id | category_id | price |
|---|---|---|
| 1 | 1 (SILVER) | 300.00 |
| 1 | 2 (GOLD) | 450.00 |
| 1 | 3 (RECLINER) | 700.00 |

### show_seat (the contended inventory table)
Attributes: `show_seat_id` (PK), `show_id` (FK), `seat_id` (FK), `status` (AVAILABLE / HELD / BOOKED), `booking_id` (FK, NULL when AVAILABLE), `version`. UK (show_id, seat_id). A CHECK constraint ties `status` to `booking_id`.

| show_seat_id | show_id | seat_id | status | booking_id | version |
|---|---|---|---|---|---|
| 1 | 1 | 1 | BOOKED | 1 | 1 |
| 2 | 1 | 2 | BOOKED | 1 | 1 |
| 5 | 1 | 5 | HELD | 2 | 1 |
| 3 | 1 | 3 | AVAILABLE | NULL | 0 |

### booking
Attributes: `booking_id` (PK), `user_id` (FK), `show_id` (FK), `status` (PENDING / CONFIRMED / EXPIRED / CANCELLED / FAILED), `hold_expires_at`, `created_at`, `version`.

| booking_id | user_id | show_id | status | hold_expires_at |
|---|---|---|---|---|
| 1 | 1 | 1 | CONFIRMED | now + 10 min |
| 2 | 2 | 1 | PENDING | now + 10 min |

### booking_seat
PK (booking_id, show_seat_id), attribute `price_charged`.

| booking_id | show_seat_id | price_charged |
|---|---|---|
| 1 | 1 | 700.00 |
| 1 | 2 | 700.00 |
| 2 | 5 | 450.00 |

### payment
Attributes: `payment_id` (PK), `booking_id` (FK), `gateway`, `gateway_order_id`, `amount`, `currency`, `status`, `created_at`, `updated_at`. UK (gateway, gateway_order_id).

| payment_id | booking_id | gateway | gateway_order_id | amount | status |
|---|---|---|---|---|---|
| 1 | 1 | razorpay | order_N0001 | 1400.00 | SUCCESS |
| 2 | 2 | razorpay | order_N0002 | 450.00 | INITIATED |

### payment_webhook_event (idempotency ledger)
Attributes: `event_id` (PK), `gateway`, `gateway_event_id`, `payment_id` (FK), `event_type`, `payload` (JSON), `received_at`. UK (gateway, gateway_event_id).

| event_id | gateway | gateway_event_id | payment_id | event_type |
|---|---|---|---|---|
| 1 | razorpay | evt_1001 | 1 | payment.captured |

---

## 3. Normalization

- **1NF.** Every column is atomic, every table has a primary key, and there are no repeating groups. Seats of a booking live in `booking_seat` rows, not in a list column. `payload` is an opaque JSON blob that is stored and never queried by field.
- **2NF.** In every composite-key table, each non-key column depends on the whole key. `show_price.price` depends on (show, category), and `booking_seat.price_charged` depends on (booking, show_seat).
- **3NF.** There are no transitive dependencies. Theatre is reached through `screen`, so `movie_show` has no `theatre_id`. City is reached through `theatre`. A seat's category is stored on `seat`, not repeated on `show_seat`. There is no stored `booking.total_amount`, because it is the sum of `booking_seat.price_charged`.
- **BCNF.** Every determinant is a candidate key. The extra unique keys (`uq_show_slot`, `uq_seat_position`, `uq_show_seat`, `uq_webhook_event`) are candidate keys, and no other non-trivial functional dependency exists.
- **Deliberate snapshot.** `price_charged` is a point-in-time copy of the price. It is not redundant, because later repricing must not change past bookings.
- **Rule the schema cannot express.** `show_seat.seat_id` must belong to the show's screen. This is enforced when shows are created, because the sample load only joins `seat` on the show's `screen_id`.

## 4. Concurrency design

**Source of truth.** The `show_seat` table has exactly one row per (show, seat), guarded by `UNIQUE (show_id, seat_id)`. Double-booking is prevented by one rule: a seat can only move from `AVAILABLE` to `HELD`, and then to `BOOKED`, through a conditional `UPDATE`. A `CHECK` constraint keeps `status` and `booking_id` consistent.

**Pessimistic vs optimistic.** Holding is a single-statement compare-and-set, `UPDATE ... SET status='HELD' WHERE status='AVAILABLE'`.

- Seat contention is high and each transaction is short, so a long pessimistic `SELECT ... FOR UPDATE` held across user think-time would collapse throughput. The only row locks are the ones taken for the milliseconds of the `UPDATE`.
- The `AVAILABLE` predicate acts as the optimistic check. The loser of a race matches 0 rows, so the app compares `ROW_COUNT()` with the number of seats requested and rolls back on a short count. Hold requests are all-or-nothing.
- The `version` column on `show_seat` and `booking` supports optimistic updates from other flows, such as cancellation, and gives an audit trail.
- Rows are always touched in ascending `show_seat_id` order. This avoids deadlock cycles between overlapping multi-seat requests.

**Timed holds.** `booking.hold_expires_at` is the single source for expiry. Three mechanisms keep holds from being lost or leaked:

1. A hold attempt first releases any expired hold on the requested seats, so seats are never stuck.
2. A sweeper (`concurrency.sql` §3) runs every few seconds and frees expired `PENDING` bookings. It is idempotent and safe to run on many nodes.
3. Redis (recommended in production) holds a fast-path lock per seat, `SET hold:{show}:{seat} {booking} NX PX 600000`, taken for all requested seats in one Lua script. This absorbs the thundering herd before it reaches MySQL, and the key's TTL matches `hold_expires_at`. MySQL stays authoritative, so a Redis loss cannot cause a double booking. It only loses the cache of holds, and these are rebuilt from `booking` rows with status `PENDING`.

**Idempotent payment webhooks.** The gateway retries and reorders events.

- `INSERT IGNORE` into `payment_webhook_event`, keyed by `(gateway, gateway_event_id)`, is the gate. If `ROW_COUNT()` is 0, the event is a duplicate, so the handler commits and returns 200.
- Every later transition is conditional: `payment INITIATED→SUCCESS`, `booking PENDING→CONFIRMED` only if the hold is still live, `show_seat HELD→BOOKED`. Replays and reorderings do nothing.
- If payment arrives after expiry, the booking is not confirmed, and the payment should be marked `REFUND_PENDING`. This is the one case where money and seats disagree, so it needs an explicit path.

**Indexes and query paths**

| Index | Serves |
|---|---|
| `movie_show (screen_id, show_date, start_time)` UNIQUE | P2 lookup and slot clash prevention |
| `screen (theatre_id, screen_name)` UNIQUE | theatre → screens |
| `show_seat (show_id, seat_id)` UNIQUE | seat-map reads and the CAS update |
| `show_seat (show_id, status)` | availability counts |
| `booking (status, hold_expires_at)` | expiry sweeper |
| `payment_webhook_event (gateway, gateway_event_id)` UNIQUE | idempotency gate |

## 5. P2: shows at a theatre on a date

```sql
SET @theatre_id = 1;
SET @show_date  = CURDATE();

SELECT  t.name AS theatre, m.title AS movie, ms.language, ms.format,
        sc.screen_name, ms.show_id, ms.start_time,
        DATE_FORMAT(ms.start_time, '%h:%i %p') AS show_time
FROM    theatre t
JOIN    screen     sc ON sc.theatre_id = t.theatre_id
JOIN    movie_show ms ON ms.screen_id  = sc.screen_id
                     AND ms.show_date  = @show_date
                     AND ms.status     = 'SCHEDULED'
JOIN    movie      m  ON m.movie_id    = ms.movie_id
WHERE   t.theatre_id = @theatre_id
ORDER BY m.title, ms.language, ms.format, ms.start_time;
```

The plan reads `screen` by `theatre_id`, then seeks `movie_show` on the `(screen_id, show_date)` prefix, so no scan is needed. `queries.sql` also has the grouped, one-row-per-movie version for the UI and the "next 7 dates" date-picker query.

## 6. Proving it (suggested load test)

Fire N concurrent clients (for example k6 or a Python thread pool) at the same 4 seats of one show. Then run the audit queries at the end of `concurrency.sql` and check:

- Exactly one booking wins each seat.
- Both audit queries return zero rows.
- Webhooks replayed 5 times leave one `payment_webhook_event` row and one confirmation.
- After the hold TTL elapses, seats from abandoned holds return to `AVAILABLE`.
