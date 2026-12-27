import { readFileSync, statSync } from "node:fs";
import {
  Kind, assertValidSchema, buildASTSchema, getNamedType, isEnumType,
  isExecutableDefinitionNode, isInputObjectType, isListType, isNonNullType,
  isObjectType, isRequiredInputField, parse, print, separateOperations,
  stripIgnoredCharacters, typeFromAST, validate, visit,
} from "graphql";
import { collectFields, collectSubfields } from "graphql/execution/collectFields.js";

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

function generate(schema, operations, namespace, path) {
  const fragments = Object.create(null);
  visit(operations, {
    Directive(node) { throw new Error(`Unsupported operation directive: @${node.name.value}`); },
    FragmentDefinition(node) { fragments[node.name.value] = { definition: node }; },
    OperationDefinition(node) {
      if (!node.name || !["query", "mutation"].includes(node.operation)) throw new Error("Expected a named query or mutation");
    },
    Field(node) {
      if (node.name.value.startsWith("__")) throw new Error("Introspection fields are unsupported");
    },
  });

  const template = readFileSync(new URL("./client.blood.tmpl", import.meta.url), "utf8");
  const output = [
    `namespace ${namespace.split(".").map(part => `r#${part}`).join(".")}`,
    `priv const GRAPHQL_PATH: str = ${literal(path)}`,
    template.trimEnd(),
  ];
  const symbols = new Set(["GraphqlLocation", "GraphqlError", "GraphqlRequest", "GraphqlResponse"]);
  const copy = new Set(["bool", "i32", "f64"]);
  const declared = new Map();
  const pending = new Set();
  let fieldsLeft = 1024;

  function record(name, fields) {
    unique(symbols, name);
    fieldsLeft -= fields.length;
    if (name.length > 200 || fields.length > 128 || fieldsLeft < 0) {
      throw new Error("Generated record exceeds size limits");
    }
    const names = new Set();
    const members = fields.map(({ wire, type, leaf, optional }) => {
      const key = unique(names, snake(wire));
      const attrs = [];
      if (key !== wire) attrs.push(`rename: ${literal(wire)}`);
      if (optional) attrs.push("omit_empty");
      const annotation = attrs.length ? `    @std.Json(${attrs.join(", ")})\n` : "";
      const fieldType = optional && isNonNullType(type) ? type.ofType : type;
      return `${annotation}    pub r#${key}: ${shape(fieldType, leaf)}${optional ? " = .None" : ""},`;
    });
    if (fields.every(({ type, leaf }) => copy.has(leaf) && !isListType(isNonNullType(type) ? type.ofType : type))) {
      copy.add(name);
    }
    output.push(`@derive(${copy.has(name) ? "Copy, " : ""}std.Json)\npub struct ${name} {\n${members.join("\n")}\n}`);
    return name;
  }

  function leafType(type) {
    if (scalars.has(type.name)) return scalars.get(type.name);
    if (declared.has(type)) return declared.get(type);
    if (pending.has(type) || pending.size >= 16) throw new Error(`Recursive or deep input: ${type.name}`);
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
      pending.add(type);
      name = record(`Input${pascal(type.name)}`, Object.values(type.getFields()).map(field => ({
        wire: field.name, type: field.type, leaf: leafType(getNamedType(field.type)), optional: !isRequiredInputField(field),
      })));
      pending.delete(type);
    } else {
      throw new Error(`Unsupported GraphQL type: ${type.name}`);
    }
    declared.set(type, name);
    return name;
  }

  const values = { sources: {}, coerced: {} };

  function selection(name, parent, groupedFieldSet, depth = 0) {
    if (depth > 16) throw new Error("Selection depth exceeds 16");
    const fields = [];
    for (const [wire, children] of groupedFieldSet) {
      const { type } = schema.getField(parent, children[0].node.name.value);
      const base = getNamedType(type);
      const leaf = isObjectType(base)
        ? selection(name + pascal(wire), base, collectSubfields(schema, fragments, values, base, children, false).groupedFieldSet, depth + 1)
        : leafType(base);
      fields.push({ wire, type, leaf });
    }
    return record(name, fields);
  }

  const documents = Object.entries(separateOperations(operations));
  if (!documents.length || documents.length > 32) throw new Error("Expected 1 to 32 operations");
  for (const [operation, doc] of documents) {
    const node = doc.definitions.find(def => def.kind === Kind.OPERATION_DEFINITION);
    const name = pascal(operation);
    const fn = unique(symbols, `call_${snake(operation)}`);
    const root = schema.getRootType(node.operation);
    const { groupedFieldSet } = collectFields(schema, fragments, values, root, node.selectionSet, false);
    const data = selection(`${name}Data`, root, groupedFieldSet);
    const vars = (node.variableDefinitions ?? []).map(variable => {
      const type = typeFromAST(schema, variable.type);
      return {
        wire: variable.variable.name.value, type, leaf: leafType(getNamedType(type)),
        optional: !isNonNullType(type) || variable.defaultValue !== undefined,
      };
    });
    const input = vars.length ? record(`${name}Variables`, vars) : "Map<str, str>";
    const query = stripIgnoredCharacters(print(doc));
    output.push(`pub fn ${fn}(peer: senketsu.Client, mut ctx: senketsu.Context${vars.length ? `, move variables: ${input}` : ""})
    -> GraphqlResponse<${data}> needs { http.Client, std.sys.Clock } fails { senketsu.CallError } {
    send_graphql<${input}, ${data}>(peer, mut ctx, GraphqlRequest {
        query: ${literal(query)},
        operation_name: ${literal(operation)},
        variables: ${vars.length ? "move variables" : "Map.new()"},
    })?
}`);
  }
  return output.join("\n\n") + "\n";
}

try {
  const [schemaFile, operationFile, namespace, path] = process.argv.slice(2);
  const sdl = document(schemaFile, 1048576, 32768);
  if (sdl.definitions.some(isExecutableDefinitionNode)) throw new Error("Schema must not contain executable definitions");
  const schema = buildASTSchema(sdl);
  assertValidSchema(schema);
  const operations = document(operationFile, 65536, 4096);
  const [error] = validate(schema, operations);
  if (error) throw error;
  process.stdout.write(generate(schema, operations, namespace, path));
} catch (error) {
  console.error("senketsu graphql:", JSON.stringify(error.message.slice(0, 512)));
  process.exitCode = 1;
}
