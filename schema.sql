-- =====================================================================
-- P1: BookMyShow-style booking engine  |  MySQL 8.0+ (InnoDB)
-- Run order: schema.sql -> sample_data.sql -> queries.sql
-- =====================================================================
CREATE DATABASE IF NOT EXISTS bookmyshow
  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE bookmyshow;

SET FOREIGN_KEY_CHECKS = 0;
DROP TABLE IF EXISTS payment_webhook_event, payment, booking_seat, show_seat, booking,
                     show_price, movie_show, seat, screen, theatre, city,
                     seat_category, movie, app_user;
SET FOREIGN_KEY_CHECKS = 1;

-- ---------- Reference / master data ----------------------------------
CREATE TABLE city (
  city_id    INT UNSIGNED NOT NULL AUTO_INCREMENT,
  name       VARCHAR(80)  NOT NULL,
  state      VARCHAR(80)  NOT NULL,
  PRIMARY KEY (city_id),
  UNIQUE KEY uq_city_name_state (name, state)
) ENGINE=InnoDB;

CREATE TABLE theatre (
  theatre_id INT UNSIGNED NOT NULL AUTO_INCREMENT,
  city_id    INT UNSIGNED NOT NULL,
  name       VARCHAR(120) NOT NULL,
  address    VARCHAR(255) NOT NULL,
  PRIMARY KEY (theatre_id),
  UNIQUE KEY uq_theatre_city_name (city_id, name),
  CONSTRAINT fk_theatre_city FOREIGN KEY (city_id) REFERENCES city (city_id)
) ENGINE=InnoDB;

CREATE TABLE screen (
  screen_id   INT UNSIGNED NOT NULL AUTO_INCREMENT,
  theatre_id  INT UNSIGNED NOT NULL,
  screen_name VARCHAR(40)  NOT NULL,
  PRIMARY KEY (screen_id),
  UNIQUE KEY uq_screen_theatre_name (theatre_id, screen_name),   -- also serves FK lookups by theatre
  CONSTRAINT fk_screen_theatre FOREIGN KEY (theatre_id) REFERENCES theatre (theatre_id)
) ENGINE=InnoDB;

CREATE TABLE seat_category (
  category_id TINYINT UNSIGNED NOT NULL AUTO_INCREMENT,
  name        VARCHAR(30) NOT NULL,                              -- SILVER / GOLD / RECLINER
  PRIMARY KEY (category_id),
  UNIQUE KEY uq_seat_category_name (name)
) ENGINE=InnoDB;

CREATE TABLE seat (                                              -- physical seat in a screen
  seat_id     INT UNSIGNED NOT NULL AUTO_INCREMENT,
  screen_id   INT UNSIGNED NOT NULL,
  row_label   VARCHAR(3)   NOT NULL,
  seat_number SMALLINT UNSIGNED NOT NULL,
  category_id TINYINT UNSIGNED NOT NULL,
  PRIMARY KEY (seat_id),
  UNIQUE KEY uq_seat_position (screen_id, row_label, seat_number),
  KEY ix_seat_category (category_id),
  CONSTRAINT fk_seat_screen   FOREIGN KEY (screen_id)   REFERENCES screen (screen_id),
  CONSTRAINT fk_seat_category FOREIGN KEY (category_id) REFERENCES seat_category (category_id)
) ENGINE=InnoDB;

CREATE TABLE movie (
  movie_id     INT UNSIGNED NOT NULL AUTO_INCREMENT,
  title        VARCHAR(200) NOT NULL,
  duration_min SMALLINT UNSIGNED NOT NULL,
  certificate  ENUM('U','UA','A','S') NOT NULL,
  release_date DATE NOT NULL,
  PRIMARY KEY (movie_id),
  UNIQUE KEY uq_movie_title_release (title, release_date),
  CONSTRAINT ck_movie_duration CHECK (duration_min > 0)
) ENGINE=InnoDB;

CREATE TABLE app_user (
  user_id INT UNSIGNED NOT NULL AUTO_INCREMENT,
  name    VARCHAR(120) NOT NULL,
  email   VARCHAR(190) NOT NULL,
  phone   VARCHAR(20)  NOT NULL,
  PRIMARY KEY (user_id),
  UNIQUE KEY uq_user_email (email),
  UNIQUE KEY uq_user_phone (phone)
) ENGINE=InnoDB;

-- ---------- Shows ----------------------------------------------------
CREATE TABLE movie_show (                                        -- "show" is a MySQL keyword, so movie_show
  show_id    BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  screen_id  INT UNSIGNED NOT NULL,
  movie_id   INT UNSIGNED NOT NULL,
  show_date  DATE NOT NULL,                                      -- business date shown in the date-picker
  start_time TIME NOT NULL,                                      -- a 00:30 show still belongs to the previous business date
  language   VARCHAR(30) NOT NULL,
  format     ENUM('2D','3D','IMAX 2D','IMAX 3D','4DX') NOT NULL DEFAULT '2D',
  status     ENUM('SCHEDULED','CANCELLED','COMPLETED') NOT NULL DEFAULT 'SCHEDULED',
  PRIMARY KEY (show_id),
  -- one show per screen per slot; leftmost prefix (screen_id, show_date) drives the P2 lookup
  UNIQUE KEY uq_show_slot (screen_id, show_date, start_time),
  KEY ix_show_date_movie (show_date, movie_id),
  KEY ix_show_movie (movie_id),
  CONSTRAINT fk_show_screen FOREIGN KEY (screen_id) REFERENCES screen (screen_id),
  CONSTRAINT fk_show_movie  FOREIGN KEY (movie_id)  REFERENCES movie (movie_id)
) ENGINE=InnoDB;

CREATE TABLE show_price (                                        -- price depends on (show, category)
  show_id     BIGINT UNSIGNED  NOT NULL,
  category_id TINYINT UNSIGNED NOT NULL,
  price       DECIMAL(10,2)    NOT NULL,
  PRIMARY KEY (show_id, category_id),
  CONSTRAINT ck_price_positive CHECK (price >= 0),
  CONSTRAINT fk_price_show     FOREIGN KEY (show_id)     REFERENCES movie_show (show_id),
  CONSTRAINT fk_price_category FOREIGN KEY (category_id) REFERENCES seat_category (category_id)
) ENGINE=InnoDB;

-- ---------- Booking / inventory --------------------------------------
CREATE TABLE booking (
  booking_id      BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  user_id         INT UNSIGNED    NOT NULL,
  show_id         BIGINT UNSIGNED NOT NULL,
  status          ENUM('PENDING','CONFIRMED','EXPIRED','CANCELLED','FAILED') NOT NULL DEFAULT 'PENDING',
  hold_expires_at DATETIME(3)     NOT NULL,                      -- the timed hold: PENDING + now > this = expired
  created_at      DATETIME(3)     NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  version         INT UNSIGNED    NOT NULL DEFAULT 0,            -- optimistic lock
  PRIMARY KEY (booking_id),
  KEY ix_booking_sweeper (status, hold_expires_at),              -- expiry sweeper
  KEY ix_booking_user (user_id, created_at),
  KEY ix_booking_show (show_id),
  CONSTRAINT fk_booking_user FOREIGN KEY (user_id) REFERENCES app_user (user_id),
  CONSTRAINT fk_booking_show FOREIGN KEY (show_id) REFERENCES movie_show (show_id)
) ENGINE=InnoDB;

CREATE TABLE show_seat (                                         -- THE contended row: one per (show, seat)
  show_seat_id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  show_id      BIGINT UNSIGNED NOT NULL,
  seat_id      INT UNSIGNED    NOT NULL,
  status       ENUM('AVAILABLE','HELD','BOOKED') NOT NULL DEFAULT 'AVAILABLE',
  booking_id   BIGINT UNSIGNED NULL,                             -- current holder; NULL when AVAILABLE
  version      INT UNSIGNED    NOT NULL DEFAULT 0,               -- optimistic lock / audit of changes
  PRIMARY KEY (show_seat_id),
  UNIQUE KEY uq_show_seat (show_id, seat_id),                    -- a seat can exist once per show
  KEY ix_show_seat_status (show_id, status),                     -- availability counts / seat map
  KEY ix_show_seat_booking (booking_id),
  CONSTRAINT ck_show_seat_state CHECK (
        (status = 'AVAILABLE' AND booking_id IS NULL)
     OR (status IN ('HELD','BOOKED') AND booking_id IS NOT NULL)),
  CONSTRAINT fk_ss_show    FOREIGN KEY (show_id)    REFERENCES movie_show (show_id),
  CONSTRAINT fk_ss_seat    FOREIGN KEY (seat_id)    REFERENCES seat (seat_id),
  CONSTRAINT fk_ss_booking FOREIGN KEY (booking_id) REFERENCES booking (booking_id)
) ENGINE=InnoDB;

CREATE TABLE booking_seat (                                      -- permanent line items (history survives expiry)
  booking_id     BIGINT UNSIGNED NOT NULL,
  show_seat_id   BIGINT UNSIGNED NOT NULL,
  price_charged  DECIMAL(10,2)   NOT NULL,                       -- snapshot of show_price at hold time
  PRIMARY KEY (booking_id, show_seat_id),
  KEY ix_bs_show_seat (show_seat_id),
  CONSTRAINT fk_bs_booking   FOREIGN KEY (booking_id)   REFERENCES booking (booking_id),
  CONSTRAINT fk_bs_show_seat FOREIGN KEY (show_seat_id) REFERENCES show_seat (show_seat_id)
) ENGINE=InnoDB;

-- ---------- Payments + idempotent webhooks ---------------------------
CREATE TABLE payment (                                           -- one row per payment attempt
  payment_id       BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  booking_id       BIGINT UNSIGNED NOT NULL,
  gateway          VARCHAR(30)  NOT NULL,
  gateway_order_id VARCHAR(100) NOT NULL,
  amount           DECIMAL(10,2) NOT NULL,
  currency         CHAR(3)      NOT NULL DEFAULT 'INR',
  status           ENUM('INITIATED','SUCCESS','FAILED','REFUND_PENDING','REFUNDED') NOT NULL DEFAULT 'INITIATED',
  created_at       DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at       DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
  PRIMARY KEY (payment_id),
  UNIQUE KEY uq_payment_gateway_order (gateway, gateway_order_id),
  KEY ix_payment_booking (booking_id),
  CONSTRAINT fk_payment_booking FOREIGN KEY (booking_id) REFERENCES booking (booking_id)
) ENGINE=InnoDB;

CREATE TABLE payment_webhook_event (                             -- the idempotency ledger
  event_id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  gateway          VARCHAR(30)  NOT NULL,
  gateway_event_id VARCHAR(100) NOT NULL,                        -- the gateway's own unique event id
  payment_id       BIGINT UNSIGNED NULL,
  event_type       VARCHAR(50)  NOT NULL,                        -- payment.captured, payment.failed, ...
  payload          JSON         NOT NULL,
  received_at      DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (event_id),
  UNIQUE KEY uq_webhook_event (gateway, gateway_event_id),       -- duplicate delivery -> insert fails/ignored
  KEY ix_webhook_payment (payment_id),
  CONSTRAINT fk_webhook_payment FOREIGN KEY (payment_id) REFERENCES payment (payment_id)
) ENGINE=InnoDB;
