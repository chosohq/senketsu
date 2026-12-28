import { expect, test } from "bun:test"
import { closeSync, cpSync, mkdtempSync, mkdirSync, openSync, readFileSync, readlinkSync, renameSync, rmSync, unlinkSync, writeFileSync } from "node:fs"
import { createServer } from "node:net"
import { tmpdir } from "node:os"
import { join } from "node:path"

async function freePort() {
  const server = createServer()
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve))
  const port = server.address().port
  await new Promise(resolve => server.close(resolve))
  return port
}

function identity(pid) {
  const ids = readFileSync(`/proc/${pid}/task/${pid}/children`, "utf8").trim().split(" ")
  for (const id of ids) {
    try {
      if (readlinkSync(`/proc/${id}/exe`).endsWith("/app")) {
        return [id, readFileSync(`/proc/${id}/stat`, "utf8").split(" ")[21]]
      }
    } catch {}
  }
  throw new Error("missing Blood application")
}

test("two services reload typed values in place and keep rejected edits out of live views and logs", async () => {
  const cwd = mkdtempSync(join(tmpdir(), "senketsu-config-"))
  const root = join(cwd, "examples/configured")
  const port = await freePort()
  const env = {
    HOME: process.env.HOME,
    PATH: `${process.env.XDG_DATA_HOME ?? process.env.HOME + "/.local/share"}/senketsu/blood-0.0.25:${process.env.PATH}`,
    XDG_DATA_HOME: join(cwd, "data"),
    SENKETSU_DASHBOARD: join(cwd, "dashboard"),
    SENKETSU_ENTRY: "configured.main",
    PORT: String(port),
  }
  const secret = "synthetic-only-9cc7"
  const messages = join(cwd, "messages")
  const log = openSync(messages, "w")
  const diagnostics = () => readFileSync(messages, "utf8")
  function replace(path, value) {
    writeFileSync(join(root, ".next"), value)
    renameSync(join(root, ".next"), join(root, path))
  }
  const url = `http://127.0.0.1:${port}`
  async function read(service) {
    const response = await fetch(`${url}/${service}`, {signal: AbortSignal.timeout(2000)})
    if (!response.ok) throw new Error(`unexpected status: ${response.status}`)
    return response.json()
  }
  let child
  async function until(check, timeout = 1000) {
    const deadline = performance.now() + timeout
    while (performance.now() < deadline && child.exitCode === null) {
      if (await check()) return
      await Bun.sleep(20)
    }
    expect(diagnostics()).not.toContain(secret)
    throw new Error(`condition timed out; exit ${child.exitCode}; ${diagnostics().slice(-500)}`)
  }
  try {
    for (const path of ["bin", "sdk", "examples/configured", "workspace.blood", "package.lock"]) {
      cpSync(path, join(cwd, path), {recursive:true})
    }
    mkdirSync(env.SENKETSU_DASHBOARD)
    writeFileSync(join(env.SENKETSU_DASHBOARD, "index.html"), "<title>Test</title>")
    writeFileSync(join(root, "secrets.user.toml"), `[sales]\nToken = "${secret}"\n`, {mode:0o600})
    replace("sales/limits.user.config.toml", "[billing]\nlimit = 80\n")
    child = Bun.spawn(["bin/senketsu", "run", "--settings", "examples/configured", "--watch"], {
      cwd, env, stdout:log, stderr:log,
    })
    await until(async () => (await fetch(`${url}/readyz`).catch(() => null))?.ok, 150000)
    const processId = identity(child.pid)
    const first = await read("sales")
    expect(first).toMatchObject({limit:80, initial:80, updated:0, timeout:90, token_set:true, enabled:true, labels:["local"]})
    expect(await read("support")).toEqual({tickets:20, enabled:true, location:"sandbox"})
    const shipped = readFileSync(join(root, "sales/limits.config.toml"), "utf8")
    replace("sales/limits.config.toml", shipped.replace("50", "501"))
    await until(() => diagnostics().includes("limits.config.toml"))
    expect(await read("sales")).toEqual(first)
    replace("sales/limits.config.toml", shipped)
    await until(() => diagnostics().includes("active revision 0"))
    replace("sales/limits.user.config.toml", `[billing]\ntoken = "${secret}"\n`)
    await until(() => diagnostics().includes("limits.user.config.toml"))
    expect(await read("sales")).toEqual(first)
    const refused = Bun.spawn([`/proc/${processId[0]}/exe`], {
      cwd, stdout:log, stderr:log, timeout:5000,
      env:{...env, PORT:String(await freePort()), SENKETSU_DEV:"1", SENKETSU_ENV_TYPE:"local",
        SENKETSU_ENV_NAME:"local", SENKETSU_CONFIG_DIRS:JSON.stringify({"":root, sales:join(root,"sales"), support:join(root,"support")})},
    })
    expect(await refused.exited).not.toBe(0)
    expect(refused.signalCode).toBeNull()
    replace("support/limits.config.json", '{"tickets":21}')
    await until(async () => (await read("support")).tickets === 21)
    expect(await read("sales")).toEqual(first)
    replace("sales/limits.user.config.toml", 'labels = ["next"]\n[billing]\nlimit = 90\ntimeout = "2m"\n')
    const observe = async () => {
      const [sales, support] = await Promise.all([read("sales"), read("support")])
      expect(support.tickets).toBe(21)
      expect(sales.initial).toBe(80)
      expect(sales.token_set).toBe(true)
      expect([sales.limit, sales.timeout, sales.labels]).toEqual(
        sales.limit === 80 ? [80, 90, ["local"]] : [90, 120, ["next"]])
      return sales.limit === 90 && sales.updated === 90
    }
    await until(async () => (await Promise.all(Array.from({length:6}, observe))).every(Boolean))
    replace("flags.config.toml", "enabled = false")
    await until(async () => !(await read("sales")).enabled && !(await read("support")).enabled)
    unlinkSync(join(root, "sales/limits.user.config.toml"))
    await until(async () => (await read("sales")).updated === 60)
    replace("sales/limits.local.config.json", '{"billing":{"limit":')
    await until(() => diagnostics().includes("limits.local.config.json"))
    expect((await read("sales")).limit).toBe(60)
    replace("sales/limits.local.config.json", '{"billing":{"limit":88},"banner":null}')
    await until(async () => (await read("sales")).updated === 88)
    const recovered = await read("sales")
    expect(recovered.limit).toBe(88)
    expect(recovered.initial).toBe(80)
    expect(recovered.banner == null).toBe(true)
    const command = Bun.spawn(["bin/senketsu", "config", "set", "sales.limits", "billing.limit", "91",
      "--env-type", "local", "--settings", "examples/configured"], {cwd, env, stdout:log, stderr:log, timeout:90000})
    expect(await command.exited).toBe(0)
    await until(async () => (await read("sales")).updated === 91)
    expect(identity(child.pid)).toEqual(processId)
    const catalog = await read("dev/catalog")
    expect(JSON.stringify(catalog)).not.toContain(secret)
    expect(diagnostics()).not.toContain(secret)
  } finally {
    if (child && child.exitCode === null) {
      child.kill()
      await child.exited
    }
    closeSync(log)
    rmSync(cwd, {recursive:true, force:true})
  }
}, 260000)
