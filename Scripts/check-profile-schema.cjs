// Run with Ajv 8 on NODE_PATH for portable profiles and plugin manifests.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const Ajv = require('ajv/dist/2020');
const schema = require('../Docs/OrbitRingProfile.schema.json');
const ajv = new Ajv({strict: true});
const validate = ajv.compile(schema);
const validatePlugin = ajv.compile(require('../Docs/OrbitRingPlugin.schema.json'));
const files = ['Shared/Five.orbitring.json', 'Shared/Example.orbitring.json',
    'Shared/FromWindows.orbitring.json', 'Shared/Fixtures/Search.orbitring.json',
    'Shared/Plugins/Desk.plugin.json', 'Shared/Plugins/Developer.plugin.json', ...process.argv.slice(2)];

for (const path of files) {
    const value = JSON.parse(fs.readFileSync(path, 'utf8'));
    const check = path.endsWith('.plugin.json') ? validatePlugin : validate;
    assert(check(value), path + ' ' + JSON.stringify(check.errors));
    console.log('Schema passed', path);
}

// Keep editor validation in step with the 32-step and 30-second limits.
const plugin = structuredClone(require('../Shared/Plugins/Developer.plugin.json'));
const command = plugin.commands[0];
const browser = {kind: 'browser', value: ''};
for (const count of [0, 1, 8, 9, 32, 33]) {
    command.steps = Array(count).fill(browser);
    assert.equal(validatePlugin(plugin), count >= 1 && count <= 32, 'Step count ' + count);
}
for (const delay of ['0', '01', '1', '3000', '3001', '30000', '30001']) {
    command.steps = [{kind: 'wait', value: delay}, browser];
    assert.equal(validatePlugin(plugin), ['1', '3000', '3001', '30000'].includes(delay), 'Wait ' + delay);
}
command.steps = [{...browser, disabled: true}];
assert(!validatePlugin(plugin), 'Local execution flags must not travel with a plugin');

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
