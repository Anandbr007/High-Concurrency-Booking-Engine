-- =====================================================================
-- P2: all shows on a date at a theatre, with timings
-- =====================================================================
USE bookmyshow;
SET @theatre_id = 1;
SET @show_date  = CURDATE();

-- P2 (main): one row per show, in the order the UI lists them (movie -> language/format -> time)
SELECT  t.name                                   AS theatre,
        m.title                                  AS movie,
        ms.language,
        ms.format,
        sc.screen_name,
        ms.show_id,
        ms.start_time,
        DATE_FORMAT(ms.start_time, '%h:%i %p')   AS show_time
FROM    theatre t
JOIN    screen     sc ON sc.theatre_id = t.theatre_id
JOIN    movie_show ms ON ms.screen_id  = sc.screen_id
                     AND ms.show_date  = @show_date
                     AND ms.status     = 'SCHEDULED'
JOIN    movie      m  ON m.movie_id    = ms.movie_id
WHERE   t.theatre_id = @theatre_id
ORDER BY m.title, ms.language, ms.format, ms.start_time;

-- P2 (UI shape): one row per movie with all its timings, like the reference screenshot
SELECT  m.title AS movie, ms.language, ms.format,
        GROUP_CONCAT(DATE_FORMAT(ms.start_time, '%h:%i %p') ORDER BY ms.start_time SEPARATOR ' | ') AS show_timings
FROM    screen sc
JOIN    movie_show ms ON ms.screen_id = sc.screen_id
                     AND ms.show_date = @show_date AND ms.status = 'SCHEDULED'
JOIN    movie m ON m.movie_id = ms.movie_id
WHERE   sc.theatre_id = @theatre_id
GROUP BY m.movie_id, m.title, ms.language, ms.format
ORDER BY m.title, ms.language;

-- Date-picker: the next 7 dates (today + 6) that have at least one show at this theatre
SELECT DISTINCT ms.show_date
FROM   screen sc
JOIN   movie_show ms ON ms.screen_id = sc.screen_id
WHERE  sc.theatre_id = @theatre_id
  AND  ms.status = 'SCHEDULED'
  AND  ms.show_date BETWEEN CURDATE() AND DATE_ADD(CURDATE(), INTERVAL 6 DAY)
ORDER BY ms.show_date;
