-- Assistant DB (todo/ai.md A5): todos, events and reminders.
-- Applied by ../scripts/assistant.sh db. Safe to run again after an edit.
-- All "what day is it" logic runs in Europe/Vienna, set on each function.

CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE TABLE IF NOT EXISTS todos (
  id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  chat_id      bigint      NOT NULL,            -- Telegram chat = whose list it is
  text         text        NOT NULL CHECK (char_length(text) BETWEEN 1 AND 500),
  status       text        NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'done', 'dropped')),
  due          timestamptz NOT NULL,
  has_time     boolean     NOT NULL DEFAULT false, -- false: only the day was given
  remind_at    timestamptz,                     -- NULL = reminder already sent
  done_at      timestamptz,
  calendar_uid text        UNIQUE,              -- set when it should be in Radicale
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS todos_open   ON todos (chat_id, due)  WHERE status = 'open';
CREATE INDEX IF NOT EXISTS todos_remind ON todos (remind_at)     WHERE status = 'open';

-- One row per handled message, so a retry from the bot never applies twice.
CREATE TABLE IF NOT EXISTS inbox_log (
  message_id text PRIMARY KEY,
  chat_id    bigint      NOT NULL,
  text       text        NOT NULL,
  results    jsonb       NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Date and time the user gave (either may be NULL) -> due moment.
-- Nothing given: tomorrow 09:00. Only a time: its next occurrence.
-- Only a day: 09:00, or later today if that has passed.
CREATE OR REPLACE FUNCTION todo_due(p_date date, p_time time, p_now timestamptz DEFAULT now())
RETURNS timestamptz LANGUAGE plpgsql STABLE SET timezone = 'Europe/Vienna' AS $$
DECLARE
  l_now timestamp := p_now::timestamp;
  l_day date      := coalesce(p_date, l_now::date + CASE WHEN p_time IS NULL THEN 1 ELSE 0 END);
  l_due timestamp;
BEGIN
  IF p_time IS NOT NULL THEN
    l_due := l_day + p_time;
    IF p_date IS NULL AND l_due <= l_now THEN l_due := l_due + interval '1 day'; END IF;
    RETURN l_due::timestamptz;
  END IF;
  l_due := l_day + time '09:00';
  IF l_day = l_now::date AND l_due <= l_now THEN l_due := l_day + time '18:00'; END IF;
  IF l_day = l_now::date AND l_due <= l_now THEN RETURN p_now + interval '1 hour'; END IF;
  RETURN l_due::timestamptz;
END $$;

-- Row -> what the workflow needs for the reply and the calendar.
CREATE OR REPLACE FUNCTION todo_json(t todos, p_result text, p_calendar text DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE SET timezone = 'Europe/Vienna' AS $$
  SELECT jsonb_build_object(
    'result', p_result, 'id', t.id, 'text', t.text, 'has_time', t.has_time,
    'day',  to_char(t.due, 'YYYY-MM-DD'),
    'time', CASE WHEN t.has_time THEN to_char(t.due, 'HH24:MI') END,
    'overdue', t.due < now(),
    'calendar', p_calendar,           -- put | delete | null
    'uid', t.calendar_uid,
    'start_utc', to_char(t.due AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MISS"Z"'),
    'end_utc',   to_char((t.due + interval '1 hour') AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MISS"Z"'),
    'start_day', to_char(t.due, 'YYYYMMDD'),
    'end_day',   to_char(t.due + interval '1 day', 'YYYYMMDD'))
$$;

-- Events are announced an hour ahead, everything else when it is due.
CREATE OR REPLACE FUNCTION todo_remind_at(p_due timestamptz, p_event boolean, p_now timestamptz DEFAULT now())
RETURNS timestamptz LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_event AND p_due - interval '1 hour' > p_now
              THEN p_due - interval '1 hour' ELSE p_due END
$$;

-- Applies one message's actions in one transaction and returns one result each.
-- p_actions: [{action, id, text, date, time, calendar, repeat}], already
-- validated by the "Check actions" node.
CREATE OR REPLACE FUNCTION apply_actions(p_chat bigint, p_message_id text, p_text text, p_actions jsonb)
RETURNS jsonb LANGUAGE plpgsql SET timezone = 'Europe/Vienna' AS $$
DECLARE
  a       jsonb;
  t       todos;
  results jsonb := '[]';
  l_date  date;
  l_time  time;
  l_due   timestamptz;
  l_text  text;
  l_cal   boolean;
BEGIN
  -- One message at a time per chat, so a parallel retry waits, then sees the log.
  PERFORM pg_advisory_xact_lock(p_chat);
  IF p_message_id IS NOT NULL THEN
    SELECT l.results INTO results FROM inbox_log l WHERE l.message_id = p_message_id;
    IF FOUND THEN RETURN results; END IF;
    results := '[]';
  END IF;

  FOR a IN SELECT * FROM jsonb_array_elements(p_actions) LOOP
    l_date := (a->>'date')::date;
    l_time := (a->>'time')::time;
    l_text := left(trim(a->>'text'), 500);
    l_cal  := coalesce((a->>'calendar')::boolean, false);
    l_due  := todo_due(l_date, l_time);
    t      := NULL;

    IF a->>'action' = 'list' THEN
      results := results || jsonb_build_object('result', 'list', 'items', coalesce(
        (SELECT jsonb_agg(todo_json(o, 'open') ORDER BY o.due, o.id)
           FROM todos o WHERE o.chat_id = p_chat AND o.status = 'open'), '[]'));

    ELSIF a->>'action' = 'add' AND coalesce(l_text, '') <> '' THEN
      IF coalesce(a->>'repeat', 'none') <> 'none' THEN
        results := results || jsonb_build_object('result', 'repeat', 'text', l_text,
          'repeat', a->>'repeat', 'time', to_char(coalesce(l_time, '09:00'), 'HH24:MI'));
        CONTINUE;
      END IF;
      IF l_date IS NOT NULL AND l_due <= now() THEN
        results := results || jsonb_build_object('result', 'past', 'text', l_text);
        CONTINUE;
      END IF;
      -- Same todo already open? The digits must match too: "invoice 12" is not
      -- "invoice 13".
      SELECT o.* INTO t FROM todos o
       WHERE o.chat_id = p_chat AND o.status = 'open'
         AND similarity(lower(o.text), lower(l_text)) >= 0.7
         AND regexp_replace(o.text, '\D', '', 'g') = regexp_replace(l_text, '\D', '', 'g')
       ORDER BY similarity(lower(o.text), lower(l_text)) DESC, o.id LIMIT 1;
      IF t.id IS NULL THEN
        INSERT INTO todos (chat_id, text, due, has_time, remind_at)
        VALUES (p_chat, l_text, l_due, l_time IS NOT NULL,
                todo_remind_at(l_due, l_cal AND l_time IS NOT NULL))
        RETURNING * INTO t;
        a := a || '{"outcome": "added"}';
      ELSIF l_date IS NOT NULL OR l_time IS NOT NULL THEN
        UPDATE todos SET due = l_due, has_time = l_time IS NOT NULL,
               remind_at = todo_remind_at(l_due, (l_cal OR calendar_uid IS NOT NULL) AND l_time IS NOT NULL)
         WHERE id = t.id RETURNING * INTO t;
        a := a || '{"outcome": "moved"}';
      ELSE
        a := a || '{"outcome": "duplicate"}';
      END IF;
      -- The uid is stored before Radicale confirms. If that PUT fails, the next
      -- move of this todo writes the event again under the same uid.
      IF l_cal AND t.calendar_uid IS NULL THEN
        UPDATE todos SET calendar_uid = 'todo-' || id || '@assistant' WHERE id = t.id RETURNING * INTO t;
      END IF;
      results := results || todo_json(t, a->>'outcome',
        CASE WHEN l_cal OR (a->>'outcome' = 'moved' AND t.calendar_uid IS NOT NULL) THEN 'put' END);

    ELSIF a->>'action' IN ('done', 'drop', 'snooze') THEN
      SELECT * INTO t FROM todos
       WHERE id = (a->>'id')::bigint AND chat_id = p_chat AND status = 'open';
      IF t.id IS NULL THEN
        results := results || jsonb_build_object('result', 'not_found', 'id', a->'id', 'text', l_text);
      ELSIF a->>'action' = 'done' THEN
        UPDATE todos SET status = 'done', done_at = now() WHERE id = t.id RETURNING * INTO t;
        results := results || todo_json(t, 'done');
      ELSIF a->>'action' = 'drop' THEN
        UPDATE todos SET status = 'dropped' WHERE id = t.id RETURNING * INTO t;
        results := results || todo_json(t, 'dropped', CASE WHEN t.calendar_uid IS NOT NULL THEN 'delete' END);
      ELSIF l_date IS NOT NULL AND l_due <= now() THEN
        results := results || jsonb_build_object('result', 'past', 'text', t.text);
      ELSE
        UPDATE todos SET due = l_due, has_time = l_time IS NOT NULL,
               remind_at = todo_remind_at(l_due, calendar_uid IS NOT NULL AND l_time IS NOT NULL)
         WHERE id = t.id RETURNING * INTO t;
        results := results || todo_json(t, 'moved', CASE WHEN t.calendar_uid IS NOT NULL THEN 'put' END);
      END IF;

    ELSE
      results := results || jsonb_build_object('result', 'unclear');
    END IF;
  END LOOP;

  IF p_message_id IS NOT NULL THEN
    INSERT INTO inbox_log (message_id, chat_id, text, results) VALUES (p_message_id, p_chat, p_text, results);
  END IF;
  RETURN results;
END $$;

-- One row per chat that has something open or finished something today.
-- Streak: days in a row with at least one todo done, counted from today, or
-- from yesterday while today has none yet.
CREATE OR REPLACE FUNCTION recap()
RETURNS TABLE (chat_id bigint, today text, done jsonb, open jsonb, streak int)
LANGUAGE sql STABLE SET timezone = 'Europe/Vienna' AS $$
  WITH days AS (
    SELECT t.chat_id, t.done_at::date AS d FROM todos t WHERE t.status = 'done' GROUP BY 1, 2
  ), runs AS (
    SELECT chat_id, d, d - (row_number() OVER (PARTITION BY chat_id ORDER BY d))::int AS run FROM days
  ), streaks AS (
    SELECT chat_id, count(*)::int AS n FROM runs GROUP BY chat_id, run
    HAVING max(d) >= current_date - 1
  )
  SELECT c.chat_id, to_char(now(), 'YYYY-MM-DD'), x.done, x.open, coalesce(s.n, 0)
    FROM (SELECT DISTINCT t.chat_id FROM todos t) c
    CROSS JOIN LATERAL (
      SELECT
        coalesce(jsonb_agg(todo_json(t, 'done') ORDER BY t.done_at)
                 FILTER (WHERE t.status = 'done' AND t.done_at::date = current_date), '[]') AS done,
        coalesce(jsonb_agg(todo_json(t, 'open') || jsonb_build_object('age', current_date - t.created_at::date)
                           ORDER BY t.due, t.id)
                 FILTER (WHERE t.status = 'open'), '[]') AS open
      FROM todos t WHERE t.chat_id = c.chat_id
    ) x
    LEFT JOIN streaks s ON s.chat_id = c.chat_id
   WHERE x.done <> '[]' OR x.open <> '[]'
$$;
