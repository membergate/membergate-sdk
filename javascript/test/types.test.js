// The .d.ts files against the JavaScript they describe.  Without a
// TypeScript compiler this checks that every runtime export is declared
// (and the reverse), that each API method has its arguments type with the
// spec's argument names, and that the files are well formed.  With one
// (MG_TSC=path/to/typescript/lib/tsc.js), it also type-checks
// test/types/usage.ts against the package under several compiler settings.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import * as generated from '../src/generated.js';
import * as client from '../src/client.js';
import * as signing from '../src/signing.js';
import * as index from '../src/index.js';

const root = new URL('../', import.meta.url);
const read = (p) => readFileSync(new URL(p, root), 'utf8');
const spec = JSON.parse(readFileSync(new URL('../spec/membergate-api.json', root), 'utf8'));

// Names a .d.ts declares as values: export declare class/const/function X.
function declaredValues(text) {
  const names = new Set();
  for (const m of text.matchAll(/^export declare (?:class|const|function) ([A-Za-z_$][\w$]*)/gm)) names.add(m[1]);
  return names;
}
const pascal = (s) => s[0].toUpperCase() + s.slice(1);

for (const [file, mod] of [['generated', generated], ['client', client], ['signing', signing]]) {
  test(file + '.d.ts declares exactly the exports of ' + file + '.js', () => {
    const text = read('src/' + file + '.d.ts');
    const declared = declaredValues(text);
    // client.d.ts re-exports MembergateArgumentError from signing.
    if (/export \{ MembergateArgumentError \}/.test(text)) declared.add('MembergateArgumentError');
    assert.deepEqual([...declared].sort(), Object.keys(mod).sort());
  });
}

test('index.d.ts re-exports what index.js exports', () => {
  const text = read('src/index.d.ts');
  const named = new Set(['signing']);
  for (const m of text.matchAll(/^export \{([^}]*)\} from '\.\/client\.js';/gm)) {
    for (const n of m[1].split(',').map((s) => s.trim()).filter(Boolean)) named.add(n);
  }
  assert.match(text, /^export \* from '\.\/generated\.js';$/m);
  for (const n of Object.keys(generated)) named.add(n);
  assert.deepEqual([...named].sort(), Object.keys(index).sort());
  for (const n of named) {
    if (n !== 'signing' && !(n in generated)) assert.ok(n in client, n);
  }
});

test('every API method has a declaration and an arguments type with the spec names', () => {
  const dts = read('src/generated.d.ts');
  let count = 0;
  for (const [c, comp] of Object.entries(spec.components)) {
    const cls = dts.match(new RegExp('export declare class ' + pascal(c) + 'Component extends Component \\{([\\s\\S]*?)\\n\\}'));
    assert.ok(cls, c);
    for (const [m, e] of Object.entries(comp.methods)) {
      count++;
      const argsName = pascal(c) + pascal(m) + 'Args';
      assert.match(cls[1], new RegExp('\\n  ' + m + '\\(args\\??: ' + argsName + '\\): Promise<MembergateResponse>;'), c + '.' + m);
      const iface = dts.match(new RegExp('export interface ' + argsName + '(?:Base)? \\{([\\s\\S]*?)\\n\\}'));
      assert.ok(iface, argsName);
      const props = [...iface[1].matchAll(/^ {2}([A-Za-z_$][\w$]*)(\??):/gm)].map((x) => [x[1], x[2] === '']);
      const oneOf = new Set((e.oneOf || []).flat());
      assert.deepEqual(props, e.args.map((a) => [a.name, a.required && !oneOf.has(a.name)]), argsName);
      assert.match(iface[1], /\[extra: string\]: unknown;/);
      assert.ok(generated.METHODS[c + '.' + m], c + '.' + m);
      assert.equal(typeof generated.COMPONENTS[c].prototype[m], 'function');
    }
  }
  assert.equal(count, Object.keys(generated.METHODS).length);
  const keys = [...dts.matchAll(/^ {2}\| "([^"]+)";?$/gm)].map((x) => x[1]);
  assert.deepEqual(keys, Object.keys(generated.METHODS));
});

test('the .d.ts files are well formed and ASCII', () => {
  for (const f of ['src/index.d.ts', 'src/client.d.ts', 'src/signing.d.ts', 'src/generated.d.ts',
    'src/index.js', 'src/client.js', 'src/signing.js', 'src/generated.js']) {
    const text = read(f);
    assert.ok(/^[\x09\x0a\x0d\x20-\x7e]*$/.test(text), f + ' is not ASCII');
    // The .js files are parsed by importing them; in the .d.ts files,
    // brackets must balance once comments and strings are taken out.
    if (!f.endsWith('.d.ts')) continue;
    const code = text.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '')
      .replace(/'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*"/g, '""');
    const stack = [];
    const pairs = { ')': '(', ']': '[', '}': '{' };
    for (const ch of code) {
      if ('([{'.includes(ch)) stack.push(ch);
      else if (ch in pairs) assert.equal(stack.pop(), pairs[ch], f);
    }
    assert.equal(stack.length, 0, f);
  }
});

test('package.json points at files that exist', () => {
  const pkg = JSON.parse(read('package.json'));
  assert.equal(pkg.type, 'module');
  const paths = [pkg.main, pkg.types];
  for (const v of Object.values(pkg.exports)) {
    if (typeof v === 'string') paths.push(v);
    else paths.push(v.types, v.default);
  }
  for (const p of paths) assert.ok(existsSync(new URL(p, root)), p);
});

const tsc = process.env.MG_TSC;
test('TypeScript accepts the typings and test/types/usage.ts', { skip: tsc ? false : 'set MG_TSC to a tsc.js to type-check' }, () => {
  const cwd = fileURLToPath(root);
  const runs = [
    ['--module', 'nodenext', '--moduleResolution', 'nodenext', '--target', 'es2022', '--lib', 'es2022,dom'],
    ['--module', 'node16', '--moduleResolution', 'node16', '--target', 'es2020', '--lib', 'es2020,dom', '--exactOptionalPropertyTypes'],
    ['--module', 'esnext', '--moduleResolution', 'bundler', '--target', 'es2022', '--lib', 'es2022,dom'],
  ];
  for (const flags of runs) {
    const r = spawnSync(process.execPath, [tsc, '--noEmit', '--strict', ...flags, 'test/types/usage.ts'], { cwd, encoding: 'utf8' });
    assert.equal(r.status, 0, flags.join(' ') + '\n' + r.stdout + r.stderr);
  }
  // No DOM and no @types/node: the typings alone must still compile.
  const plain = spawnSync(process.execPath, [tsc, '--noEmit', '--strict', '--module', 'nodenext', '--moduleResolution', 'nodenext',
    '--target', 'es2022', '--lib', 'es2022', 'src/index.d.ts'], { cwd, encoding: 'utf8' });
  assert.equal(plain.status, 0, plain.stdout + plain.stderr);
});
