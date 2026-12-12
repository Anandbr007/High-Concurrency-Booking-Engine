
USE bookmyshow;
SET @show_id = 1, @user_id = 3, @hold_minutes = 10;

-- ---- 1. HOLD seats (A3, A4 on show 1) ---------------------------------
-- Rows are touched in ascending show_seat_id order everywhere -> no deadlock cycles.
START TRANSACTION;

  -- 1a. Lazily release any expired holds on the requested seats.
  UPDATE show_seat ss
  JOIN   booking b ON b.booking_id = ss.booking_id
  SET    ss.status = 'AVAILABLE', ss.booking_id = NULL, ss.version = ss.version + 1,
         b.status  = 'EXPIRED',   b.version = b.version + 1
  WHERE  ss.show_id = @show_id
    AND  ss.seat_id IN (SELECT seat_id FROM seat WHERE screen_id = 1 AND row_label = 'A' AND seat_number IN (3,4))
    AND  ss.status = 'HELD' AND b.status = 'PENDING' AND b.hold_expires_at < NOW(3);

  INSERT INTO booking (user_id, show_id, status, hold_expires_at)
  VALUES (@user_id, @show_id, 'PENDING', NOW(3) + INTERVAL @hold_minutes MINUTE);
  SET @booking_id = LAST_INSERT_ID();

  -- 1b. Atomic compare-and-set. InnoDB row-locks each matched row; the loser of a race
  --     re-evaluates status='AVAILABLE' after the winner commits and matches 0 rows.
  UPDATE show_seat ss
  JOIN   seat st ON st.seat_id = ss.seat_id
  SET    ss.status = 'HELD', ss.booking_id = @booking_id, ss.version = ss.version + 1
  WHERE  ss.show_id = @show_id AND ss.status = 'AVAILABLE'
    AND  st.screen_id = 1 AND st.row_label = 'A' AND st.seat_number IN (3,4);
  SET @got = ROW_COUNT();              -- app: if @got <> number requested -> ROLLBACK ("seat taken")

  INSERT INTO booking_seat (booking_id, show_seat_id, price_charged)
  SELECT ss.booking_id, ss.show_seat_id, sp.price
  FROM   show_seat ss JOIN seat st ON st.seat_id = ss.seat_id
  JOIN   show_price sp ON sp.show_id = ss.show_id AND sp.category_id = st.category_id
  WHERE  ss.booking_id = @booking_id;
COMMIT;   -- or ROLLBACK when @got is short: nothing is held, nothing is lost

-- ---- 2. WEBHOOK: payment.captured, idempotent -------------------------
SET @gw = 'razorpay', @evt = 'evt_2001', @order = 'order_N0003';
START TRANSACTION;
  -- 2a. The unique key (gateway, gateway_event_id) is the idempotency gate.
  INSERT IGNORE INTO payment_webhook_event (gateway, gateway_event_id, payment_id, event_type, payload)
  SELECT @gw, @evt, p.payment_id, 'payment.captured', JSON_OBJECT('order_id', @order)
  FROM payment p WHERE p.gateway = @gw AND p.gateway_order_id = @order;
  SET @fresh = ROW_COUNT();            -- 0 => duplicate delivery: COMMIT and return 200, do nothing else

  -- 2b. State transitions are conditional, so replays and reorderings are harmless.
  UPDATE payment SET status = 'SUCCESS'
  WHERE  gateway = @gw AND gateway_order_id = @order AND status = 'INITIATED' AND @fresh = 1;

  UPDATE booking b JOIN payment p ON p.booking_id = b.booking_id
  SET    b.status = 'CONFIRMED', b.version = b.version + 1
  WHERE  p.gateway = @gw AND p.gateway_order_id = @order
    AND  b.status = 'PENDING' AND b.hold_expires_at >= NOW(3) AND @fresh = 1;
  SET @confirmed = ROW_COUNT();        -- 0 on a fresh event => paid after the hold expired: mark REFUND_PENDING

  UPDATE show_seat ss JOIN payment p ON p.booking_id = ss.booking_id
  SET    ss.status = 'BOOKED', ss.version = ss.version + 1
  WHERE  p.gateway = @gw AND p.gateway_order_id = @order AND ss.status = 'HELD' AND @confirmed > 0;
COMMIT;

-- ---- 3. EXPIRY SWEEPER (run every few seconds; safe to run concurrently) -
START TRANSACTION;
  UPDATE show_seat ss JOIN booking b ON b.booking_id = ss.booking_id
  SET    ss.status = 'AVAILABLE', ss.booking_id = NULL, ss.version = ss.version + 1
  WHERE  b.status = 'PENDING' AND b.hold_expires_at < NOW(3) AND ss.status = 'HELD';
  UPDATE booking SET status = 'EXPIRED', version = version + 1
  WHERE  status = 'PENDING' AND hold_expires_at < NOW(3);
COMMIT;

-- ---- 4. Integrity audit: must always return zero rows ---------------------
SELECT show_id, seat_id, COUNT(*) FROM show_seat GROUP BY show_id, seat_id HAVING COUNT(*) > 1;
SELECT ss.show_seat_id FROM show_seat ss
LEFT JOIN booking b ON b.booking_id = ss.booking_id
WHERE ss.status IN ('HELD','BOOKED') AND (b.booking_id IS NULL OR b.status NOT IN ('PENDING','CONFIRMED'));
