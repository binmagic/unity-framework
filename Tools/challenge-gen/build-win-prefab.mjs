// 生成 MahjongChallengeWin.prefab：挑战模式专用胜利界面静态骨架
// 复用 MahjongSettings.prefab 的 Unity 组件模板（TMP 文本 / Image / Button），
// 布局按本项目竖屏设计分辨率 750×1750、面板 720×1320 设计。
// 运行：node Tools/challenge-gen/build-win-prefab.mjs
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const ROOT = path.resolve(import.meta.dirname, '../..');
const PREFAB_DIR = path.join(ROOT, 'Assets/Main/Prefabs/UI/Mahjong');
const SRC = fs.readFileSync(path.join(PREFAB_DIR, 'MahjongSettings.prefab'), 'utf8');

function extractBlock(text, header) {
  const docs = text.split(/(?=^--- !u!)/m);
  const found = docs.find(d => d.startsWith(header));
  if (!found) throw new Error('missing template block: ' + header);
  return found.replace(/\n$/, '');
}
const TMPL = {
  canvasRenderer: extractBlock(SRC, '--- !u!222 &222149601722543712'),
  imageDark: extractBlock(SRC, '--- !u!114 &114599237560151094'),
  imageBtn: extractBlock(SRC, '--- !u!114 &114047868875963602'),
  button: extractBlock(SRC, '--- !u!114 &114211608573733592'),
  tmp: extractBlock(SRC, '--- !u!114 &114398852844286094'),
};

let seq = 2000000;
const nextId = (prefix) => String(prefix) + String(++seq).padStart(10, '0');
const nodes = [];
const docs = [];

function addNode(name, spec) {
  const go = nextId(1), rt = nextId(224), cr = nextId(222);
  const comps = [rt];
  if (spec.image || spec.button || spec.tmp) comps.push(cr);
  const mono = [];
  if (spec.image) mono.push(spec.image === 'btn' ? TMPL.imageBtn : TMPL.imageDark);
  if (spec.button) mono.push(TMPL.button);
  if (spec.tmp) mono.push(TMPL.tmp);
  for (const t of mono) comps.push(nextId(114));
  nodes.push({ name, go, rt, cr, comps, parent: spec.parent || null, spec, mono });
  return nodes[nodes.length - 1];
}

const root = addNode('MahjongChallengeWin', {
  anchorMin: [0, 0], anchorMax: [1, 1], pos: [0, 0], size: [0, 0], pivot: [0.5, 0.5],
});
addNode('Background', {
  parent: root, anchorMin: [0, 0], anchorMax: [1, 1], pos: [0, 0], size: [0, 0], pivot: [0.5, 0.5],
  image: 'dark',
});
const panel = addNode('Panel', {
  parent: root, anchorMin: [0.5, 0.5], anchorMax: [0.5, 0.5], pos: [0, 0], size: [720, 1320], pivot: [0.5, 0.5],
  image: 'dark',
});

// 顶部锚定文本（y 为相对面板顶部的负偏移）
const addTopLabel = (name, text, y, size, fontSize, color) =>
  addNode(name, {
    parent: panel, anchorMin: [0.5, 1], anchorMax: [0.5, 1], pos: [0, -y], size, pivot: [0.5, 0.5],
    tmp: { text, color: color || [1, 1, 1, 1], fontSize },
  });

addTopLabel('TextTitle', 'CHALLENGE CLEAR', 68, [680, 64], 44, [1, 1, 1, 1]);
addTopLabel('TextDate', '', 134, [680, 44], 26, [0.85, 0.83, 0.78, 1]);
addTopLabel('TextRankLabel', '榜单分数', 212, [680, 44], 28, [1, 0.88, 0.5, 1]);
addTopLabel('TextRankScore', '0', 306, [680, 124], 100, [1, 1, 1, 1]);
addTopLabel('TextRecord', '', 392, [680, 44], 28, [1, 0.84, 0.32, 1]);
addTopLabel('TextBreakdown', '', 476, [680, 46], 28, [0.95, 0.93, 0.88, 1]);
addTopLabel('TextTime', '', 540, [680, 44], 24, [0.82, 0.85, 0.9, 1]);
addTopLabel('TextStars', '', 620, [680, 46], 28, [1, 0.86, 0.45, 1]);
addTopLabel('TextTrophy', '', 690, [680, 46], 25, [0.9, 0.78, 0.95, 1]);
addTopLabel('TextBest', '', 752, [680, 44], 24, [0.8, 0.8, 0.78, 1]);
addTopLabel('TextFormula', '榜单分 = 积分 + 时间奖励（早于标准用时完成，越快奖励越高）', 836, [660, 72], 20, [0.66, 0.66, 0.62, 1]);

const btnRetry = addNode('ButtonRetry', {
  parent: panel, anchorMin: [0.5, 0], anchorMax: [0.5, 0], pos: [-155, 76], size: [290, 96], pivot: [0.5, 0.5],
  image: 'btn', button: true,
});
addTopLabelForBtn(btnRetry, 'TextRetry', '再挑战一次');

const btnBack = addNode('ButtonBack', {
  parent: panel, anchorMin: [0.5, 0], anchorMax: [0.5, 0], pos: [155, 76], size: [290, 96], pivot: [0.5, 0.5],
  image: 'btn', button: true,
});
addTopLabelForBtn(btnBack, 'TextBack', '返回日历');

function addTopLabelForBtn(parent, name, text) {
  return addNode(name, {
    parent, anchorMin: [0.5, 0.5], anchorMax: [0.5, 0.5], pos: [0, 0], size: [280, 80], pivot: [0.5, 0.5],
    tmp: { text, color: [1, 1, 1, 1], fontSize: 32 },
  });
}

function renderGo(n) {
  const compLines = n.comps.map(id => `  - component: {fileID: ${id}}`).join('\n');
  return `--- !u!1 &${n.go}
GameObject:
  m_ObjectHideFlags: 0
  m_CorrespondingSourceObject: {fileID: 0}
  m_PrefabInstance: {fileID: 0}
  m_PrefabAsset: {fileID: 0}
  serializedVersion: 6
  m_Component:
${compLines}
  m_Layer: 5
  m_Name: ${n.name}
  m_TagString: Untagged
  m_Icon: {fileID: 0}
  m_NavMeshLayer: 0
  m_StaticEditorFlags: 0
  m_IsActive: 1`;
}

function renderRt(n) {
  const childList = nodes.filter(c => c.parent === n).map(c => `  - {fileID: ${c.rt}}`).join('\n');
  const father = n.parent ? `  m_Father: {fileID: ${n.parent.rt}}` : '  m_Father: {fileID: 0}';
  const [ax, ay] = n.spec.anchorMin, [bx, by] = n.spec.anchorMax;
  const [px, py] = n.spec.pos, [sx, sy] = n.spec.size, [cx, cy] = n.spec.pivot;
  return `--- !u!224 &${n.rt}
RectTransform:
  m_ObjectHideFlags: 0
  m_CorrespondingSourceObject: {fileID: 0}
  m_PrefabInstance: {fileID: 0}
  m_PrefabAsset: {fileID: 0}
  m_GameObject: {fileID: ${n.go}}
  m_LocalRotation: {x: 0, y: 0, z: 0, w: 1}
  m_LocalPosition: {x: 0, y: 0, z: 0}
  m_LocalScale: {x: 1, y: 1, z: 1}
  m_ConstrainProportionsScale: 0
  m_Children:${childList ? '\n' + childList : ' []'}
${father}
  m_LocalEulerAnglesHint: {x: 0, y: 0, z: 0}
  m_AnchorMin: {x: ${ax}, y: ${ay}}
  m_AnchorMax: {x: ${bx}, y: ${by}}
  m_AnchoredPosition: {x: ${px}, y: ${py}}
  m_SizeDelta: {x: ${sx}, y: ${sy}}
  m_Pivot: {x: ${cx}, y: ${cy}}`;
}

function renderMono(n, tpl, id) {
  let body = tpl.replace(/m_GameObject: \{fileID: \d+\}/, `m_GameObject: {fileID: ${n.go}}`);
  if (n.spec.button && n.spec.image) {
    body = body.replace(/m_TargetGraphic: \{fileID: \d+\}/, `m_TargetGraphic: {fileID: ${n.comps[2]}}`);
  }
  const t = n.spec.tmp;
  if (t) {
    body = body.replace(/m_text: .*/, `m_text: "${t.text}"`);
    const [r, g, b, a] = t.color;
    body = body.replace(/m_Color: \{r: [\d.]+, g: [\d.]+, b: [\d.]+, a: [\d.]+\}/,
      `m_Color: {r: ${r}, g: ${g}, b: ${b}, a: ${a}}`);
    if (t.fontSize) {
      body = body.replace(/m_fontSize: [\d.]+/, `m_fontSize: ${t.fontSize}`)
        .replace(/m_fontSizeBase: [\d.]+/, `m_fontSizeBase: ${t.fontSize}`);
    }
  }
  return body.replace(/^--- !u!114 &\d+/, `--- !u!114 &${id}`);
}

for (const n of nodes) {
  docs.push(renderGo(n));
  docs.push(renderRt(n));
  if (n.spec.image || n.spec.button || n.spec.tmp) {
    docs.push(TMPL.canvasRenderer.replace(/m_GameObject: \{fileID: \d+\}/, `m_GameObject: {fileID: ${n.go}}`)
      .replace(/^--- !u!222 &\d+/, `--- !u!222 &${n.cr}`));
  }
  for (let i = 0; i < n.mono.length; i++) {
    docs.push(renderMono(n, n.mono[i], n.comps[2 + i]));
  }
}

const out = '%YAML 1.1\n%TAG !u! tag:unity3d.com,2011:\n' + docs.join('\n') + '\n';
fs.writeFileSync(path.join(PREFAB_DIR, 'MahjongChallengeWin.prefab'), out, 'utf8');
const metaPath = path.join(PREFAB_DIR, 'MahjongChallengeWin.prefab.meta');
if (!fs.existsSync(metaPath)) {
  const guid = crypto.createHash('md5').update('mahjong-challenge-win:prefab').digest('hex');
  fs.writeFileSync(metaPath, `fileFormatVersion: 2\nguid: ${guid}\nPrefabImporter:\n  externalObjects: {}\n  userData: \n  assetBundleName: \n  assetBundleVariant: \n`, 'utf8');
}
console.log('MahjongChallengeWin.prefab nodes:', nodes.length);
