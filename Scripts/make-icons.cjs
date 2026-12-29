// Node.js and sharp are only needed to author the checked-in artwork (Docs/IconDesign.md).
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '..');
const sharp = require(require.resolve('sharp', { paths: [path.join(root, '.build/icon-tools')] }));
const check = process.argv.includes('--check');
function write(file, data) {
  const dest = path.join(root, file);
  if (!check) return fs.writeFileSync(dest, data);
  if (!fs.readFileSync(dest).equals(data)) throw new Error('Outdated icon: ' + file);
}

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

// For 16pt and 32pt at 1x, use the same planar ARGB format as Apple's iconutil.
// PNG in icp4 / icp5 can decode as noise when iconutil exports the icon set.
async function argb(png) {
  const rgba = await sharp(png).ensureAlpha().raw().toBuffer();
  const chunks = [Buffer.from('ARGB')];
  for (const channel of [3, 0, 1, 2]) {
    // Literal packets contain up to 128 straight-alpha channel values.
    for (let start = 0; start < rgba.length / 4; start += 128) {
      const count = Math.min(128, rgba.length / 4 - start);
      const packet = Buffer.alloc(count + 1);
      packet[0] = count - 1;
      for (let i = 0; i < count; i++) packet[i + 1] = rgba[4 * (start + i) + channel];
      chunks.push(packet);
    }
  }
  return Buffer.concat(chunks);
}

async function icns(images) {
  const slots = [[16, 'ic04', 'ic11'], [32, 'ic05', 'ic12'], [128, 'ic07', 'ic13'],
                 [256, 'ic08', 'ic14'], [512, 'ic09', 'ic10']];
  const entries = [];
  for (const [size, normal, retina] of slots) {
    const png = images.get(size);
    const double = await sharp(images.get(size * 2)).withMetadata({ density: 144 }).png().toBuffer();
    entries.push(record(normal, size <= 32 ? await argb(png) : png), record(retina, double));
  }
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
  const sizes = [...images.keys()];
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
  const artwork = size => (size <= 24 ? tray : size <= 48 ? compact : app).clone();
  const mac = new Map();
  for (const size of [16, 32, 64, 128, 256, 512, 1024]) {
    mac.set(size, await artwork(size).resize(size).png().toBuffer());
  }
  write('Resources/OrbitRing.icns', await icns(mac));
  // Window titles and the system tray start at 16px, the taskbar at 24px.
  // Include intermediate DPI frames, with tighter margins than the Mac Dock.
  const windows = new Map();
  for (const size of [16, 20, 24, 28, 30, 32, 36, 40, 42, 48, 56, 60, 64, 72, 80, 96, 128, 256]) {
    const inset = size <= 48 ? 54 : 42;
    const side = 1024 - inset * 2;
    const source = artwork(size).extract({ left: inset, top: inset, width: side, height: side });
    windows.set(size, await source.resize(size).png().toBuffer());
  }
  write('Windows/OrbitRing.ico', await ico(windows));
  write('Resources/OrbitRingMark.png', await compact.clone().resize(64).png().toBuffer());
  write('Resources/OrbitRingTemplate.png', await mono.clone().resize(18).png().toBuffer());
  write('Resources/OrbitRingTemplate@2x.png', await mono.resize(36).png().toBuffer());
  write('Docs/Icon.png', mac.get(256));
  if (check) console.log('OrbitRing icons match the SVG masters.');
}

main().catch(error => { console.error(error); process.exitCode = 1; });
