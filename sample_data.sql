-- Sample data. Run after schema.sql on an empty database (ids rely on fresh AUTO_INCREMENT).
USE bookmyshow;

INSERT INTO city (name, state) VALUES ('Bengaluru','Karnataka'), ('Hyderabad','Telangana');

INSERT INTO theatre (city_id, name, address) VALUES
 (1, 'PVR Orion Mall',  'Dr Rajkumar Rd, Rajajinagar, Bengaluru'),
 (1, 'INOX Garuda Mall','Magrath Rd, Ashok Nagar, Bengaluru'),
 (2, 'PVR Next Galleria','Panjagutta, Hyderabad');

INSERT INTO screen (theatre_id, screen_name) VALUES
 (1,'Screen 1'), (1,'Screen 2'), (2,'Screen 1'), (3,'Screen 1');

INSERT INTO seat_category (name) VALUES ('SILVER'), ('GOLD'), ('RECLINER');

-- 3 rows x 4 seats per screen: A = RECLINER(3), B = GOLD(2), C = SILVER(1)
INSERT INTO seat (screen_id, row_label, seat_number, category_id)
SELECT sc.screen_id, r.row_label, n.n, r.category_id
FROM screen sc
JOIN (SELECT 'A' AS row_label, 3 AS category_id UNION ALL
      SELECT 'B', 2 UNION ALL SELECT 'C', 1) r
JOIN (SELECT 1 AS n UNION ALL SELECT 2 UNION ALL SELECT 3 UNION ALL SELECT 4) n;

INSERT INTO movie (title, duration_min, certificate, release_date) VALUES
 ('Interstellar', 169, 'UA', '2014-11-07'),
 ('Oppenheimer',  180, 'A',  '2023-07-21'),
 ('Inception',    148, 'UA', '2010-07-16');

INSERT INTO app_user (name, email, phone) VALUES
 ('Asha Rao',   'asha@example.com',  '+91-9000000001'),
 ('Vikram Nair','vikram@example.com','+91-9000000002'),
 ('Meera Iyer', 'meera@example.com', '+91-9000000003');

-- Shows are relative to today so P2 always returns rows.
INSERT INTO movie_show (screen_id, movie_id, show_date, start_time, language, format) VALUES
 (1, 1, CURDATE(), '10:00:00', 'English', 'IMAX 2D'),   -- show 1
 (1, 1, CURDATE(), '14:00:00', 'English', 'IMAX 2D'),   -- show 2
 (1, 2, CURDATE(), '18:30:00', 'English', '2D'),        -- show 3
 (2, 3, CURDATE(), '11:15:00', 'English', '2D'),        -- show 4
 (2, 3, CURDATE(), '21:45:00', 'Hindi',   '2D'),        -- show 5
 (1, 1, DATE_ADD(CURDATE(), INTERVAL 1 DAY), '10:00:00', 'English', 'IMAX 2D'), -- show 6
 (3, 2, CURDATE(), '19:00:00', 'English', '2D');        -- show 7 (other theatre)

INSERT INTO show_price (show_id, category_id, price)
SELECT ms.show_id, c.category_id,
       CASE c.name WHEN 'SILVER' THEN 200 WHEN 'GOLD' THEN 350 ELSE 600 END
         + CASE WHEN ms.format LIKE 'IMAX%' THEN 100 ELSE 0 END
FROM movie_show ms CROSS JOIN seat_category c;

-- Seat inventory: one row per (show, physical seat of the show's screen)
INSERT INTO show_seat (show_id, seat_id)
SELECT ms.show_id, st.seat_id
FROM movie_show ms JOIN seat st ON st.screen_id = ms.screen_id
ORDER BY ms.show_id, st.seat_id;

-- Booking 1: Asha, show 1, seats A1+A2, paid and confirmed
INSERT INTO booking (user_id, show_id, status, hold_expires_at, created_at)
VALUES (1, 1, 'CONFIRMED', NOW(3) + INTERVAL 10 MINUTE, NOW(3) - INTERVAL 5 MINUTE);

-- Booking 2: Vikram, show 1, seat B1, still on a live 10 minute hold
INSERT INTO booking (user_id, show_id, status, hold_expires_at)
VALUES (2, 1, 'PENDING', NOW(3) + INTERVAL 10 MINUTE);

INSERT INTO booking_seat (booking_id, show_seat_id, price_charged)
SELECT 1, ss.show_seat_id, sp.price
FROM show_seat ss JOIN seat st ON st.seat_id = ss.seat_id
JOIN show_price sp ON sp.show_id = ss.show_id AND sp.category_id = st.category_id
WHERE ss.show_id = 1 AND st.screen_id = 1 AND st.row_label = 'A' AND st.seat_number IN (1,2);

INSERT INTO booking_seat (booking_id, show_seat_id, price_charged)
SELECT 2, ss.show_seat_id, sp.price
FROM show_seat ss JOIN seat st ON st.seat_id = ss.seat_id
JOIN show_price sp ON sp.show_id = ss.show_id AND sp.category_id = st.category_id
WHERE ss.show_id = 1 AND st.screen_id = 1 AND st.row_label = 'B' AND st.seat_number = 1;

UPDATE show_seat ss JOIN booking_seat bs ON bs.show_seat_id = ss.show_seat_id
SET ss.status = IF(bs.booking_id = 1, 'BOOKED', 'HELD'), ss.booking_id = bs.booking_id, ss.version = ss.version + 1;

INSERT INTO payment (booking_id, gateway, gateway_order_id, amount, status)
VALUES (1, 'razorpay', 'order_N0001', 1400.00, 'SUCCESS'),
       (2, 'razorpay', 'order_N0002',  450.00, 'INITIATED');

INSERT INTO payment_webhook_event (gateway, gateway_event_id, payment_id, event_type, payload)
VALUES ('razorpay', 'evt_1001', 1, 'payment.captured',
        JSON_OBJECT('order_id','order_N0001','amount',1400.00,'status','captured'));
