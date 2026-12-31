// A file preview has no sibling resources. Bundle the page without a server.
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const source = new URL('../Website/', import.meta.url);
const output = new URL('../dist/website/', import.meta.url);
async function imageURI(path, type) {
  const bytes = await readFile(new URL(path, source));
  return 'data:image/' + type + ';base64,' + bytes.toString('base64');
}

const [template, styles, script, silk] = await Promise.all([
  readFile(new URL('index.html', source), 'utf8'),
  readFile(new URL('site.css', source), 'utf8'),
  readFile(new URL('site.js', source), 'utf8'),
  imageURI('silk.svg', 'svg+xml'),
]);

const css = styles.replace(/url\(['"]?silk\.svg['"]?\)/g, () => 'url("' + silk + '")');
let html = template
  .replace('<link rel="stylesheet" href="site.css">', () => '<style>\n' + css + '\n</style>')
  .replace('<script defer src="site.js"></script>', '')
  .replace('</body>', () => '<script>\n' + script + '\n</script>\n</body>');
const images = new Set(Array.from(template.matchAll(/"(\.\.\/Docs\/[\w.-]+\.(?:png|gif))"/g), m => m[1]));
for (const path of images) {
  html = html.replaceAll(path, await imageURI(path, path.split('.').pop()));
}
if (/["'](?:\.\.\/Docs\/|site\.css|site\.js|silk\.svg)|url\(silk\.svg/.test(html)) {
  throw new Error('The page still depends on external project files.');
}
await mkdir(output, { recursive: true });
await writeFile(new URL('index.html', output), html);
console.log('Built Vekori website:', fileURLToPath(output));
