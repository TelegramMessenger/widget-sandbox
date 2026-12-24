import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';

const pkgRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const root = path.resolve(pkgRoot, '..', '..');

// The Swift package runs Nova and ships the .js alone; the others ship the .qbc of QuickJS next to them.
const SHIPPED: Record<string, string> = {
  ios: 'packages/ios/Sources/WidgetSandboxResources/WidgetJS',
  android: 'packages/android/widget-sandbox/src/main/assets/WidgetJS',
  desktop: 'packages/desktop/WidgetJS',
};

function files(dir: string, prefix = ''): string[] {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
    e.isDirectory() ? files(path.join(dir, e.name), path.join(prefix, e.name)) : [path.join(prefix, e.name)]).sort();
}

describe('shipped native bundles', () => {
  for (const [target, dir] of Object.entries(SHIPPED)) {
    it(`${target} ships exactly what a fresh build produces (rebuild with pnpm build:${target})`, () => {
      const out = fs.mkdtempSync(path.join(os.tmpdir(), `tw-bundles-${target}-`));
      try {
        const args = [path.join(pkgRoot, 'scripts', 'build-native-bundles.ts'), target, '--out', out];
        execFileSync(process.execPath, ['--import', 'tsx', ...args], { cwd: pkgRoot, stdio: 'pipe' });
        const fresh = files(out);
        assert.equal(fresh.some((f) => f.endsWith('.qbc')), target !== 'ios');
        assert.deepEqual(files(path.join(root, dir)), fresh, `${dir}: file list differs from a fresh build`);
        const stale = fresh.filter((f) => !fs.readFileSync(path.join(out, f)).equals(fs.readFileSync(path.join(root, dir, f))));
        assert.deepEqual(stale, [], `${dir}: stale against a fresh build`);
      } finally {
        fs.rmSync(out, { recursive: true, force: true });
      }
    });
  }
});
