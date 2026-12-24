// Run from macos.sh --report after building the Rust-linked Swift harness.
const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const fs = require('node:fs');

const run = (file, args, env = process.env) =>
    execFileSync(file, args, {encoding: 'utf8', env, stdio: ['ignore', 'pipe', 'inherit']}).trim();

const rounds = 8;
const rows = ['round,engine,p50_ns,p95_ns,digest,checksum'];
const timings = {native: [], rust: []};
for (let round = 1; round <= rounds; round++) {
    // Alternate the starting engine to balance warm caches and runner drift.
    for (const engine of round % 2 ? ['native', 'rust'] : ['rust', 'native']) {
        const line = run('.build/benchmarks/Baseline', ['--trace'],
            {...process.env, ORBITRING_ENGINE: engine});
        const [actual, ...values] = line.split(',');
        const [p50, p95, digest, checksum] = values.map(Number);
        assert.equal(actual, engine);
        assert.equal(values.length, 4);
        assert(p50 > 0 && p95 >= p50 && Number.isFinite(p95), 'Invalid trace timings');
        assert.equal(digest, 166605165);
        assert.equal(checksum, 1152260336);
        timings[engine].push({p50, p95});
        rows.push(`${round},${line}`);
    }
}

function median(engine, metric) {
    const sorted = timings[engine].map(row => row[metric]).sort((a, b) => a - b);
    const mid = sorted.length / 2;
    return (sorted[Math.floor(mid)] + sorted[Math.ceil(mid) - 1]) / 2;
}

const summary = [
    '## macOS 手势回放性能',
    '',
    `提交 \`${run('git', ['rev-parse', 'HEAD'])}\` · macOS ${run('sw_vers', ['-productVersion'])} · ${run('uname', ['-m'])}`,
    '',
    '| 每点耗时 | Swift 原生 (ns) | Rust (ns) | Rust 相对原生变化 |',
    '| --- | ---: | ---: | ---: |'
];
for (const metric of ['p50', 'p95']) {
    const native = median('native', metric);
    const rust = median('rust', metric);
    const delta = (rust / native - 1) * 100;
    summary.push(`| ${metric.toUpperCase()} | ${native.toFixed(3)} | ${rust.toFixed(3)} | ${delta > 0 ? '+' : ''}${delta.toFixed(1)}% |`);
}
summary.push('',
    `共 ${rounds} 轮，交替启动两个引擎。每次预热 200 遍，再计时 31 批，每批回放 2,000 遍 64 点轨迹。`,
    '先对批次平均每点耗时取分位数，再对各轮取中位数。负值表示 Rust 耗时更低。',
    '', '全部回放通过摘要和校验和检查。仅测当前架构的手势计算，未计入界面渲染和输入延迟。共享主机上的耗时仅供参考。', '');

const dir = '.build/benchmarks/report';
fs.mkdirSync(dir, {recursive: true});
fs.writeFileSync(`${dir}/trace.csv`, rows.join('\n') + '\n');
fs.writeFileSync(`${dir}/summary.md`, summary.join('\n'));
console.log(summary.join('\n'));
