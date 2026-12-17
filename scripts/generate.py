#!/usr/bin/env python3
"""Generates the Lua client from one of the kernel's contracts.

Reads schema/exponential-$CONTRACT.openapi.json (OpenAPI 3.1; CONTRACT=core|extended, default core) and writes exponentialcms/generated.lua: the schema hash,
every schema of the contract as a description table (its fields, their types, which are required, the values of an
enum) and every operation (its HTTP method, its path, its parameters, its request body, the schema of its answer). exponentialcms/init.lua turns each
operation into a method of the client. Never edit the generated file: change this generator and run
scripts/generate.sh.

A construct of the contract this generator does not know is an error, never a guess: when the kernel's contract
starts using one, CI fails here and the generator learns it in the same pull request.
"""
import json
import os
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
# CONTRACT=core|extended picks the document, as in scripts/sync-contract.sh (default core)
CONTRACT = os.environ.get("CONTRACT", "core")
if CONTRACT not in ("core", "extended"):
    print(f"FAIL CONTRACT={CONTRACT}: use core or extended", file=sys.stderr)
    sys.exit(1)
SCHEMA_FILE = f"exponential-{CONTRACT}.openapi.json"
SCHEMA = ROOT / "schema" / SCHEMA_FILE
SOURCE = ROOT / "schema" / "SOURCE.json"
TARGET = ROOT / "exponentialcms" / "generated.lua"
# Prose and validation keywords: the types do not check them (minimum and maximum of a parameter excepted), the API does
DOC_KEYS = {"description", "format", "minimum", "maximum", "deprecated", "example", "examples", "title", "default",
            "pattern", "minLength", "maxLength", "minItems", "maxItems", "uniqueItems", "exclusiveMinimum",
            "exclusiveMaximum", "multipleOf"}
METHODS = ("get", "post", "put", "patch", "delete")
LUA_KEYWORDS = {"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in",
                "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while"}


def fail(message):
    print(f"FAIL {message}", file=sys.stderr)
    sys.exit(1)


def words(name):
    text = re.sub(r"[^A-Za-z0-9]+", " ", name)
    text = re.sub(r"([a-z0-9])([A-Z])", r"\1 \2", text)
    text = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1 \2", text)
    return [w.lower() for w in text.split()]


def pascal(name):
    return "".join(w[:1].upper() + w[1:] for w in words(name))


def snake(name):
    ident = "_".join(words(name))
    return ident + "_" if ident in LUA_KEYWORDS else ident


def check_keys(schema, allowed, where):
    unknown = set(schema) - allowed - DOC_KEYS
    unknown = {k for k in unknown if not k.startswith("x-")}
    if unknown:
        fail(f"{where}: the generator does not know {sorted(unknown)}")


class Contract:
    def __init__(self, document):
        self.document = document
        self.types = {}  # name -> ("object", fields, description) | ("enum", values, description) | ("alias", ir, description)
        components = document.get("components", {})
        self.schemas = components.get("schemas", {})
        self.parameters = components.get("parameters", {})
        for name, schema in self.schemas.items():
            self.component(name, schema)
        self.operations = [self.operation(path, method, op)
                           for path, item in document["paths"].items()
                           for method, op in item.items()]

    def register(self, name, entry):
        if name in self.types:
            if self.types[name] == entry:
                return
            fail(f"two types are named {name}")
        self.types[name] = entry

    def component(self, name, schema):
        if "allOf" in schema:
            check_keys(schema, {"allOf"}, name)
            parts = schema["allOf"]
            if len(parts) != 1 or set(parts[0]) != {"$ref"}:
                fail(f"{name}: allOf is supported with one $ref only")
            self.register(name, ("alias", ("ref", self.ref_name(parts[0]["$ref"])), schema.get("description")))
            return
        ir = self.parse(schema, name)
        if ir != ("ref", name) and ir != ("enum", name):
            self.register(name, ("alias", ir, schema.get("description")))

    def ref_name(self, ref):
        prefix = "#/components/schemas/"
        if not ref.startswith(prefix) or ref[len(prefix):] not in self.schemas:
            fail(f"unknown $ref {ref}")
        return ref[len(prefix):]

    def parse(self, schema, hint):
        """The type of a schema: ("integer"), ("number"), ("boolean"), ("string"), ("datetime"), ("ref", name),
        ("enum", name), ("list", ir), ("map"), ("any") (a JSON value as it is: a oneOf of several shapes, a list of
        several types), ("null", ir)."""
        if "$ref" in schema:
            check_keys(schema, {"$ref"}, hint)
            return ("ref", self.ref_name(schema["$ref"]))
        if "oneOf" in schema:
            check_keys(schema, {"oneOf"}, hint)
            options = schema["oneOf"]
            rest = [o for o in options if o != {"type": "null"}]
            if len(rest) == 1:
                return ("null", self.parse(rest[0], hint))
            # several shapes: the JSON value as it is
            return ("null", ("any",)) if len(rest) < len(options) else ("any",)
        kind = schema.get("type")
        nullable = False
        if isinstance(kind, list):
            nullable = "null" in kind
            kinds = [k for k in kind if k != "null"]
            if len(kinds) != 1:
                # several types: the JSON value as it is
                return ("null", ("any",)) if nullable else ("any",)
            kind = kinds[0]
        if "enum" in schema:
            check_keys(schema, {"type", "enum"}, hint)
            if kind != "string":
                fail(f"{hint}: only string enums are supported")
            values = [v for v in schema["enum"] if v is not None]
            self.register(hint, ("enum", values, schema.get("description")))
            ir = ("enum", hint)
        elif kind in ("integer", "number", "boolean"):
            check_keys(schema, {"type"}, hint)
            ir = (kind,)
        elif kind == "string":
            check_keys(schema, {"type"}, hint)
            ir = ("datetime",) if schema.get("format") == "date-time" else ("string",)
        elif kind == "array":
            check_keys(schema, {"type", "items"}, hint)
            ir = ("list", self.parse(schema["items"], hint + "Item"))
        elif kind == "object":
            check_keys(schema, {"type", "properties", "required", "additionalProperties"}, hint)
            if schema.get("properties"):
                # additionalProperties false, true or a schema: the named properties are described; more keys are
                # allowed by the check of an answer anyway
                self.struct(hint, schema)
                ir = ("ref", hint)
            else:
                # no properties: a map, of any values (true, absent, false) or of typed values (a schema)
                if not isinstance(schema.get("additionalProperties", True), (bool, dict)):
                    fail(f"{hint}: additionalProperties is not supported as {schema['additionalProperties']!r}")
                ir = ("map",)
        else:
            fail(f"{hint}: the type {kind!r} is not supported")
        return ("null", ir) if nullable else ir

    def struct(self, name, schema):
        required = set(schema.get("required", []))
        fields = []
        self.register(name, ("object", fields, schema.get("description")))
        for prop, sub in schema["properties"].items():
            ir = self.parse(sub, name + pascal(prop))
            fields.append({"wire": prop, "ir": ir, "required": prop in required,
                           "description": sub.get("description"), "deprecated": sub.get("deprecated", False)})
        unknown = required - set(schema["properties"])
        if unknown:
            fail(f"{name}: required names unknown properties {sorted(unknown)}")

    def parameter(self, param, op_name):
        component = None
        if "$ref" in param:
            prefix = "#/components/parameters/"
            ref = param["$ref"]
            if not ref.startswith(prefix) or ref[len(prefix):] not in self.parameters:
                fail(f"unknown parameter {ref}")
            component = ref[len(prefix):]
            param = self.parameters[component]
        check_keys(param, {"name", "in", "required", "schema", "style", "explode"}, f"{op_name} parameter")
        where = param["in"]
        if where not in ("path", "query", "header"):
            fail(f"{op_name}: parameters in {where} are not supported")
        hint = component if component else op_name + pascal(param["name"])
        schema = param["schema"]
        ir = self.parse(schema, hint)
        if ir[0] == "list":
            # style form, explode false: the values comma separated
            if where != "query" or param.get("style", "form") != "form" or param.get("explode", True) is not False:
                fail(f"{op_name}: the list parameter {param['name']} is supported as style form, explode false only")
            if ir[1][0] not in ("integer", "number", "boolean", "string", "enum"):
                fail(f"{op_name}: the list parameter {param['name']} has items that are not supported")
            schema = schema["items"]
        elif ir[0] in ("map", "null", "ref", "any"):
            fail(f"{op_name}: the parameter {param['name']} has a type that is not supported")
        return {"wire": param["name"], "name": snake(param["name"]), "in": where,
                "required": where == "path" or param.get("required", False), "ir": ir,
                "minimum": schema.get("minimum"), "maximum": schema.get("maximum"),
                "description": param.get("description")}

    def operation(self, path, method, op):
        if method not in METHODS:
            fail(f"{method.upper()} {path}: the method is not supported")
        check_keys(op, {"operationId", "tags", "summary", "parameters", "requestBody", "responses", "security"}, path)
        op_id = op.get("operationId") or fail(f"{path}: no operationId")
        params = [self.parameter(p, pascal(op_id)) for p in op.get("parameters", [])]
        names = [p["name"] for p in params]
        if len(set(names)) != len(names) or "body" in names:
            fail(f"{op_id}: two parameters have the same Lua name, or one is named body")
        body = None
        if "requestBody" in op:
            request = op["requestBody"]
            check_keys(request, {"required", "content"}, f"{op_id} request body")
            if set(request.get("content", {})) != {"application/json"}:
                fail(f"{op_id}: the request body is supported as application/json only")
            body_ir = self.parse(request["content"]["application/json"]["schema"], pascal(op_id) + "Request")
            if body_ir[0] not in ("ref", "map", "any"):
                fail(f"{op_id}: the request body is supported as an object only")
            body = {"ir": body_ir, "required": request.get("required", False)}
        ok = op["responses"].get("200") or fail(f"{op_id}: no 200 answer")
        content = ok.get("content", {}).get("application/json") or fail(f"{op_id}: the 200 answer is not JSON")
        result = self.parse(content["schema"], pascal(op_id) + "Result")
        segments = []
        for segment in path.strip("/").split("/"):
            match = re.fullmatch(r"\{(.+)\}", segment)
            if match:
                found = [p for p in params if p["in"] == "path" and p["wire"] == match.group(1)]
                if len(found) != 1:
                    fail(f"{op_id}: the path parameter {segment} is not described")
                segments.append(("param", found[0]["name"]))
            elif "{" in segment or "}" in segment:
                fail(f"{op_id}: the path segment {segment} is not supported")
            else:
                segments.append(("literal", segment))
        return {"id": op_id, "method": snake(op_id), "http_method": method.upper(), "path": path,
                "summary": op.get("summary"), "params": params, "body": body, "result": result, "segments": segments}


def lua_string(text):
    """A Lua string literal (JSON escapes are valid Lua 5.1 escapes for the ASCII range; the rest stays UTF-8)."""
    out = []
    for ch in text:
        code = ord(ch)
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif code < 32 or code == 127:
            out.append(f"\\{code:03d}")
        else:
            out.append(ch)
    return '"' + "".join(out) + '"'


def lua_type(ir):
    kind = ir[0]
    if kind in ("integer", "number", "boolean", "string", "datetime", "map", "any"):
        return f'{{ kind = "{kind}" }}'
    if kind in ("ref", "enum"):
        return f'{{ kind = "{kind}", name = {lua_string(ir[1])} }}'
    if kind == "list":
        return f'{{ kind = "list", of = {lua_type(ir[1])} }}'
    if kind == "null":
        return f'{{ kind = "null", of = {lua_type(ir[1])} }}'
    fail(f"no Lua type for {ir}")


def generate(contract, source):
    out = [f"-- Generated by scripts/generate.py from schema/{SCHEMA_FILE} (schema {source['schemaHash']}).",
           "-- Do not edit: change the generator and run scripts/generate.sh.",
           "--",
           "-- The contract as data: the schema hash, every schema (exponentialcms.schemas) and every operation",
           "-- (exponentialcms.operations). exponentialcms/init.lua makes a client method of each operation.",
           "",
           "local M = {}",
           "",
           "-- The schema hash of the contract this client was generated from (X-Exponential-Schema).",
           f"M.SCHEMA_HASH = {lua_string(source['schemaHash'])}",
           "",
           "-- Every schema: kind \"object\" (fields in contract order), \"enum\" (values) or \"alias\" (type).",
           "-- A type is { kind = integer|number|boolean|string|datetime|map|any|ref|enum|list|null, name =, of = }.",
           "M.schemas = {"]
    for name in sorted(contract.types):
        entry = contract.types[name]
        description = entry[2] or ""
        out.append(f"  [{lua_string(name)}] = {{")
        out.append(f'    kind = "{entry[0]}",')
        out.append(f"    description = {lua_string(description)},")
        if entry[0] == "object":
            out.append("    fields = {")
            for field in entry[1]:
                parts = [f"name = {lua_string(field['wire'])}", f"type = {lua_type(field['ir'])}",
                         f"required = {'true' if field['required'] else 'false'}"]
                if field["deprecated"]:
                    parts.append("deprecated = true")
                if field["description"]:
                    parts.append(f"description = {lua_string(field['description'])}")
                out.append(f"      {{ {', '.join(parts)} }},")
            out.append("    },")
        elif entry[0] == "enum":
            out.append(f"    values = {{ {', '.join(lua_string(v) for v in entry[1])} }},")
        else:
            out.append(f"    type = {lua_type(entry[1])},")
        out.append("  },")
    out.append("}")
    out.append("")
    out.append("-- Every operation, in contract order: the client method name, the HTTP method, the path segments (a string")
    out.append("-- is literal, a table names a parameter), the parameters (required ones are positional, in this order) and")
    out.append("-- the request body (JSON; positional after them when it is required, else the option body).")
    out.append("M.operations = {")
    for op in contract.operations:
        out.append("  {")
        out.append(f"    id = {lua_string(op['id'])},")
        out.append(f"    method = {lua_string(op['method'])},")
        out.append(f"    http_method = {lua_string(op['http_method'])},")
        out.append(f"    path = {lua_string(op['path'])},")
        out.append(f"    summary = {lua_string(op['summary'] or op['id'])},")
        segs = []
        for kind, value in op["segments"]:
            segs.append(lua_string(value) if kind == "literal" else f"{{ param = {lua_string(value)} }}")
        out.append(f"    segments = {{ {', '.join(segs)} }},")
        out.append("    params = {")
        for p in op["params"]:
            parts = [f"name = {lua_string(p['name'])}", f"wire = {lua_string(p['wire'])}", f"location = \"{p['in']}\"",
                     f"required = {'true' if p['required'] else 'false'}", f"type = {lua_type(p['ir'])}"]
            if p["minimum"] is not None:
                parts.append(f"minimum = {p['minimum']}")
            if p["maximum"] is not None:
                parts.append(f"maximum = {p['maximum']}")
            out.append(f"      {{ {', '.join(parts)} }},")
        out.append("    },")
        if op["body"]:
            out.append(f"    body = {{ required = {'true' if op['body']['required'] else 'false'}, "
                       f"type = {lua_type(op['body']['ir'])} }},")
        out.append(f"    result = {lua_type(op['result'])},")
        out.append("  },")
    out.append("}")
    out.append("")
    out.append("return M")
    return "\n".join(out) + "\n"


def main():
    document = json.loads(SCHEMA.read_text())
    if not str(document.get("openapi", "")).startswith("3.1"):
        fail("the contract is not OpenAPI 3.1")
    source = json.loads(SOURCE.read_text())
    contract = Contract(document)
    TARGET.write_text(generate(contract, source))
    print(f"PASS {len(contract.types)} types, {len(contract.operations)} operations, schema {source['schemaHash']}")


if __name__ == "__main__":
    main()
