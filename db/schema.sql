PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS integrations (
  id             INTEGER PRIMARY KEY,
  kind           TEXT NOT NULL CHECK (kind IN ('github','discord','replay')),
  name           TEXT NOT NULL,
  config         TEXT NOT NULL DEFAULT '{}',
  sync_cursor    TEXT,
  last_synced_at TEXT,
  UNIQUE (kind, name)
);

CREATE TABLE IF NOT EXISTS incidents (
  id                INTEGER PRIMARY KEY,
  replay_name       TEXT UNIQUE,
  source            TEXT NOT NULL DEFAULT 'replay'
                    CHECK (source IN ('replay','alert','discord','manual')),
  alert_text        TEXT NOT NULL,
  status            TEXT NOT NULL DEFAULT 'open'
                    CHECK (status IN ('open','investigating','resolved')),
  summary           TEXT,
  insufficient_info INTEGER NOT NULL DEFAULT 0 CHECK (insufficient_info IN (0,1)),

  discord_channel_id TEXT,
  discord_thread_id  TEXT,
  started_at        TEXT NOT NULL CHECK (started_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
  resolved_at       TEXT CHECK (resolved_at IS NULL OR resolved_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),

  CHECK ((status = 'resolved') = (resolved_at IS NOT NULL))
);

CREATE TABLE IF NOT EXISTS evidence (
  id             INTEGER PRIMARY KEY,
  incident_id    INTEGER NOT NULL REFERENCES incidents(id) ON DELETE CASCADE,
  integration_id INTEGER REFERENCES integrations(id),
  source         TEXT NOT NULL CHECK (source IN ('replay','github','discord','alerts','web')),
  type           TEXT NOT NULL CHECK (type IN ('log','commit','pr','deploy','chat','web')),
  external_id    TEXT NOT NULL,
  url            TEXT,
  author         TEXT,
  content        TEXT NOT NULL,
  occurred_at    TEXT NOT NULL CHECK (occurred_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
  raw            TEXT,
  UNIQUE (incident_id, source, type, external_id)
);
CREATE INDEX IF NOT EXISTS idx_evidence_incident_time ON evidence (incident_id, occurred_at);

CREATE TABLE IF NOT EXISTS runbook_notes (
  id              INTEGER PRIMARY KEY,
  file_path       TEXT NOT NULL,
  heading         TEXT NOT NULL,
  content         TEXT NOT NULL,
  embedding       BLOB,
  embedding_model TEXT,
  updated_at      TEXT NOT NULL,
  UNIQUE (file_path, heading)
);

CREATE TABLE IF NOT EXISTS hypotheses (
  id          INTEGER PRIMARY KEY,
  incident_id INTEGER NOT NULL REFERENCES incidents(id) ON DELETE CASCADE,
  loop        INTEGER NOT NULL DEFAULT 1 CHECK (loop IN (1,2)),
  attempt     INTEGER NOT NULL DEFAULT 1,
  rank        INTEGER NOT NULL,
  cause       TEXT NOT NULL,
  confidence  TEXT CHECK (confidence IN ('high','medium','low')),
  next_check  TEXT,
  UNIQUE (incident_id, attempt, rank)
);

CREATE TABLE IF NOT EXISTS hypothesis_evidence (
  hypothesis_id INTEGER NOT NULL REFERENCES hypotheses(id) ON DELETE CASCADE,
  evidence_id   INTEGER REFERENCES evidence(id),
  note_id       INTEGER REFERENCES runbook_notes(id),
  CHECK ((evidence_id IS NULL) <> (note_id IS NULL))
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_he_evidence ON hypothesis_evidence (hypothesis_id, evidence_id)
  WHERE evidence_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_he_note ON hypothesis_evidence (hypothesis_id, note_id)
  WHERE note_id IS NOT NULL;

CREATE TRIGGER IF NOT EXISTS trg_proof_same_incident
BEFORE INSERT ON hypothesis_evidence
WHEN NEW.evidence_id IS NOT NULL
 AND (SELECT incident_id FROM evidence   WHERE id = NEW.evidence_id)
  <> (SELECT incident_id FROM hypotheses WHERE id = NEW.hypothesis_id)
BEGIN
  SELECT RAISE(ABORT, 'evidence belongs to a different incident');
END;

CREATE TRIGGER IF NOT EXISTS trg_proof_same_incident_update
BEFORE UPDATE ON hypothesis_evidence
WHEN NEW.evidence_id IS NOT NULL
 AND (SELECT incident_id FROM evidence   WHERE id = NEW.evidence_id)
  <> (SELECT incident_id FROM hypotheses WHERE id = NEW.hypothesis_id)
BEGIN
  SELECT RAISE(ABORT, 'evidence belongs to a different incident');
END;

CREATE TABLE IF NOT EXISTS feedback (
  id          INTEGER PRIMARY KEY,
  incident_id INTEGER NOT NULL REFERENCES incidents(id) ON DELETE CASCADE,
  attempt     INTEGER NOT NULL,
  solved      INTEGER NOT NULL CHECK (solved IN (0,1)),
  user_text   TEXT,
  created_at  TEXT NOT NULL,
  UNIQUE (incident_id, attempt)
);

CREATE TABLE IF NOT EXISTS reports (
  id          INTEGER PRIMARY KEY,
  incident_id INTEGER NOT NULL UNIQUE REFERENCES incidents(id) ON DELETE CASCADE,
  status      TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','final')),
  timeline    TEXT,
  root_cause  TEXT,
  fix         TEXT,
  follow_ups  TEXT,
  created_at  TEXT NOT NULL
);
