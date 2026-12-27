import { closeSync, constants, fstatSync, lstatSync, opendirSync, openSync, readSync, realpathSync } from "node:fs";
import { dirname, extname, join, relative as fromRoot, resolve } from "node:path";

const skipped = new Set([
  "node_modules", ".git", "dist", "build", "target", ".encore", "encore.gen", "encore_gen",
  ".venv", "venv", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tox", ".nox",
]);
const object = value => value !== null && typeof value === "object" && !Array.isArray(value);
const magic = /[*?[{]/;
const bytes = text => Buffer.from(text).toString("latin1");

function manifest(file) {
  if (realpathSync(file) !== resolve(file)) throw new Error("Expected a local manifest without symlinks");
  const fd = openSync(file, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  let doc;
  try {
    const stat = fstatSync(fd);
    if (!stat.isFile() || stat.size > 1048576) throw new Error("Expected a regular manifest of at most 1048576 bytes");
    const data = Buffer.alloc(stat.size + 1);
    let n = 0;
    while (n < data.length) {
      const count = readSync(fd, data, n, data.length - n, null);
      if (!count) break;
      n += count;
    }
    if (n !== stat.size) throw new Error("Manifest changed during read");
    try {
      doc = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(data.subarray(0, n)));
    } catch {
      throw new Error("Expected a UTF-8 JSON manifest");
    }
  } finally {
    closeSync(fd);
  }
  if (!object(doc)) throw new Error("Expected a service manifest object");
  if (doc.name !== undefined && (typeof doc.name !== "string" || doc.name.length > 63 ||
      !/^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$/.test(doc.name) || ["all", "shared"].includes(doc.name))) {
    throw new Error("Expected a valid service name");
  }
  return doc;
}

function relative(value) {
  if (typeof value !== "string" || !value.isWellFormed() || Buffer.byteLength(value) > 1024 ||
      /^[\\/]|[\x00-\x1f\x7f-\x9f]/.test(value)) {
    throw new Error("Expected a relative file, directory or glob of at most 1024 bytes");
  }
  const parts = value.split(/[\\/]/).filter(part => part && part !== ".");
  if (!parts.length || parts.includes("..") || /^[a-z][a-z0-9+.-]*:/i.test(parts[0])) {
    throw new Error("Expected a nonempty relative path inside the manifest directory");
  }
  return parts.join("/");
}

function local(root, relativePath) {
  let path = root;
  for (const name of relativePath.split("/")) {
    path = join(path, name);
    const stat = lstatSync(path, { throwIfNoEntry: false });
    if (!stat || stat.isSymbolicLink()) return;
    if (stat.isDirectory() && skip(path, name)) return;
  }
  return path;
}

function skip(path, name) {
  return skipped.has(name) || lstatSync(join(path, "pyvenv.cfg"), { throwIfNoEntry: false })?.isFile();
}

function schemas(target, root) {
  const { specs = [] } = target.api ?? {};
  if (!Array.isArray(specs)) throw new Error("Expected target api.specs");
  const names = new Map();
  const mounts = new Set();
  const entries = new Map();
  for (const [index, spec] of specs.entries()) {
    const where = `api.specs[${index}]`;
    if (!object(spec) || !["graphql", "http", "openapi", "grpc"].includes(spec.type)) {
      throw new Error(`${where}: unknown API type`);
    }
    if (spec.type === "http" && typeof spec.prefix !== "string") throw new Error(`${where}: expected HTTP prefix`);
    const fallback = spec.type === "http" ? spec.prefix.split("/").filter(Boolean).at(-1) : spec.type;
    const name = spec.name === undefined ? fallback : spec.name;
    if (typeof name !== "string" || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(name)) {
      throw new Error(`${where}: expected an API identifier`);
    }
    if (names.has(name)) throw new Error(`${names.get(name)} and ${where}: duplicate API name ${name}`);
    names.set(name, where);
    if (spec.type !== "graphql") continue;
    if (Object.keys(spec).some(key => !["type", "name", "schema", "path", "sensitive"].includes(key)) ||
        (spec.sensitive !== undefined && typeof spec.sensitive !== "boolean")) {
      throw new Error(`${where}: invalid GraphQL API declaration`);
    }
    const { path = "/graphql" } = spec;
    if (typeof path !== "string" || path.length > 512 || !/^(?:\/[a-zA-Z0-9_-]+)+$/.test(path) ||
        /^\/__encore(?:\/|$)/.test(path)) throw new Error(`${where}: expected a fixed service path`);
    if (mounts.has(path)) throw new Error(`${where}: duplicate GraphQL mount path ${path}`);
    mounts.add(path);
    const schemaFile = local(root, relative(spec.schema));
    const stat = schemaFile && lstatSync(schemaFile);
    if (!stat?.isFile() || stat.size > 1048576) {
      throw new Error(`${where}: expected a local schema file of at most 1048576 bytes`);
    }
    entries.set(name, { schemaFile, path });
  }
  if (!entries.size) throw new Error("Target declares no GraphQL API");
  return entries;
}

function glob(pattern) {
  const text = bytes(pattern);
  let i = 0;
  function characterClass() {
    const negated = text[i] === "!" || text[i] === "^";
    if (negated) i++;
    const allowed = new Uint8Array(256).fill(negated ? 1 : 0);
    do {
      const first = text.charCodeAt(i++);
      let last = first;
      while (text[i] === "-" && text[i + 1] !== "]") {
        i++;
        last = text.charCodeAt(i++);
        if (last < first) throw new Error("Invalid GraphQL glob range");
      }
      allowed.fill(negated ? 0 : 1, first, last + 1);
      if (i >= text.length) throw new Error("Invalid GraphQL glob character class");
    } while (text[i] !== "]");
    i++;
    return allowed;
  }
  function group(depth) {
    if (depth > 16) throw new Error("GraphQL glob nesting exceeds 16");
    const alternatives = [[]];
    while (i < text.length) {
      const c = text[i++];
      const sequence = alternatives.at(-1);
      if (c === "}") {
        if (!depth) throw new Error("Invalid GraphQL glob");
        return alternatives.filter(branch => branch.length);
      } else if (c === "," && depth) {
        alternatives.push([]);
      } else if (c === "{") {
        const branches = group(depth + 1);
        if (branches.length) sequence.push(branches);
      } else if (c === "[") {
        sequence.push(characterClass());
      } else if (c === "*" && (!sequence.length || text[i - 2] === "/") && text.startsWith("*/", i)) {
        sequence.push("**/");
        i += 2;
      } else if (c !== "*" || sequence.at(-1) !== "*") {
        sequence.push(c);
      }
    }
    if (depth) throw new Error("Invalid GraphQL glob");
    return alternatives;
  }
  const alternatives = group(0);
  return path => advance(alternatives, path, new Set([0])).has(path.length);
}

function advance(alternatives, path, starts) {
  const ends = new Set();
  for (const sequence of alternatives) {
    let positions = starts;
    for (const token of sequence) {
      if (!positions.size) break;
      if (Array.isArray(token)) {
        positions = advance(token, path, positions);
      } else if (token === "*" || token === "**/") {
        positions = new Set(positions);
        for (let i = Math.min(...positions); i < path.length; i++) {
          if (token === "*" || path[i] === "/") positions.add(i + 1);
        }
      } else {
        const next = new Set();
        for (const i of positions) {
          if (i >= path.length) continue;
          const inClass = token instanceof Uint8Array && token[path.charCodeAt(i)];
          if (inClass || token === "?" || token === path[i]) next.add(i + 1);
        }
        positions = next;
      }
    }
    for (const i of positions) ends.add(i);
  }
  return ends;
}

function clients(consumer) {
  if (!Array.isArray(consumer.clients)) throw new Error("Expected consumer clients array");
  const targets = new Map();
  let count = 0;
  for (const item of consumer.clients) {
    const client = typeof item === "string" ? { service: item } : item;
    if (!object(client) || typeof client.service !== "string" || !client.service ||
        Object.keys(client).some(key => key !== "service" && key !== "graphql")) {
      throw new Error("Expected a client service name or {service, graphql?}");
    }
    if (client.service === consumer.name || targets.has(client.service)) {
      throw new Error("A client cannot name itself or repeat a target service");
    }
    const bindings = new Map();
    targets.set(client.service, bindings);
    const { graphql } = client;
    if (graphql === undefined) continue;
    const sources = object(graphql) ? Object.entries(graphql) : [[null, graphql]];
    if (!sources.length) throw new Error("Expected a nonempty GraphQL API map");
    for (const [name, selectors] of sources) {
      if (name === "") throw new Error("Expected a nonempty GraphQL API name");
      const patterns = Array.isArray(selectors) ? selectors : [selectors];
      if (!patterns.length) throw new Error("Expected nonempty GraphQL operation selectors");
      const normalized = new Map();
      for (const selector of patterns) {
        if (++count > 128) throw new Error("Expected at most 128 GraphQL selectors");
        const pattern = relative(selector);
        normalized.set(pattern, magic.test(pattern) ? glob(pattern) : undefined);
      }
      bindings.set(name, normalized);
    }
  }
  return targets;
}

function documents(root, patterns, scan) {
  const files = new Set();
  let size = 0;
  for (const [pattern, matches] of patterns) {
    const prefix = matches ? pattern.slice(0, pattern.search(magic)).split("/").slice(0, -1).join("/") : pattern;
    const start = prefix ? local(root, prefix) : root;
    let found = false;
    function add(file) {
      if (scan.reserved.has(file)) return;
      found = true;
      if (files.has(file)) return;
      const stat = lstatSync(file);
      if (!stat.isFile()) throw new Error("Expected a regular GraphQL operation file");
      size += stat.size;
      if (size > 65536) throw new Error("Expected at most 65536 bytes of GraphQL operations per API");
      files.add(file);
      if (files.size > 128) throw new Error("Expected at most 128 GraphQL operation files per API");
    }
    function walk(folder, depth) {
      if (depth > 32) throw new Error("GraphQL directory nesting exceeds 32");
      const dir = opendirSync(folder);
      try {
        for (let entry; (entry = dir.readSync());) {
          if (--scan.entries < 0) throw new Error("GraphQL discovery exceeds 8192 directory entries");
          const file = join(folder, entry.name);
          if (entry.isDirectory() && !skip(file, entry.name)) walk(file, depth + 1);
          if (!entry.isFile()) continue;
          if (matches) {
            const path = bytes(fromRoot(root, file));
            scan.work -= path.length * Buffer.byteLength(pattern);
            if (scan.work < 0) throw new Error("GraphQL glob matching exceeds work limit");
            if (matches(path)) add(file);
          } else if ([".graphql", ".gql"].includes(extname(file))) add(file);
        }
      } finally {
        dir.closeSync();
      }
    }
    if (start) {
      const stat = lstatSync(start);
      if (stat.isDirectory()) walk(start, 0);
      else if (!matches && stat.isFile()) add(start);
    }
    if (!found) throw new Error(`GraphQL query selector ${pattern} matched no files`);
  }
  return [...files].sort((a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b)));
}

export function resolveClient(consumerFile, targetFile, api, output = null) {
  const consumer = manifest(consumerFile);
  const target = manifest(targetFile);
  if (typeof target.name !== "string" || !target.name) throw new Error("Expected a target service name");
  const bindings = clients(consumer).get(target.name);
  if (!bindings) throw new Error(`Consumer does not list target service ${target.name}`);
  const entries = schemas(target, dirname(resolve(targetFile)));
  if (!entries.has(api)) throw new Error(`Target has no GraphQL API named ${api}`);
  const root = dirname(resolve(consumerFile));
  const reserved = new Set([resolve(consumerFile), resolve(targetFile)]);
  for (const entry of entries.values()) reserved.add(entry.schemaFile);
  const scan = { entries: 8192, work: 64 * 1024 * 1024, reserved };
  const inputs = new Set(reserved);
  let operationFiles = [];
  for (const [name, patterns] of bindings) {
    if (name === null && entries.size !== 1) throw new Error("Target declares multiple GraphQL APIs; key graphql by API name");
    if (name !== null && !entries.has(name)) throw new Error(`Target has no GraphQL API named ${name}`);
    const files = documents(root, patterns, scan);
    for (const file of files) inputs.add(file);
    if (name === null || name === api) operationFiles = files;
  }
  const destination = output && lstatSync(output, { throwIfNoEntry: false });
  if (destination) {
    for (const file of inputs) {
      const source = lstatSync(file);
      if (source.dev === destination.dev && source.ino === destination.ino) {
        throw new Error("Expected a separate Blood source file as output");
      }
    }
  }
  return { ...entries.get(api), operationFiles, service: target.name };
}
