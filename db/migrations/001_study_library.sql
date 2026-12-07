CREATE EXTENSION IF NOT EXISTS vector;
CREATE ROLE baselar LOGIN PASSWORD 'baselar-runtime';
CREATE TABLE documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  filename text NOT NULL,
  source_hash text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE document_files (
  document_id uuid PRIMARY KEY REFERENCES documents ON DELETE CASCADE,
  bytes bytea NOT NULL CHECK (octet_length(bytes) BETWEEN 1 AND 26214400)
);
CREATE TABLE ingestion_jobs (
  document_id uuid PRIMARY KEY REFERENCES documents ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued','processing','ready','failed')),
  attempts integer NOT NULL DEFAULT 0,
  due_at timestamptz NOT NULL DEFAULT now(),
  lease_until timestamptz,
  token uuid,
  failure_code text,
  retryable boolean NOT NULL DEFAULT false
);
CREATE TABLE extraction_snapshots (
  document_id uuid PRIMARY KEY REFERENCES documents ON DELETE CASCADE,
  version text NOT NULL
);
CREATE TABLE page_text (
  document_id uuid REFERENCES extraction_snapshots ON DELETE CASCADE,
  page integer CHECK (page > 0),
  text text NOT NULL,
  PRIMARY KEY (document_id, page)
);
CREATE TABLE passages (
  document_id uuid,
  ordinal integer CHECK (ordinal >= 0),
  page integer NOT NULL,
  text text NOT NULL CHECK (length(text) > 0),
  PRIMARY KEY (document_id, ordinal),
  FOREIGN KEY (document_id, page) REFERENCES page_text ON DELETE CASCADE
);
CREATE TABLE passage_embeddings (
  document_id uuid,
  ordinal integer,
  profile text,
  input_hash text NOT NULL,
  embedding vector(768) NOT NULL,
  PRIMARY KEY (document_id, ordinal, profile),
  FOREIGN KEY (document_id, ordinal) REFERENCES passages ON DELETE CASCADE
);
GRANT SELECT, INSERT ON documents, document_files, extraction_snapshots, passages, page_text TO baselar;
GRANT SELECT, INSERT, UPDATE ON ingestion_jobs, passage_embeddings TO baselar;
