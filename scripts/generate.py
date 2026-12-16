#!/usr/bin/env python3
"""Generates the Lua client from the kernel's core contract.

Reads schema/exponential-core.openapi.json (OpenAPI 3.1) and writes exponentialcms/generated.lua: the schema hash,
every schema of the contract as a description table (its fields, their types, which are required, the values of an
enum) and every operation (its path, its parameters, the schema of its answer). exponentialcms/init.lua turns each
operation into a method of the client. Never edit the generated file: change this generator and run
scripts/generate.sh.

A construct of the contract this generator does not know is an error, never a guess: when the kernel's contract
starts using one, CI fails here and the generator learns it in the same pull request.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCHEMA = ROOT / "schema" / "exponential-core.openapi.json"
SOURCE = ROOT / "schema" / "SOURCE.json"
TARGET = ROOT / "exponentialcms" / "generated.lua"
DOC_KEYS = {"description", "format", "minimum", "maximum", "deprecated", "example", "examples", "title", "default"}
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
        ("enum", name), ("list", ir), ("map"), ("null", ir)."""
        if "$ref" in schema:
            check_keys(schema, {"$ref"}, hint)
            return ("ref", self.ref_name(schema["$ref"]))
        if "oneOf" in schema:
            check_keys(schema, {"oneOf"}, hint)
            options = schema["oneOf"]
            rest = [o for o in options if o != {"type": "null"}]
            if len(options) != 2 or len(rest) != 1:
                fail(f"{hint}: oneOf is supported as [X, null] only")
            return ("null", self.parse(rest[0], hint))
        kind = schema.get("type")
        nullable = False
        if isinstance(kind, list):
            nullable = "null" in kind
            kinds = [k for k in kind if k != "null"]
            if len(kinds) != 1:
                fail(f"{hint}: a type list is supported as [X] or [X, null] only")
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
            if "properties" in schema:
                if "additionalProperties" in schema and schema["additionalProperties"] is not False:
                    fail(f"{hint}: properties with additionalProperties are not supported")
                self.struct(hint, schema)
                ir = ("ref", hint)
            else:
                if schema.get("additionalProperties", True) is not True:
                    fail(f"{hint}: only additionalProperties true is supported")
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
        check_keys(param, {"name", "in", "required", "schema"}, f"{op_name} parameter")
        where = param["in"]
        if where not in ("path", "query", "header"):
            fail(f"{op_name}: parameters in {where} are not supported")
        hint = component if component else op_name + pascal(param["name"])
        schema = param["schema"]
        ir = self.parse(schema, hint)
        if ir[0] in ("list", "map", "null", "ref"):
            fail(f"{op_name}: the parameter {param['name']} has a type that is not supported")
        return {"wire": param["name"], "name": snake(param["name"]), "in": where,
                "required": where == "path" or param.get("required", False), "ir": ir,
                "minimum": schema.get("minimum"), "maximum": schema.get("maximum"),
                "description": param.get("description")}

    def operation(self, path, method, op):
        if method != "get":
            fail(f"{method.upper()} {path}: only GET operations are supported")
        check_keys(op, {"operationId", "tags", "summary", "parameters", "responses", "security"}, path)
        op_id = op.get("operationId") or fail(f"{path}: no operationId")
        params = [self.parameter(p, pascal(op_id)) for p in op.get("parameters", [])]
        names = [p["name"] for p in params]
        if len(set(names)) != len(names):
            fail(f"{op_id}: two parameters have the same Lua name")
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
        return {"id": op_id, "method": snake(op_id), "path": path, "summary": op.get("summary"),
                "params": params, "result": result, "segments": segments}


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
    if kind in ("integer", "number", "boolean", "string", "datetime", "map"):
        return f'{{ kind = "{kind}" }}'
    if kind in ("ref", "enum"):
        return f'{{ kind = "{kind}", name = {lua_string(ir[1])} }}'
    if kind == "list":
        return f'{{ kind = "list", of = {lua_type(ir[1])} }}'
    if kind == "null":
        return f'{{ kind = "null", of = {lua_type(ir[1])} }}'
    fail(f"no Lua type for {ir}")


def generate(contract, source):
    out = [f"-- Generated by scripts/generate.py from schema/exponential-core.openapi.json (schema {source['schemaHash']}).",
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
           "-- A type is { kind = integer|number|boolean|string|datetime|map|ref|enum|list|null, name =, of = }.",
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
    out.append("-- Every operation, in contract order: the client method name, the path segments (a string is literal,")
    out.append("-- a table names a parameter) and the parameters (required ones are positional, in this order).")
    out.append("M.operations = {")
    for op in contract.operations:
        out.append("  {")
        out.append(f"    id = {lua_string(op['id'])},")
        out.append(f"    method = {lua_string(op['method'])},")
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
