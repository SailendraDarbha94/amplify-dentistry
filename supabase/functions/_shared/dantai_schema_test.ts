import { zodOutputFormat } from '@anthropic-ai/sdk/helpers/zod';
import { assert, assertEquals } from '@std/assert';
import { DraftOutput } from './dantai_prompt.ts';

/** The JSON schema the model is held to, as dantai-draft/index.ts sends it. */
function answerSchema(): Record<string, unknown> {
  return zodOutputFormat(DraftOutput).schema as Record<string, unknown>;
}

/** Places of [node] that are "this or that": an `anyOf`, or a list of types such as string or null. */
function unionTypes(node: unknown, path = '$'): string[] {
  if (node === null || typeof node !== 'object') return [];
  if (Array.isArray(node)) return node.flatMap((item, i) => unionTypes(item, `${path}[${i}]`));
  const record = node as Record<string, unknown>;
  return [
    ...(Array.isArray(record.anyOf) || Array.isArray(record.type) ? [path] : []),
    ...Object.entries(record).flatMap(([key, value]) => unionTypes(value, `${path}.${key}`)),
  ];
}

// On Claude 5.5 and earlier the API allows 16 parameters with union types in the schemas of one
// request, and each property that may be null is one
// (https://platform.claude.com/docs/en/build-with-claude/structured-outputs/earlier-models). Beyond
// that, or when the compiled schema grows too large, the request is refused with "Schema is too
// complex for compilation" and every dictation fails. Whether a property that refers to a shared
// definition counts once or at each use is not documented, so the schema keeps both numbers small:
// nullable strings and whole numbers are one shared definition each. A new field that may be null
// should reuse one of them; raise these numbers only after a live draft has succeeded with it.
Deno.test('the answer schema keeps the places that may be null few', () => {
  const schema = answerSchema();
  const unions = unionTypes(schema);
  assert(unions.length <= 6, `union types in the schema: ${unions.join(', ')}`);
  // The shared definitions: a nullable string and a nullable whole number.
  assertEquals(Object.keys((schema.$defs ?? {}) as Record<string, unknown>).length, 2);
});

Deno.test('the answer schema uses only what the API takes', () => {
  const text = JSON.stringify(answerSchema());
  // Every object closed, every key required: the API refuses open objects and loses optional keys.
  const objects = text.match(/"type":"object"/g)?.length ?? 0;
  assertEquals(text.match(/"additionalProperties":false/g)?.length ?? 0, objects);
  assertEquals(text.match(/"required":\[/g)?.length ?? 0, objects);
  // No keyword the API does not support or later models refuse.
  for (
    const keyword of ['"nullable"', '"oneOf"', '"minimum"', '"maximum"', '"minLength"', '"pattern"']
  ) {
    assert(!text.includes(keyword), keyword);
  }
});
