def image($group): {
  image: "senketsu-library-\($group):\($tag)",
  pull_policy: "never",
  read_only: true,
  cap_drop: ["ALL"],
  security_opt: ["no-new-privileges:true"]
};

def db_env:
  {SENKETSU_DB_BOOKS: "postgres://library_runtime:${LIBRARY_DB_PASSWORD:?set a temporary application password}@postgres/books?sslmode=disable"};

def task($group; $name):
  image($group) + {
    command: [$name], profiles: ["tasks"], networks: ["sql"],
    environment: (if $name == "migrate" then
      {SENKETSU_DB_BOOKS: "postgres://postgres:${LIBRARY_ADMIN_PASSWORD:?set a temporary admin password}@postgres/books?sslmode=disable"}
      else db_env end)
  };

def service:
  .value as $runtime
  | ($runtime.hosted_gateways | index("edge") != null) as $edge
  | ($runtime.runtime_env | index("SENKETSU_DB_BOOKS") != null) as $sql
  | image(.key) + {
      environment: (reduce $runtime.service_discovery[] as $peer
        (if $sql then db_env else {} end; .[$peer.env] = $peer.base_url)),
      networks: [if $edge then "edge" else empty end, if $sql then "sql" else empty end,
        if $edge and $sql then empty else "private" end],
      ports: (if $edge then ["127.0.0.1::9400"] else [] end)
    };

.placement.catalog as $data
| {
    networks: {edge: {}, private: {internal: true}, sql: {internal: true}},
    services: ((.workloads | with_entries(.value = service)) + {
      postgres: {
        image: "postgres:17-alpine",
        networks: ["sql"],
        environment: {
          POSTGRES_DB: "books",
          POSTGRES_PASSWORD: "${LIBRARY_ADMIN_PASSWORD:?set a temporary admin password}",
          LIBRARY_DB_PASSWORD: "${LIBRARY_DB_PASSWORD:?set a temporary application password}"
        },
        volumes: ["./init.sql:/docker-entrypoint-initdb.d/01-init.sql:ro"],
        healthcheck: {
          test: ["CMD", "pg_isready", "-qh", "127.0.0.1", "-U", "postgres", "-d", "books"],
          interval: "1s", timeout: "3s", retries: 45
        }
      },
      migrate: task($data; "migrate"),
      schedule: task($data; "schedule"),
      index: task(.workers["catalog.index"]; "index")
    })
  }
