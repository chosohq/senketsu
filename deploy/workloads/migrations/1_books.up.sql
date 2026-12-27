CREATE TABLE books (id integer PRIMARY KEY);
CREATE TABLE pending (id integer PRIMARY KEY);
GRANT SELECT, INSERT ON books TO library_runtime;
GRANT SELECT, INSERT, DELETE ON pending TO library_runtime;
