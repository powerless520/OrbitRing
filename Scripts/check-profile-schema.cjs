// Run with Ajv 8 on NODE_PATH. This checks exported v7 files, not native Mac backups.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const Ajv = require('ajv/dist/2020');
const schema = require('../Docs/OrbitRingProfile.schema.json');
const validate = new Ajv({strict: true}).compile(schema);
const files = ['Shared/Five.orbitring.json', 'Shared/Example.orbitring.json',
    'Shared/FromWindows.orbitring.json', 'Shared/Fixtures/Search.orbitring.json', ...process.argv.slice(2)];

for (const path of files) {
    const value = JSON.parse(fs.readFileSync(path, 'utf8'));
    assert(validate(value), path + ' ' + JSON.stringify(validate.errors));
    console.log('Profile schema passed', path);
}

const sample = JSON.parse(fs.readFileSync('Shared/Example.orbitring.json', 'utf8'));
for (const placement of ['leftThird', 'rightThird', 'leftTwoThirds', 'rightTwoThirds']) {
    const value = structuredClone(sample);
    Object.assign(value.profile.actions[0], { kind: 'window', target: '', placement });
    assert(validate(value), JSON.stringify(validate.errors));
}
for (const patch of [
    {kind: 'layoutRef', target: 'undo'},
    {kind: 'folder', target: '/private'}, {kind: 'website', target: 'https://user:pass@example.org'},
    {kind: 'group', children: []}, {kind: 'window'}, {kind: 'plugin'}, {browserID: 'private'},
    {kind: 'search', searchScope: 'unknown'}, {kind: 'search', target: 'private'}, {kind: 'terminal', searchScope: 'apps'},
    {chord: {code: 1}}, {placement: 'left'}, {target: 'private'}
]) {
    const value = structuredClone(sample);
    Object.assign(value.profile.actions[0], patch);
    assert(!validate(value), 'Unexpectedly accepted ' + JSON.stringify(patch));
}
const group = sample.profile.actions[4];
group.children[0] = structuredClone(group);
assert(!validate(sample), 'Unexpectedly accepted nested group');
