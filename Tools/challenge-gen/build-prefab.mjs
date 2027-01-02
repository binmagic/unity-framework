// 生成 MahjongChallenge.prefab：复用现有 MahjongSettings.prefab 的 Unity 组件模板，
// 仅保留静态骨架节点；日历日期格与规则详情由 MahjongChallengeView 在运行时动态构建。
// 运行：node Tools/challenge-gen/build-prefab.mjs
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const ROOT = path.resolve(import.meta.dirname, '../..');
const PREFAB_DIR = path.join(ROOT, 'Assets/Main/Prefabs/UI/Mahjong');
const SRC = fs.readFileSync(path.join(PREFAB_DIR, 'MahjongSettings.prefab'), 'utf8');

// 提取现成组件块作为模板（保证序列化字段完整、guid 可解析）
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

let seq = 1000000;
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

const root = addNode('MahjongChallenge', {
  anchorMin: [0, 0], anchorMax: [1, 1], pos: [0, 0], size: [0, 0], pivot: [0.5, 0.5],
});
const bg = addNode('Background', {
  parent: root, anchorMin: [0, 0], anchorMax: [1, 1], pos: [0, 0], size: [0, 0], pivot: [0.5, 0.5],
  image: 'dark',
});
// 面板尺寸按本项目竖屏设计分辨率 750×1750 设计（同类弹窗 Theme 719×899 / Settings 832×1318）
const panel = addNode('Panel', {
  parent: root, anchorMin: [0.5, 0.5], anchorMax: [0.5, 0.5], pos: [0, 0], size: [720, 1320], pivot: [0.5, 0.5],
  image: 'dark',
});

const addLabel = (parent, name, text, pos, size, fontSize, color) =>
  addNode(name, {
    parent, anchorMin: [0.5, 0.5], anchorMax: [0.5, 0.5], pos, size, pivot: [0.5, 0.5],
    tmp: { text, color: color || [1, 1, 1, 1], fontSize },
  });

addLabel(panel, 'TextTitle', 'CHALLENGE', [0, -62], [680, 60], 42, [1, 1, 1, 1]);

const btnPrev = addNode('ButtonPrevMonth', {
  parent: panel, anchorMin: [0, 1], anchorMax: [0, 1], pos: [64, -140], size: [80, 72], pivot: [0.5, 0.5],
  image: 'btn', button: true,
});
addLabel(btnPrev, 'TextPrev', '<', [0, 0], [80, 64], 40, [1, 1, 1, 1]);

addNode('TextMonth', {
  parent: panel, anchorMin: [0.5, 1], anchorMax: [0.5, 1], pos: [0, -140], size: [300, 70], pivot: [0.5, 0.5],
  tmp: { text: '2027-01', color: [1, 1, 1, 1], fontSize: 36 },
});

const btnNext = addNode('ButtonNextMonth', {
  parent: panel, anchorMin: [1, 1], anchorMax: [1, 1], pos: [-64, -140], size: [80, 72], pivot: [0.5, 0.5],
  image: 'btn', button: true,
});
addLabel(btnNext, 'TextNext', '>', [0, 0], [80, 64], 40, [1, 1, 1, 1]);

addNode('WeekHeader', {
  parent: panel, anchorMin: [0.5, 1], anchorMax: [0.5, 1], pos: [0, -200], size: [680, 40], pivot: [0.5, 0.5],
  tmp: { text: '周一  周二  周三  周四  周五  周六  周日', color: [0.9, 0.86, 0.8, 1], fontSize: 22 },
});
addNode('DayGrid', {
  parent: panel, anchorMin: [0.5, 1], anchorMax: [0.5, 1], pos: [0, -225], size: [700, 580], pivot: [0.5, 1],
});
addNode('ProgressText', {
  parent: panel, anchorMin: [0.5, 1], anchorMax: [0.5, 1], pos: [0, -836], size: [680, 44], pivot: [0.5, 0.5],
  tmp: { text: '0 / 0', color: [1, 1, 1, 1], fontSize: 26 },
});
addNode('BadgeText', {
  parent: panel, anchorMin: [0.5, 1], anchorMax: [0.5, 1], pos: [0, -884], size: [680, 44], pivot: [0.5, 0.5],
  tmp: { text: '', color: [1, 0.85, 0.4, 1], fontSize: 24 },
});
addNode('RuleText', {
  parent: panel, anchorMin: [0.5, 1], anchorMax: [0.5, 1], pos: [0, -1048], size: [680, 250], pivot: [0.5, 0.5],
  tmp: { text: '', color: [0.92, 0.9, 0.85, 1], fontSize: 24 },
});

const btnStart = addNode('ButtonStart', {
  parent: panel, anchorMin: [0.5, 0], anchorMax: [0.5, 0], pos: [-155, 62], size: [290, 96], pivot: [0.5, 0.5],
  image: 'btn', button: true,
});
addLabel(btnStart, 'TextStart', '开始挑战', [0, 0], [280, 80], 32, [1, 1, 1, 1]);

const btnClose = addNode('ButtonClose', {
  parent: panel, anchorMin: [0.5, 0], anchorMax: [0.5, 0], pos: [155, 62], size: [290, 96], pivot: [0.5, 0.5],
  image: 'btn', button: true,
});
addLabel(btnClose, 'TextClose', '关闭', [0, 0], [280, 80], 32, [1, 1, 1, 1]);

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
fs.writeFileSync(path.join(PREFAB_DIR, 'MahjongChallenge.prefab'), out, 'utf8');
const metaPath = path.join(PREFAB_DIR, 'MahjongChallenge.prefab.meta');
if (!fs.existsSync(metaPath)) {
  const guid = crypto.createHash('md5').update('mahjong-challenge:prefab').digest('hex');
  fs.writeFileSync(metaPath, `fileFormatVersion: 2\nguid: ${guid}\nPrefabImporter:\n  externalObjects: {}\n  userData: \n  assetBundleName: \n  assetBundleVariant: \n`, 'utf8');
}
console.log('MahjongChallenge.prefab nodes:', nodes.length);
