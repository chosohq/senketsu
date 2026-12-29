ALTER TABLE books ADD note text;
CREATE SCHEMA audit;
CREATE TABLE audit.events (id bigserial);
