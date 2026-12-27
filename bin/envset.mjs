import { spawnSync } from "node:child_process"

export function select(compiler, selectors, environment, name) {
  if (!selectors.length) return []
  const env = {}
  for (const key of ["PATH", "HOME", "TMPDIR", "XDG_CACHE_HOME", "XDG_DATA_HOME", "BLOOD_TOOLCHAIN"]) {
    if (process.env[key] !== undefined) env[key] = process.env[key]
  }
  const result = spawnSync(compiler, ["--frozen", "run", "--dev", "envset.main"], {
    env, input: JSON.stringify({selectors, environment, name}), encoding: "utf8", maxBuffer: 4194304,
  })
  if (result.status !== 0) throw new Error("environment selector check failed")
  const matches = JSON.parse(result.stdout)
  if (!Array.isArray(matches) || matches.length !== selectors.length ||
      matches.some(v => v !== null && typeof v !== "boolean")) throw new Error("invalid selector result")
  return matches
}
