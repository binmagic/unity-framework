// 不开 Unity 的情况下检查 Assembly-CSharp-Editor 能否编译：读 csproj 生成 csc 响应文件
// 用法：node compile_editor_check.js <spaceRoot> <outDir>
const fs = require('fs');
const path = require('path');
const root = process.argv[2];
const outDir = process.argv[3];
const s = fs.readFileSync(path.join(root, 'Assembly-CSharp-Editor.csproj'), 'utf8');
const files = [...s.matchAll(/<Compile Include="([^"]+)"/g)].map(m => path.join(root, m[1]));
const refs = [...s.matchAll(/<HintPath>([^<]+)<\/HintPath>/g)].map(m => m[1])
  .filter(r => !/Assembly-CSharp-Editor\.dll$/i.test(r))
  .map(r => (path.isAbsolute(r) ? r : path.join(root, r)));
const defs = (s.match(/<DefineConstants>([^<]*)/) || [])[1] || '';
const args = ['-nologo', '-noconfig', '-nostdlib+', '-target:library', '-langversion:9.0', '-unsafe+',
  '-nowarn:0169,0414,0649,0618,0067,0219,0168,0105,0108,0114,0162,0252,0429,0472,1998,4014,8632',
  '-out:"' + path.join(outDir, 'stg_editor_check.dll') + '"', '-define:' + defs];
const sa = path.join(root, 'Library/ScriptAssemblies');
if (fs.existsSync(sa)) for (const d of fs.readdirSync(sa)) {
  if (!/.dll$/i.test(d) || /^Assembly-CSharp-Editor.dll$/i.test(d)) continue;
  if (!refs.some(r => path.basename(r).toLowerCase() === d.toLowerCase())) refs.push(path.join(sa, d));
}
for (const r of refs) args.push('-r:"' + r + '"');
for (const f of files) args.push('"' + f + '"');
const rsp = path.join(outDir, 'stg_editor.rsp');
fs.writeFileSync(rsp, args.join('\n'));
console.log(files.length + ' files, ' + refs.length + ' refs -> ' + rsp);
