// Run with Node.js and sharp (see Docs/IconDesign.md). App builds use the checked-in files.
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '..');
const sharp = require(require.resolve('sharp', { paths: [path.join(root, '.build/icon-tools')] }));
const write = (file, data) => fs.writeFileSync(path.join(root, file), data);

async function render(name) {
  // Rasterize at the design size first so filters and fine gaps survive downsampling.
  const svg = path.join(root, 'Docs/Brand', name + '.svg');
  return sharp(await sharp(svg).png().toBuffer());
}

function record(type, data) {
  const header = Buffer.alloc(8);
  header.write(type);
  header.writeUInt32BE(data.length + 8, 4);
  return Buffer.concat([header, data]);
}

function icns(images) {
  // Each pair is the 1x and 2x representation for the same logical size.
  const slots = [[16, 'icp4', 'ic11'], [32, 'icp5', 'ic12'], [128, 'ic07', 'ic13'],
                 [256, 'ic08', 'ic14'], [512, 'ic09', 'ic10']];
  const entries = slots.flatMap(([size, normal, retina]) =>
    [record(normal, images.get(size)), record(retina, images.get(size * 2))]);
  const toc = Buffer.concat(entries.map(entry => entry.subarray(0, 8)));
  return record('icns', Buffer.concat([record('TOC ', toc), ...entries]));
}

// Use 32-bit DIBs for small icons loaded by .NET Framework and PNG for large frames.
async function dib(png, size) {
  const rgba = await sharp(png).flip().raw().toBuffer(); // DIB scanlines start at the bottom.
  const header = Buffer.alloc(40);
  header.writeUInt32LE(40);
  header.writeUInt32LE(size, 4);
  header.writeUInt32LE(2 * size, 8); // color and AND mask
  header.writeUInt16LE(1, 12);
  header.writeUInt16LE(32, 14);
  const stride = Math.ceil(size / 32) * 4;
  const mask = Buffer.alloc(stride * size);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const p = (y * size + x) * 4;
      [rgba[p], rgba[p + 2]] = [rgba[p + 2], rgba[p]]; // BGRA
      if (!rgba[p + 3]) mask[y * stride + (x >> 3)] |= 128 >> (x & 7);
    }
  }
  return Buffer.concat([header, rgba, mask]);
}

async function ico(images) {
  const sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256];
  const directory = Buffer.alloc(6 + 16 * sizes.length);
  directory.writeUInt16LE(1, 2);
  directory.writeUInt16LE(sizes.length, 4);
  const parts = [directory];
  let offset = directory.length;
  for (const [i, size] of sizes.entries()) {
    const png = images.get(size);
    const data = size < 64 ? await dib(png, size) : png;
    const pos = 6 + 16 * i;
    directory[pos] = directory[pos + 1] = size % 256;
    directory.writeUInt16LE(1, pos + 4);
    directory.writeUInt16LE(32, pos + 6);
    directory.writeUInt32LE(data.length, pos + 8);
    directory.writeUInt32LE(offset, pos + 12);
    parts.push(data);
    offset += data.length;
  }
  return Buffer.concat(parts);
}

async function main() {
  const app = await render('app');
  const compact = await render('compact');
  const tray = await render('tray');
  const mono = await render('mono');
  const images = new Map();
  for (const size of [16, 20, 24, 32, 40, 48, 64, 128, 256, 512, 1024]) {
    const source = size < 32 ? tray : size < 64 ? compact : app;
    images.set(size, await source.clone().resize(size).png().toBuffer());
  }
  write('Resources/OrbitRing.icns', icns(images));
  write('Windows/OrbitRing.ico', await ico(images));
  write('Resources/OrbitRingMark.png', await compact.resize(64).png().toBuffer());
  write('Resources/OrbitRingTemplate.png', await mono.clone().resize(18).png().toBuffer());
  write('Resources/OrbitRingTemplate@2x.png', await mono.resize(36).png().toBuffer());
  write('Docs/Icon.png', images.get(256));
}

main().catch(error => { console.error(error); process.exitCode = 1; });
