CREATE TABLE orders (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    status text NOT NULL DEFAULT 'placed',
    shopper text NOT NULL CHECK (length(shopper) BETWEEN 1 AND 80),
    total integer NOT NULL CHECK (total > 0),
    currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE reports (
    execution_id text PRIMARY KEY,
    trigger text NOT NULL,
    totals jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX reports_by_date ON reports (created_at DESC);
