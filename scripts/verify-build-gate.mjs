import fs from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const workflow = path.join(root, '.github', 'workflows', 'pr-checks.yml');
const buildScript = path.join(root, 'scripts', 'build-hap.ps1');
const profile = path.join(root, 'build-profile.json5');

for (const file of [workflow, buildScript, profile]) {
  if (!fs.existsSync(file)) throw new Error(`Missing build-gate file: ${path.relative(root, file)}`);
}

const workflowText = fs.readFileSync(workflow, 'utf8');
const scriptText = fs.readFileSync(buildScript, 'utf8');
const profileText = fs.readFileSync(profile, 'utf8');

const requiredWorkflowTokens = [
  'arkts-hap-build',
  'HARMONYOS_BUILD_RUNNER',
  'self-hosted',
  'scripts/build-hap.ps1',
];
for (const token of requiredWorkflowTokens) {
  if (!workflowText.includes(token)) throw new Error(`Build workflow is missing ${token}`);
}
if (!scriptText.includes('assembleHap')) throw new Error('Build script does not invoke assembleHap');

// Do not let a future change silently turn the debug gate into a release build.
if (!scriptText.includes("[string]$BuildMode = 'debug'") || !workflowText.includes('-BuildMode debug')) {
  throw new Error('The CI HAP gate must use the debug build mode');
}

// Keep the current signing configuration untouched, but make accidental CI
// release builds visible during review.
if (workflowText.includes("BuildMode = 'release'") || profileText.includes('release-keystore')) {
  console.log('Build profile contains a release signing configuration. CI uses debug mode only.');
}

console.log('Build gate configuration is valid.');
