import { existsSync, readFileSync, statSync } from "node:fs";
import {
  Kind, assertValidSchema, buildASTSchema, doTypesOverlap, getNamedType,
  getNullableType, isAbstractType, isCompositeType, isEnumType,
  isExecutableDefinitionNode, isInputObjectType, isListType, isNonNullType,
  isRequiredInputField, isScalarType, parse, print, separateOperations,
  stripIgnoredCharacters, typeFromAST, validate, visit,
} from "graphql";

function document(file, maxBytes, maxTokens) {
  const stat = statSync(file);
  if (!stat.isFile() || stat.size > maxBytes) throw new Error(`Expected a local file of at most ${maxBytes} bytes`);
  const source = new TextDecoder("utf-8", { fatal: true }).decode(readFileSync(file));
  return parse(source, { maxTokens });
}

function snake(name) {
  if (!/^[a-zA-Z][a-zA-Z0-9_]{0,63}$/.test(name)) throw new Error(`Unsupported name: ${name}`);
  return name.replace(/([A-Z]+)([A-Z][a-z])/g, "$1_$2").replace(/([a-z0-9])([A-Z])/g, "$1_$2").toLowerCase();
}

function pascal(name) {
  return snake(name).split("_").filter(Boolean).map(word => word[0].toUpperCase() + word.slice(1)).join("");
}

function unique(names, name) {
  if (names.has(name)) throw new Error(`Conflicting Blood name: ${name}`);
  names.add(name);
  return name;
}

function literal(value) {
  return JSON.stringify(value).replaceAll("$", () => "$$");
}

function shape(type, leaf, depth = 0) {
  if (depth > 4) throw new Error("List nesting exceeds 4");
  const inner = isNonNullType(type) ? type.ofType : type;
  const value = isListType(inner) ? `Vec<${shape(inner.ofType, leaf, depth + 1)}>` : leaf;
  return isNonNullType(type) ? value : `Option<${value}>`;
}

const scalars = new Map([["ID", "str"], ["String", "str"], ["Boolean", "bool"], ["Int", "i32"], ["Float", "f64"]]);

function reachesInput(start, target) {
  const seen = new Set([start]);
  for (const type of seen) {
    if (type === target) return true;
    for (const field of Object.values(type.getFields())) {
      const child = getNamedType(field.type);
      if (isInputObjectType(child)) seen.add(child);
    }
  }
  return false;
}

const inputBox = `pub struct GraphqlBox<T> {
    priv inner: Box<T>,
}

pub fn GraphqlBox.new<T>(move value: T) -> GraphqlBox<T> {
    GraphqlBox { inner: Box.new(move value) }
}

pub fn GraphqlBox.value<T>(x: GraphqlBox<T>) -> view T from { x } {
    x.inner.view()
}

impl<T: std.Json> std.Json for GraphqlBox<T> {
    fn to_json(x: Self, mut out: [u8], mut at: u64) {
        std.Json.to_json(x.inner.view_of()[0], mut out, mut at)
    }
    fn from_json(bytes: [u8], mut at: u64) -> Self fails { std.json.Bad } {
        std.Json.from_json_at(bytes, mut at, 0)?
    }
    fn from_json_at(bytes: [u8], mut at: u64, depth: u64) -> Self fails { std.json.Bad } {
        let value: T = std.Json.from_json_at(bytes, mut at, depth)?
        GraphqlBox.new(move value)
    }
    fn absent() -> Self fails { std.json.Bad } {
        fail std.json.Bad { at: 0, expected: "input", found: .Missing }
    }
}`;

const graphqlTag = `@derive(std.Json)
priv struct GraphqlTag {
    @std.Json(rename: "__typename")
    typename: str,
}`;

function taggedEnum(name, variants) {
  return `pub enum ${name} {
${variants.map(v => `    ${v.variant}(${v.data}),`).join("\n")}
    Unknown(str),
}

impl std.Json for ${name} {
    fn to_json(x: Self, mut out: [u8], mut at: u64) {
        match x {
${variants.map(v => `            .${v.variant}(data) => std.Json.to_json(data, mut out, mut at),`).join("\n")}
            .Unknown(kind) => std.Json.to_json(GraphqlTag { typename: kind.clone() }, mut out, mut at),
        }
    }
    fn from_json(bytes: [u8], mut at: u64) -> Self fails { std.json.Bad } {
        std.Json.from_json_at(bytes, mut at, 0)?
    }
    fn from_json_at(bytes: [u8], mut at: u64, depth: u64) -> Self fails { std.json.Bad } {
        let end = at
        let tag: GraphqlTag = std.Json.from_json_at(bytes, mut end, depth)?
        match tag.typename {
${variants.map(v => `            ${literal(v.type)} => .${v.variant}(std.Json.from_json_at(bytes, mut at, depth)?),`).join("\n")}
            _ => { at = end; .Unknown(tag.typename) },
        }
    }
    fn absent() -> Self fails { std.json.Bad } {
        fail std.json.Bad { at: 0, expected: "selection", found: .Missing }
    }
}`;
}

function wireDocument(doc, inject) {
  const tagged = visit(doc, {
    SelectionSet(node) {
      if (!inject.has(node)) return;
      const tag = { kind: Kind.FIELD, name: { kind: Kind.NAME, value: "__typename" } };
      return { ...node, selections: [tag, ...node.selections] };
    },
  });
  return stripIgnoredCharacters(print(tagged));
}

function generate(schema, operations, namespace, path, service) {
  const template = readFileSync(new URL("./client.blood.tmpl", import.meta.url), "utf8");
  const output = [
    `namespace ${namespace.split(".").map(part => `r#${part}`).join(".")}`,
    `priv const GRAPHQL_PATH: str = ${literal(path)}`,
    `priv const GRAPHQL_SERVICE: str = ${literal(service)}`,
    template.trimEnd(),
  ];
  if (operations === null) return output.join("\n\n") + "\n";

  const fragments = new Map();
  visit(operations, {
    Directive(node) {
      if (!["skip", "include"].includes(node.name.value)) {
        throw new Error(`Unsupported operation directive: @${node.name.value}`);
      }
    },
    FragmentDefinition(node) { fragments.set(node.name.value, node); },
    OperationDefinition(node) {
      if (!node.name) throw new Error("Expected a named query, mutation or subscription");
    },
    Field(node) {
      if (node.name.value.startsWith("__") && node.name.value !== "__typename") {
        throw new Error("Introspection fields are unsupported");
      }
      if (node.alias?.value === "__typename" && node.name.value !== "__typename") {
        throw new Error(`Cannot alias field ${node.name.value} as __typename`);
      }
    },
  });

  const symbols = new Set(["GraphqlLocation", "GraphqlError", "GraphqlRequest", "GraphqlResponse"]);
  const copy = new Set(["bool", "i32", "f64"]);
  const declared = new Map();
  let fieldsLeft = 1024;

  function record(name, fields, tag) {
    unique(symbols, name);
    const size = fields.length + (tag ? 1 : 0);
    fieldsLeft -= size;
    if (name.length > 200 || size > 128 || fieldsLeft < 0) {
      throw new Error("Generated record exceeds size limits");
    }
    const names = new Set();
    const members = fields.map(({ wire, type, leaf, optional }) => {
      const key = unique(names, wire === "__typename" ? "typename" : snake(wire));
      const attrs = [];
      if (key !== wire) attrs.push(`rename: ${literal(wire)}`);
      if (optional) attrs.push("omit_empty");
      const annotation = attrs.length ? `    @std.Json(${attrs.join(", ")})\n` : "";
      const fieldType = optional && isNonNullType(type) ? type.ofType : type;
      return `${annotation}    pub r#${key}: ${shape(fieldType, leaf)}${optional ? " = .None" : ""},`;
    });
    if (tag) {
      members.unshift(`    priv r#__typename: str = ${literal(tag)},`);
    } else if (fields.every(({ type, leaf }) => copy.has(leaf) && !isListType(getNullableType(type)))) {
      copy.add(name);
    }
    output.push(`@derive(${copy.has(name) ? "Copy, " : ""}std.Json)\npub struct ${name} {\n${members.join("\n")}\n}`);
    return name;
  }

  function leafType(type, depth = 0) {
    if (isScalarType(type)) return scalars.get(type.name) ?? "std.json.Value";
    if (declared.has(type)) return declared.get(type);
    let name;
    if (isEnumType(type)) {
      name = unique(symbols, `Enum${pascal(type.name)}`);
      copy.add(name);
      const variants = new Set();
      if (type.getValues().length > 128) throw new Error(`Too many enum values: ${type.name}`);
      const members = type.getValues().map(({ name: value }) =>
        `    @std.Json(rename: ${literal(value)})\n    ${unique(variants, pascal(value))},`);
      output.push(`@derive(Copy, Eq, std.Json)\npub enum ${name} {\n${members.join("\n")}\n}`);
    } else if (isInputObjectType(type) && !type.isOneOf) {
      if (depth >= 16) throw new Error(`Input depth exceeds 16: ${type.name}`);
      name = `Input${pascal(type.name)}`;
      declared.set(type, name);
      return record(name, Object.values(type.getFields()).map(field => {
        const target = getNamedType(field.type);
        let leaf = leafType(target, depth + 1);
        if (isInputObjectType(target) && !isListType(getNullableType(field.type)) && reachesInput(target, type)) {
          if (!symbols.has("GraphqlBox")) {
            symbols.add("GraphqlBox");
            output.push(inputBox);
          }
          leaf = `GraphqlBox<${leaf}>`;
        }
        return { wire: field.name, type: field.type, leaf, optional: !isRequiredInputField(field) };
      }));
    } else {
      throw new Error(`Unsupported GraphQL type: ${type.name}`);
    }
    declared.set(type, name);
    return name;
  }

  function collect(parent, sets) {
    const fields = new Map();
    const visited = new Map();
    let polymorphic = false;
    function walk(set, scope, guarded) {
      if (visited.has(set) && (guarded || !visited.get(set))) return;
      visited.set(set, guarded);
      for (const node of set.selections) {
        const conditional = guarded || !!node.directives?.length;
        if (node.kind === Kind.FIELD) {
          const wire = node.alias?.value ?? node.name.value;
          if (!fields.has(wire)) {
            const { type } = schema.getField(scope, node.name.value);
            fields.set(wire, { wire, type, occurrences: new Map() });
          }
          const { occurrences } = fields.get(wire);
          occurrences.set(node, conditional && occurrences.get(node) !== false);
          continue;
        }
        const fragment = node.kind === Kind.FRAGMENT_SPREAD ? fragments.get(node.name.value) : node;
        const condition = fragment.typeCondition ? typeFromAST(schema, fragment.typeCondition) : scope;
        if (condition !== parent) {
          if (!doTypesOverlap(schema, parent, condition)) continue;
          if (isAbstractType(parent) && schema.getPossibleTypes(parent).some(type => !doTypesOverlap(schema, type, condition))) {
            polymorphic = true;
            continue;
          }
        }
        walk(fragment.selectionSet, condition, conditional);
      }
    }
    for (const [set, guarded] of sets) walk(set, parent, guarded);
    return { fields, polymorphic };
  }

  const inject = new Set();
  function selection(name, parent, sets, depth = 0, tag) {
    if (depth > 16) throw new Error("Selection depth exceeds 16");
    const { fields, polymorphic } = collect(parent, sets);
    if (polymorphic) {
      const possible = schema.getPossibleTypes(parent);
      if (possible.length > 128) throw new Error(`Too many concrete types: ${parent.name}`);
      for (const set of sets.keys()) {
        const tagged = set.selections.some(node => node.kind === Kind.FIELD && !node.alias &&
          node.name.value === "__typename" && !node.directives?.length);
        if (!tagged) inject.add(set);
      }
      if (!symbols.has("GraphqlTag")) {
        symbols.add("GraphqlTag");
        output.push(graphqlTag);
      }
      unique(symbols, name);
      const names = new Set(["Unknown"]);
      const variants = possible.map(type => {
        const key = pascal(type.name);
        const variant = unique(names, key === "Unknown" ? "UnknownType" : key);
        const data = selection(name + variant, type, sets, depth, type.name);
        return { variant, data, type: type.name };
      });
      output.push(taggedEnum(name, variants));
      return name;
    }

    const members = [];
    for (const { wire, type, occurrences } of fields.values()) {
      if (tag && wire === "__typename") continue;
      const base = getNamedType(type);
      const conditional = [...occurrences.values()].every(Boolean);
      let leaf;
      if (isCompositeType(base)) {
        const children = new Map();
        for (const [node, guarded] of occurrences) {
          children.set(node.selectionSet, guarded && occurrences.size > 1);
        }
        leaf = selection(name + pascal(wire), base, children, depth + 1);
      } else {
        leaf = leafType(base);
      }
      members.push({ wire, type: conditional ? getNullableType(type) : type, leaf });
    }
    return record(name, members, tag);
  }

  const documents = Object.entries(separateOperations(operations));
  if (!documents.length || documents.length > 32) throw new Error("Expected 1 to 32 operations");
  for (const [operation, doc] of documents) {
    const node = doc.definitions.find(def => def.kind === Kind.OPERATION_DEFINITION);
    const name = pascal(operation);
    const fn = unique(symbols, `call_${snake(operation)}`);
    const root = schema.getRootType(node.operation);
    inject.clear();
    const data = selection(`${name}Data`, root, new Map([[node.selectionSet, false]]));
    const vars = (node.variableDefinitions ?? []).map(variable => {
      const type = typeFromAST(schema, variable.type);
      return {
        wire: variable.variable.name.value, type, leaf: leafType(getNamedType(type)),
        optional: !isNonNullType(type) || variable.defaultValue !== undefined,
      };
    });
    const input = vars.length ? record(`${name}Variables`, vars) : "Map<str, str>";
    const query = wireDocument(doc, inject);
    const args = `peer: senketsu.Client, mut ctx: senketsu.Context, mut call: senketsu.GraphqlCall${vars.length ? `, move variables: ${input}` : ""}`;
    const documentName = `DOCUMENT_${snake(operation).toUpperCase()}`;
    output.push(`priv const ${documentName}: str = ${literal(query)}`);
    const request = `senketsu.GraphqlDocument.named<${input}>(${documentName}, ${literal(operation)}, ${vars.length ? "variables" : "Map.new()"})?`;
    if (node.operation === "subscription") {
      output.push(`pub fn ${fn}<R>(${args},
    handle: senketsu.GraphqlSubscription<${data}> -> R from { handle } fails E,
) -> R needs { std.sys.Net, std.sys.Poll, std.sys.Clock, std.sys.Random, std.sys.TlsRoots, http.HostLookup, std.tasks.Tasks }
    fails { senketsu.GraphqlCallError, E } {
    let document = ${request}
    subscribe<${data}, R>(peer, mut ctx, mut call, move document, handle)?
}`);
      output.push(`pub fn tls_${fn}<R>(${args},
    handle: senketsu.GraphqlSubscription<${data}> -> R from { handle } fails E,
) -> R needs { senketsu.ClientStreams, std.sys.Clock, std.sys.Random, std.tasks.Tasks }
    fails { senketsu.GraphqlCallError, E } {
    let document = ${request}
    subscribe_tls<${data}, R>(peer, mut ctx, mut call, move document, handle)?
}`);
      continue;
    }
    output.push(`pub fn execute_${snake(operation)}(${args})
    -> ${data} needs { http.Client, std.sys.Clock } fails { senketsu.GraphqlCallError } {
    let document = ${request}
    execute<${data}>(peer, mut ctx, mut call, move document)?
}`);
    output.push(`pub fn ${fn}(peer: senketsu.Client, mut ctx: senketsu.Context${vars.length ? `, move variables: ${input}` : ""})
    -> GraphqlResponse<${data}> needs { http.Client, std.sys.Clock } fails { senketsu.CallError } {
    send_graphql<${input}, ${data}>(peer, mut ctx, GraphqlRequest {
        query: ${documentName},
        operation_name: ${literal(operation)},
        variables: ${vars.length ? "move variables" : "Map.new()"},
    })?
}`);
  }
  return output.join("\n\n") + "\n";
}

function operationDocument(files, schema) {
  if (!files.length) return null;
  const definitions = [];
  let bytes = 65536;
  let tokens = 4096;
  for (const file of files) {
    const doc = document(file, bytes, tokens);
    bytes -= statSync(file).size;
    tokens -= doc.tokenCount;
    definitions.push(...doc.definitions);
  }
  const operations = { kind: Kind.DOCUMENT, definitions };
  const [error] = validate(schema, operations);
  if (error) throw error;
  return operations;
}

try {
  const [namespace, output, mode, first, second, third] = process.argv.slice(2);
  const { schemaFile, operationFiles, path, service = "" } = mode === "--client"
    ? (await import("./sources.mjs")).resolveClient(first, second, third, output)
    : { schemaFile: first, operationFiles: second === "--raw" ? [] : [second], path: third };
  if (path.length > 512 || !/^(\/[a-zA-Z0-9_-]+)+$/.test(path)) throw new Error("Expected a fixed service path");
  if (mode === "--files" && existsSync(output)) {
    const target = statSync(output, { bigint: true });
    for (const file of [schemaFile, ...operationFiles]) {
      const source = statSync(file, { bigint: true });
      if (source.dev === target.dev && source.ino === target.ino) throw new Error("Expected a separate Blood source file as output");
    }
  }
  const sdl = document(schemaFile, 1048576, 32768);
  if (sdl.definitions.some(isExecutableDefinitionNode)) throw new Error("Schema must not contain executable definitions");
  const schema = buildASTSchema(sdl);
  assertValidSchema(schema);
  const operations = operationDocument(operationFiles, schema);
  process.stdout.write(generate(schema, operations, namespace, path, service));
} catch (error) {
  const message = error.message.replace(/"(?:\\.|[^"\\])*"/g, '"…"').slice(0, 512);
  console.error("senketsu graphql:", JSON.stringify(message));
  process.exitCode = 1;
}
