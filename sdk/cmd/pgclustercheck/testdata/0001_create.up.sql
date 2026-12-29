CREATE TYPE binding AS ENUM ('hard', 'soft');
CREATE TABLE books (id bigserial PRIMARY KEY, title text NOT NULL, cover binding);
CREATE VIEW titles AS SELECT title FROM books;
GRANT UPDATE(title) ON books TO PUBLIC;
