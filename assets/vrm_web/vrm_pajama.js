// 睡衣：按当前模型的静止姿态量体，现场生成一套轻薄的夏款短袖短裤 + 露跟小拖鞋，跟随同一副骨骼。
// 原模型的小腿被靴子 / 长袜占着，露出来的部分按手的肤色补一层皮肤。
// 不改模型文件：穿上时用「去掉被盖住三角面」的索引替换原索引，脱下时换回。
// 量体或生成失败时保持原衣服，绝不允许先藏衣服再生成。
import * as THREE from 'three';

const SECTORS = 24;
const FABRIC = [0.42, 0.74, 0.95]; // 清爽天蓝：不能用浅粉，远看会和肤色混在一起
const WHITE = [1.0, 0.98, 0.97];
const ROSE = [1.0, 0.50, 0.68];
const BLANK_UV = [0.004, 0.004];
const HIDE_BONE = /skirt|ribbon|sleeve/i;
const KEEP_BONE = /hair|tail|ear|ahoge|bang/i;
const HIDE_MAT = /_CLOTH|Shoes|Tops|Onepiece|Bottoms|Accessory_.*CLOTH/i;
const SKIP_MAT = /Face|Eye|Lids|Mouth|Hair|Horn|Dragon|WhaleTail|CatEar|Neck/i;
const BONES = ['hips', 'spine', 'chest', 'upperChest', 'neck', 'leftUpperArm', 'leftLowerArm', 'leftHand', 'rightUpperArm', 'rightLowerArm', 'rightHand',
  'leftUpperLeg', 'leftLowerLeg', 'leftFoot', 'rightUpperLeg', 'rightLowerLeg', 'rightFoot'];
const clamp01 = (x) => Math.min(1, Math.max(0, x));
const smooth = (a, b, x) => { const t = clamp01((x - a) / (b - a)); return t * t * (3 - 2 * t); };

function createFabricTexture() {
  const c = document.createElement('canvas');
  c.width = c.height = 256;
  const g = c.getContext('2d');
  g.fillStyle = '#ffffff';
  g.fillRect(0, 0, 256, 256);
  const star = (x, y, r, color) => {
    g.fillStyle = color;
    g.beginPath();
    for (let i = 0; i < 10; i++) {
      const a = i * Math.PI / 5 - Math.PI / 2;
      const q = i % 2 ? r * 0.5 : r;
      g.lineTo(x + Math.cos(a) * q, y + Math.sin(a) * q);
    }
    g.fill();
  };
  const moon = (x, y, r) => {
    g.fillStyle = '#fff3a8';
    g.beginPath(); g.arc(x, y, r, 0, Math.PI * 2); g.fill();
    g.fillStyle = '#ffffff';
    g.beginPath(); g.arc(x + r * 0.5, y - r * 0.25, r * 0.85, 0, Math.PI * 2); g.fill();
  };
  star(64, 60, 17, '#fff6b8'); star(192, 188, 17, '#fff6b8');
  star(128, 124, 9, '#d6c4ff'); star(224, 40, 9, '#d6c4ff'); star(36, 200, 9, '#d6c4ff');
  moon(188, 70, 19); moon(72, 180, 19);
  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
  tex.anisotropy = 4;
  return tex;
}

/** 收集骨骼静止位置、每个可遮挡网格的主导骨骼分区 */
function survey(vrm) {
  const raw = {};
  for (const n of BONES) {
    const node = vrm.humanoid.getRawBoneNode(n);
    if (node) raw[n] = node;
  }
  const regionOf = new Map(Object.entries(raw).map(([n, node]) => [node, n]));
  const headNode = vrm.humanoid.getRawBoneNode('head');
  const meshes = [];
  vrm.scene.traverse((o) => {
    if (!o.isSkinnedMesh || !o.geometry.index) return;
    const mats = Array.isArray(o.material) ? o.material : [o.material];
    const name = mats[0] ? mats[0].name || '' : '';
    if (HIDE_MAT.test(name)) meshes.push({ mesh: o, cloth: true });
    else if (!SKIP_MAT.test(name)) meshes.push({ mesh: o, cloth: false });
  });
  const bodies = meshes.filter((m) => !m.cloth);
  if (!bodies.length) throw new Error('找不到身体网格');
  // 有的模型脖子皮肤是单独一小块网格，领口必须接到它的下沿，中间才不会露空
  let neckSkinY = null;
  vrm.scene.traverse((o) => {
    if (!o.isSkinnedMesh || !/Neck/i.test((Array.isArray(o.material) ? o.material[0] : o.material).name || '')) return;
    o.geometry.computeBoundingBox();
    neckSkinY = o.geometry.boundingBox.min.y;
  });
  bodies.sort((a, b) => b.mesh.geometry.index.count - a.mesh.geometry.index.count);
  const body = bodies[0].mesh;

  const inverse = {};
  const rest = {};
  for (const [n, node] of Object.entries(raw)) {
    for (const { mesh } of [{ mesh: body }, ...meshes]) {
      const i = mesh.skeleton.bones.indexOf(node);
      if (i < 0) continue;
      inverse[n] = mesh.skeleton.boneInverses[i].clone();
      rest[n] = new THREE.Vector3().setFromMatrixPosition(inverse[n].clone().invert());
      break;
    }
  }
  for (const n of BONES) if (n !== 'upperChest' && n !== 'chest' && !rest[n]) throw new Error(`睡衣缺少骨骼 ${n}`);

  for (const m of meshes) {
    const kinds = m.mesh.skeleton.bones.map((b) => {
      if (KEEP_BONE.test(b.name)) return 'keep';
      if (HIDE_BONE.test(b.name)) return 'hide';
      let p = b;
      while (p && !regionOf.has(p)) {
        if (p === headNode) return 'keep';
        p = p.parent;
      }
      return p ? regionOf.get(p) : 'keep';
    });
    const { skinIndex, skinWeight } = m.mesh.geometry.attributes;
    m.region = new Array(skinIndex.count);
    for (let i = 0; i < skinIndex.count; i++) {
      let best = 0;
      let w = -1;
      for (let k = 0; k < 4; k++) {
        const q = skinWeight.getComponent(i, k);
        if (q > w) { w = q; best = skinIndex.getComponent(i, k); }
      }
      m.region[i] = kinds[best];
    }
  }
  return { raw, rest, inverse, meshes, body, neckSkinY };
}

/** 按外形找肩顶与脖根高度：骨骼可能比外形低一截，不能只信骨骼 */
function measureNeckline(info, unit) {
  const { rest } = info;
  const from = rest.leftUpperArm.y - 0.06 * unit;
  const step = 0.012 * unit;
  const rows = Array.from({ length: 22 }, () => []);
  const v = new THREE.Vector3();
  for (const m of info.meshes) {
    if (m.cloth) continue;
    const pos = m.mesh.geometry.attributes.position;
    for (let i = 0; i < pos.count; i++) {
      if (!['chest', 'upperChest', 'neck'].includes(m.region[i])) continue;
      v.fromBufferAttribute(pos, i);
      const k = Math.floor((v.y - from) / step);
      if (k >= 0 && k < rows.length) rows[k].push(Math.abs(v.x - rest.hips.x));
    }
  }
  const half = rows.map((r) => (r.length ? r.sort((a, b) => a - b)[Math.floor((r.length - 1) * 0.95)] : 0));
  const widest = Math.max(...half);
  let shoulder = 0;
  half.forEach((h, i) => { if (h > widest * 0.72) shoulder = i; });
  let neck = shoulder + 1;
  while (neck < half.length - 1 && half[neck] > 0.058 * unit) neck++;
  let collarY = Math.max(rest.neck.y - 0.004 * unit, from + (neck + 0.5) * step);
  if (info.neckSkinY !== null) collarY = Math.max(collarY, info.neckSkinY + 0.012 * unit);
  return { collarY: Math.min(collarY, rest.neck.y + 0.10 * unit), shoulderY: from + (shoulder + 0.5) * step, shoulderHalf: widest };
}

/** 把 [区域] 的身体顶点按沿轴位置分到环、按角度分到扇区，取较高分位半径 */
function measureTube(info, regions, frames, reach) {
  const want = new Set(regions);
  const bins = frames.map(() => Array.from({ length: SECTORS }, () => []));
  const v = new THREE.Vector3();
  const d = new THREE.Vector3();
  for (const m of info.meshes) {
    if (m.cloth) continue;
    const pos = m.mesh.geometry.attributes.position;
    for (let i = 0; i < pos.count; i++) {
      if (!want.has(m.region[i])) continue;
      v.fromBufferAttribute(pos, i);
      let hit = -1;
      let near = reach;
      for (let f = 0; f < frames.length; f++) {
        const h = Math.abs(d.copy(v).sub(frames[f].c).dot(frames[f].t));
        if (h < near) { near = h; hit = f; }
      }
      if (hit < 0) continue;
      d.copy(v).sub(frames[hit].c);
      const x = d.dot(frames[hit].u);
      const y = d.dot(frames[hit].w);
      const s = Math.floor(((Math.atan2(y, x) / (Math.PI * 2) + 1) % 1) * SECTORS) % SECTORS;
      bins[hit][s].push(Math.hypot(x, y));
    }
  }
  return bins.map((ring) => ring.map((list) => {
    if (!list.length) return 0;
    list.sort((a, b) => a - b);
    return list[Math.floor((list.length - 1) * 0.86)];
  }));
}

/** 补空扇区、夹在合理范围内，再绕圈和沿轴各平滑两遍，得到没有皱褶的宽松轮廓 */
function relax(radii, lo, hi) {
  let out = radii.map((ring, f) => ring.map((r) => Math.min(hi(f), Math.max(lo(f), r))));
  for (let pass = 0; pass < 3; pass++) {
    out = out.map((ring, f) => ring.map((r, s) => {
      const side = (ring[(s + 1) % SECTORS] + ring[(s + SECTORS - 1) % SECTORS]) * 0.5;
      const along = ((out[f - 1] || ring)[s] + (out[f + 1] || ring)[s]) * 0.5;
      return Math.max(r * 0.985, r * 0.4 + side * 0.3 + along * 0.3);
    }));
  }
  return out;
}

class GarmentBuilder {
  constructor(boneNames) {
    this.idx = Object.fromEntries(boneNames.map((n, i) => [n, i]));
    this.position = []; this.uv = []; this.color = []; this.skinIndex = []; this.skinWeight = []; this.index = [];
  }

  vertex(p, uv, color, weights) {
    this.position.push(p.x, p.y, p.z);
    this.uv.push(uv[0], uv[1]);
    this.color.push(...color);
    const list = Object.entries(weights).filter(([n, w]) => w > 0.001 && n in this.idx).sort((a, b) => b[1] - a[1]).slice(0, 4);
    const sum = list.reduce((s, [, w]) => s + w, 0) || 1;
    for (let k = 0; k < 4; k++) {
      this.skinIndex.push(list[k] ? this.idx[list[k][0]] : 0);
      this.skinWeight.push(list[k] ? list[k][1] / sum : 0);
    }
    return this.position.length / 3 - 1;
  }

  /** rings: [{c,u,w,r:[SECTORS],color,plain,v}]，weightAt(ring, 单位方向点) */
  tube(rings, weightAt, uScale) {
    const base = [];
    const p = new THREE.Vector3();
    rings.forEach((ring) => {
      base.push(this.position.length / 3);
      for (let s = 0; s <= SECTORS; s++) {
        const a = ((s + 0.5) / SECTORS) * Math.PI * 2;
        const r = ring.r[s % SECTORS];
        p.copy(ring.c).addScaledVector(ring.u, Math.cos(a) * r).addScaledVector(ring.w, Math.sin(a) * r);
        this.vertex(p, ring.plain ? BLANK_UV : [(s / SECTORS) * uScale, ring.v], ring.color, weightAt(ring, p));
      }
    });
    for (let f = 0; f + 1 < rings.length; f++) {
      for (let s = 0; s < SECTORS; s++) {
        const a = base[f] + s;
        const b = base[f + 1] + s;
        this.index.push(a, a + 1, b, b, a + 1, b + 1);
      }
    }
  }

  blob(center, scale, color, weights, rot = null, geo = new THREE.SphereGeometry(1, 12, 9)) {
    const pos = geo.attributes.position;
    const base = this.position.length / 3;
    const p = new THREE.Vector3();
    const q = rot ? new THREE.Quaternion().setFromEuler(new THREE.Euler(...rot)) : null;
    for (let i = 0; i < pos.count; i++) {
      p.fromBufferAttribute(pos, i).multiply(scale);
      if (q) p.applyQuaternion(q);
      this.vertex(p.add(center), BLANK_UV, color, weights);
    }
    for (let i = 0; i < geo.index.count; i++) this.index.push(base + geo.index.getX(i));
    geo.dispose();
  }

  build() {
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.Float32BufferAttribute(this.position, 3));
    g.setAttribute('uv', new THREE.Float32BufferAttribute(this.uv, 2));
    g.setAttribute('color', new THREE.Float32BufferAttribute(this.color, 3));
    g.setAttribute('skinIndex', new THREE.Uint16BufferAttribute(this.skinIndex, 4));
    g.setAttribute('skinWeight', new THREE.Float32BufferAttribute(this.skinWeight, 4));
    g.setIndex(this.index);
    g.computeVertexNormals();
    // 位置相同的接缝顶点共用法线，否则管子背后有一条亮线
    const n = g.attributes.normal;
    const seen = new Map();
    for (let i = 0; i < n.count; i++) {
      const key = `${this.position[i * 3].toFixed(4)},${this.position[i * 3 + 1].toFixed(4)},${this.position[i * 3 + 2].toFixed(4)}`;
      const j = seen.get(key);
      if (j === undefined) { seen.set(key, i); continue; }
      const m = new THREE.Vector3(n.getX(i) + n.getX(j), n.getY(i) + n.getY(j), n.getZ(i) + n.getZ(j)).normalize();
      n.setXYZ(i, m.x, m.y, m.z);
      n.setXYZ(j, m.x, m.y, m.z);
    }
    return g;
  }
}

/** 沿骨链取环：每环中心、切线与两个横向轴 */
function limbFrames(points, count, ref) {
  const lens = points.slice(1).map((p, i) => p.distanceTo(points[i]));
  const total = lens.reduce((a, b) => a + b, 0);
  const frames = [];
  for (let i = 0; i < count; i++) {
    let d = (i / (count - 1)) * total;
    let k = 0;
    while (k < lens.length - 1 && d > lens[k]) { d -= lens[k]; k++; }
    const t = points[k + 1].clone().sub(points[k]).normalize();
    const u = ref.clone().addScaledVector(t, -ref.dot(t)).normalize();
    frames.push({ c: points[k].clone().addScaledVector(t, d), t, u, w: new THREE.Vector3().crossVectors(t, u).normalize(), s: (i / (count - 1)) * total });
  }
  frames.total = total;
  frames.joint = lens[0];
  return frames;
}

/** 取手部贴图的平均肤色（偏亮的一半），补出来的手臂和小腿才接得上 */
function sampleSkin(info) {
  // 优先从独立皮肤网格（材质名含 Skin 且含手部顶点，如大肥鱼 Material_skin_unified）采肤色，
  // 避免 info.body 为鞋袜/衣物网格时采出灰蓝色
  const skinMeshEntry = info.meshes.find((q) => {
    if (q.cloth) return false;
    const mat = Array.isArray(q.mesh.material) ? q.mesh.material[0] : q.mesh.material;
    return mat && /skin/i.test(mat.name || '') && q.region.some((r) => r === 'leftHand' || r === 'rightHand');
  });
  const m = skinMeshEntry || info.meshes.find((q) => !q.cloth && q.mesh === info.body);
  const src = Array.isArray(m.mesh.material) ? m.mesh.material[0] : m.mesh.material;
  // 没有贴图、颜色画在顶点上的模型（白龙娘）：直接取手上顶点的平均色，本来就是线性值
  if (!src.map) {
    const col = m.mesh.geometry.attributes.color;
    const sum = [0, 0, 0];
    let n = 0;
    for (let i = 0; col && i < col.count; i++) {
      if (!/Hand$/.test(m.region[i])) continue;
      sum[0] += col.getX(i); sum[1] += col.getY(i); sum[2] += col.getZ(i); n++;
    }
    if (!n) throw new Error('取不到肤色');
    const flat = src.clone();
    flat.ignoreVertexColor = true;
    const avg = new THREE.Color(sum[0] / n, sum[1] / n, sum[2] / n);
    // 读取未受亮光压暗前的原始基色，避免白天建睡衣时二次压暗导致夜晚发黑或手腕断层
    const origCol = (src.userData && src.userData.__nekoOrigColor) ? src.userData.__nekoOrigColor : src.color;
    const origShade = (src.userData && src.userData.__nekoOrigShade) ? src.userData.__nekoOrigShade : src.shadeColorFactor;
    flat.color = origCol.clone().multiply(avg);
    if (origShade) flat.shadeColorFactor = origShade.clone().multiply(avg);
    flat.userData = {
      ...(flat.userData || {}),
      __nekoOrigColor: flat.color.clone(),
      __nekoOrigShade: flat.shadeColorFactor ? flat.shadeColorFactor.clone() : null
    };
    flat.name = 'NekoPajama_SkinFill';
    flat.needsUpdate = true;
    return flat;
  }
  const cv = document.createElement('canvas');
  cv.width = cv.height = 512;
  const g = cv.getContext('2d', { willReadFrequently: true });
  const skinSrcImg = (src.map.userData && src.map.userData.pajamaThumb) || src.map.image;
  g.drawImage(skinSrcImg, 0, 0, 512, 512);
  const px = g.getImageData(0, 0, 512, 512).data;
  const uv = m.mesh.geometry.attributes.uv;
  // 有的模型手画在手套上，身体贴图里没有手，就改取上臂皮肤
  const has = m.region.some((q) => q === 'leftHand' || q === 'rightHand');
  const zone = has ? ['leftHand', 'rightHand'] : ['leftUpperArm', 'rightUpperArm'];
  const list = [];
  const wrap = (t) => Math.min(511, Math.floor((t - Math.floor(t)) * 512));
  for (let i = 0; i < uv.count; i++) {
    if (!zone.includes(m.region[i])) continue;
    const o = (wrap(uv.getY(i)) * 512 + wrap(uv.getX(i))) * 4;
    list.push([px[o], px[o + 1], px[o + 2]]);
  }
  if (!list.length) throw new Error('取不到肤色');
  list.sort((a, b) => (b[0] + b[1] + b[2]) - (a[0] + a[1] + a[2]));
  const half = list.slice(Math.floor(list.length * 0.1), Math.ceil(list.length * 0.6));
  const c = [0, 1, 2].map((k) => half.reduce((s, q) => s + q[k], 0) / half.length / 255);
  const color = new THREE.Color().setRGB(c[0], c[1], c[2], THREE.SRGBColorSpace);
  // 沿用身体材质的明暗算法，只把贴图换成纯肤色，灯光一变两边一起变
  const mat = src.clone();
  mat.map = null;
  mat.shadeMultiplyTexture = null;
  mat.normalMap = null;
  mat.color = src.color.clone().multiply(color);
  if (src.shadeColorFactor) mat.shadeColorFactor = src.shadeColorFactor.clone().multiply(color);
  // 手若另有带自身亮度的皮肤材质，补出的手臂跟着同样亮，否则手腕处会断成两截颜色
  const lit = info.meshes.map((q) => [].concat(q.mesh.material)[0]).find((q) => q.name === 'Body_Skin' && q.emissiveMap && q.emissive);
  if (lit) {
    mat.emissiveMap = null;
    mat.emissive = lit.emissive.clone().multiply(color);
    mat.emissiveIntensity = lit.emissiveIntensity;
    if (lit.shadeColorFactor) mat.shadeColorFactor = lit.shadeColorFactor.clone().multiply(color);
  }
  mat.name = 'NekoPajama_SkinFill';
  mat.needsUpdate = true;
  return mat;
}

function buildGarment(info) {
  const { rest, body } = info;
  const names = BONES.filter((n) => rest[n]);
  const g = new GarmentBuilder(names);      // 布料
  const skin = new GarmentBuilder(names);   // 露出来的小臂、小腿、脚
  const shoe = new GarmentBuilder(names);   // 拖鞋单独一件，上床时脱掉
  const chestName = rest.chest ? 'chest' : 'spine';
  const topName = rest.upperChest ? 'upperChest' : chestName;
  const unit = (rest.neck.y - rest.leftFoot.y) / 1.15;           // 体型比例，后面的厘米数都乘它
  const front = Math.sign(info.frontZ) || 1;
  const left = Math.sign(rest.leftUpperLeg.x) || 1;
  const cover = [];                                               // 供隐藏身体三角面时判断是否真的被盖住

  // —— 短袖上衣：薄、贴身、垂顺 ——
  const hemY = rest.hips.y - 0.105 * unit;
  const line = measureNeckline(info, unit);
  const { collarY } = line;
  const shoulderY = Math.min(line.shoulderY, collarY - 0.025 * unit);
  const spineZ = (y) => {
    const chain = ['hips', 'spine', chestName, topName, 'neck'].map((n) => rest[n]);
    for (let i = 0; i + 1 < chain.length; i++) {
      if (y <= chain[i + 1].y && chain[i + 1].y > chain[i].y) return chain[i].z + (chain[i + 1].z - chain[i].z) * clamp01((y - chain[i].y) / (chain[i + 1].y - chain[i].y));
    }
    return rest.neck.z;
  };
  const N = 24;
  const torso = [];
  for (let i = 0; i < N; i++) {
    const y = hemY + (collarY - hemY) * (i / (N - 1));
    torso.push({ y, c: new THREE.Vector3(rest.hips.x, y, spineZ(y)), t: new THREE.Vector3(0, 1, 0), u: new THREE.Vector3(1, 0, 0), w: new THREE.Vector3(0, 0, 1) });
  }
  const shoulderHalf = Math.max(Math.abs(rest.leftUpperArm.x - rest.hips.x), Math.min(line.shoulderHalf, 0.125 * unit));
  const hipHalf = Math.abs(rest.leftUpperLeg.x - rest.hips.x) + 0.070 * unit;
  const angle = (s) => ((s + 0.5) / SECTORS) * Math.PI * 2;
  let tr = measureTube(info, ['hips', 'spine', 'chest', 'upperChest', 'leftUpperLeg', 'rightUpperLeg'], torso, 0.03 * unit);
  tr = relax(tr, () => 0.062 * unit, () => 0.15 * unit);
  const chestRing = torso.findIndex((f) => f.y >= shoulderY - 0.12 * unit);
  const slim = (f, s) => {
    // 量到的可能是蓬蓬的原衣服，按肩宽 / 胯宽收成正常身形
    const down = smooth(torso[chestRing].y, rest.hips.y, torso[f].y);
    const a = angle(s);
    const wide = shoulderHalf * 0.93 * (1 - down) + hipHalf * down;
    const deep = (Math.sin(a) * front > 0 ? 0.100 : 0.082) * unit;
    return 1 / Math.hypot(Math.cos(a) / wide, Math.sin(a) / deep);
  };
  tr = tr.map((ring, f) => ring.map((r, s) => Math.min(r, slim(f, s))));
  const chestLine = tr[chestRing].slice();
  tr = tr.map((ring, f) => ring.map((r, s) => {
    const a = angle(s);
    const y = torso[f].y;
    if (f > chestRing) {
      const k = smooth(shoulderY - 0.02 * unit, collarY, y);
      const wide = 1 / Math.hypot(Math.cos(a) / shoulderHalf, Math.sin(a) / (0.074 * unit));
      return Math.max(r, wide) * (1 - k) + 0.050 * unit * k + 0.006 * unit;
    }
    const hang = smooth(torso[chestRing].y, hemY, y);
    const wave = Math.sin(a * 6) * 0.004 * unit * hang;         // 下摆几道浅褶，薄布才有的垂感
    return Math.max(r + 0.007 * unit, chestLine[s] * 0.90, hang * slim(f, s) * 0.98) + 0.012 * unit * hang + wave;
  }));
  const chain = [['hips', rest.hips.y], ['spine', rest.spine.y], [chestName, rest[chestName].y], [topName, rest[topName].y]];
  const torsoWeights = (ring, p) => {
    const y = ring.c.y;
    const w = {};
    if (y < rest.hips.y) {
      const k = 0.62 * smooth(rest.hips.y, hemY, y);
      const side = smooth(-0.06 * unit, 0.06 * unit, (p.x - rest.hips.x) * left);
      w.hips = 1 - k; w.leftUpperLeg = k * side; w.rightUpperLeg = k * (1 - side);
      return w;
    }
    for (let i = chain.length - 1; i >= 0; i--) {
      if (y < chain[i][1]) continue;
      const next = chain[i + 1];
      const k = next && next[1] > chain[i][1] ? smooth(chain[i][1], next[1], y) : 0;
      w[chain[i][0]] = (w[chain[i][0]] || 0) + 1 - k;
      if (next) w[next[0]] = (w[next[0]] || 0) + k;
      break;
    }
    return w;
  };
  const uvV = (len) => len / (0.21 * unit);
  g.tube(torso.map((f, i) => ({ ...f, r: tr[i], color: FABRIC, plain: false, v: uvV(f.y) })), torsoWeights, 4);
  cover.push({ regions: new Set(['hips', 'spine', 'chest', 'upperChest']), frames: torso, r: tr });

  // 细滚边、圆领、小扣子、领口小蝴蝶结
  const band = (i, grow, dy) => ({ ...torso[i], c: torso[i].c.clone().add(new THREE.Vector3(0, dy * unit, 0)), r: tr[i].map((r) => r + grow * unit), color: WHITE, plain: true, v: 0 });
  g.tube([band(0, 0.000, -0.003), band(0, 0.003, 0.001), band(0, 0.002, 0.008)], torsoWeights, 1);
  const col = N - 1;
  g.tube([band(col, -0.004, 0.003), band(col, 0.004, 0.002), band(col, 0.008, -0.007)], () => ({ [topName]: 1 }), 1);
  const frontSector = front > 0 ? Math.floor(SECTORS * 0.25) : Math.floor(SECTORS * 0.75);
  const onFront = (i) => new THREE.Vector3(torso[i].c.x, torso[i].y, torso[i].c.z + front * (tr[i][frontSector] + 0.001 * unit));
  for (const i of [3, 7, 11, 15]) g.blob(onFront(i), new THREE.Vector3(0.007, 0.007, 0.004).multiplyScalar(unit), WHITE, torsoWeights(torso[i], onFront(i)));
  const knot = onFront(col - 1).add(new THREE.Vector3(0, -0.006 * unit, front * 0.006 * unit));
  g.blob(knot, new THREE.Vector3(0.007, 0.007, 0.006).multiplyScalar(unit), ROSE, { [topName]: 1 });
  for (const s of [-1, 1]) g.blob(knot.clone().add(new THREE.Vector3(s * 0.015 * unit, 0, 0)), new THREE.Vector3(0.014, 0.009, 0.005).multiplyScalar(unit), ROSE, { [topName]: 1 }, [0, 0, s * 0.35]);

  // 短裤裆部：两条裤腿之间补满，任何姿势都不露空
  g.blob(new THREE.Vector3(rest.hips.x, rest.hips.y - 0.045 * unit, rest.hips.z), new THREE.Vector3(hipHalf * 0.86, 0.085 * unit, 0.076 * unit), FABRIC, { hips: 1 }, null, new THREE.SphereGeometry(1, 20, 14));

  const limbWeights = (A, B, C, rootBone, frames, rootLen) => (ring) => {
    const soft = 0.045 * unit;
    const k = smooth(frames.joint - soft, frames.joint + soft, ring.s);
    const root = rootLen ? 1 - smooth(0, rootLen, ring.s) : 0;
    const w = { [A]: (1 - k) * (1 - root * 0.6), [B]: k };
    if (rootLen) w[rootBone] = (w[rootBone] || 0) + (1 - k) * root * 0.6;
    const over = C ? smooth(frames.wrist - 0.02 * unit, frames.wrist + 0.02 * unit, ring.s) : 0;
    if (over > 0) { w[B] *= 1 - over; w[C] = over; }
    return w;
  };
  const trim = (end, r, weights) => {
    const cuff = (ds, grow) => ({ ...end, c: end.c.clone().addScaledVector(end.t, ds * unit), r: r.map((q) => q + grow * unit), color: WHITE, plain: true, v: 0 });
    g.tube([cuff(-0.008, 0.002), cuff(-0.001, 0.003), cuff(0.003, 0.000)], weights, 1);
  };
  /** 皮肤管：沿骨链给定半径 */
  const flesh = (pts, count, ref, radiusAt, A, B, C, wrist) => {
    const frames = limbFrames(pts, count, ref);
    frames.wrist = frames.total - wrist;
    const weights = limbWeights(A, B, C, null, frames, 0);
    skin.tube(frames.map((f) => ({ ...f, r: new Array(SECTORS).fill(radiusAt(f.s, frames)), color: WHITE, plain: true, v: 0 })), weights, 1);
  };

  const v = new THREE.Vector3();
  for (const side of ['left', 'right']) {
    // —— 短袖（到上臂七成）——
    const [ua, la, ha] = ['UpperArm', 'LowerArm', 'Hand'].map((n) => rest[side + n]);
    const armIn = ua.clone().sub(la).normalize();
    const sleeveEnd = ua.clone().lerp(la, 0.70);
    const sf = limbFrames([ua.clone().addScaledVector(armIn, 0.030 * unit), sleeveEnd], 9, new THREE.Vector3(0, 1, 0));
    sf.joint = 1e6; // 整段都跟上臂
    let sr = relax(measureTube(info, [`${side}UpperArm`], sf, 0.03 * unit), () => 0.036 * unit, () => 0.043 * unit);
    sr = sr.map((ring, f) => ring.map((q, s) => q + (0.006 + 0.010 * (f / 8) + Math.sin(angle(s) * 4) * 0.002 * (f / 8)) * unit));
    const sw = limbWeights(`${side}UpperArm`, `${side}LowerArm`, null, topName, sf, 0.07 * unit);
    g.tube(sf.map((f, i) => ({ ...f, r: sr[i], color: FABRIC, plain: false, v: uvV(f.s) })), sw, 2);
    trim(sf[8], sr[8], sw);
    {
      cover.push({ all: new Set([`${side}UpperArm`, `${side}LowerArm`]) });
      // 小臂不是和原衣服连成一块，就是被手套挖空：统一按手腕外形补一截，端点对准手掌网格的中心
      const along = ha.clone().sub(la).normalize();
      const mid = new THREE.Vector3();
      const pts = [];
      for (const m of info.meshes) {
        const pos = m.mesh.geometry.attributes.position;
        for (let i = 0; i < pos.count; i++) {
          if (m.region[i] !== `${side}Hand`) continue;
          v.fromBufferAttribute(pos, i);
          const d = v.clone().sub(ha).dot(along);
          if (d < 0.022 * unit) { pts.push(v.clone()); mid.add(v); }
        }
      }
      if (pts.length) mid.multiplyScalar(1 / pts.length); else mid.copy(ha);
      const spread = pts.map((q) => q.sub(mid)).map((q) => q.addScaledVector(along, -q.dot(along)).length()).sort((a, b) => a - b);
      const rw = Math.min(0.026 * unit, Math.max(0.017 * unit, spread.length ? spread[Math.floor(spread.length * 0.6)] : 0));
      const wristEnd = mid.clone().addScaledVector(along, 0.004 * unit);
      const r0 = 0.034 * unit;
      flesh([ua.clone().lerp(la, 0.35), la.clone(), wristEnd], 14, new THREE.Vector3(0, 1, 0),
        (s, f) => { const t = s / f.total; return r0 + (rw - r0) * smooth(0.25, 1.0, t); }, `${side}UpperArm`, `${side}LowerArm`, `${side}Hand`, 0.006 * unit);
    }

    // —— 短裤（到大腿七成）与补出来的小腿 ——
    const [ul, ll, ft] = ['UpperLeg', 'LowerLeg', 'Foot'].map((n) => rest[side + n]);
    const top = ul.clone();
    top.y += 0.045 * unit;
    const zRef = new THREE.Vector3(0, 0, 1);
    const pf = limbFrames([top, ul.clone().lerp(ll, 0.70)], 12, zRef);
    pf.joint = 1e6; // 整段都跟大腿
    let pr = relax(measureTube(info, [`${side}UpperLeg`], pf, 0.03 * unit), () => 0.058 * unit, () => 0.076 * unit);
    const gap = Math.abs(ul.x - rest.hips.x);
    pr = pr.map((ring, f) => ring.map((q, s) => {
      const t = f / 11;
      const a = angle(s);
      const dirX = pf[f].u.x * Math.cos(a) + pf[f].w.x * Math.sin(a);
      const toMid = -dirX * Math.sign(pf[f].c.x - rest.hips.x);
      const r = q + (0.006 + 0.012 * t + Math.sin(a * 5) * 0.003 * t) * unit;
      return toMid > 0.15 ? Math.min(r, gap / toMid + 0.003) : r; // 大腿内侧不越过身体中线，裤腿才不互穿
    }));
    const pw = limbWeights(`${side}UpperLeg`, `${side}LowerLeg`, null, 'hips', pf, 0.09 * unit);
    g.tube(pf.map((f, i) => ({ ...f, r: pr[i], color: FABRIC, plain: false, v: uvV(f.s) })), pw, 2);
    trim(pf[11], pr[11], pw);
    cover.push({ all: new Set([`${side}UpperLeg`, `${side}LowerLeg`, `${side}Foot`]) });

    const kf = limbFrames([ul.clone().lerp(ll, 0.80), ll.clone()], 4, zRef);
    const knee = measureTube(info, [`${side}UpperLeg`, `${side}LowerLeg`], kf, 0.03 * unit).flat().filter((q) => q > 0).sort((a, b) => a - b);
    const rk = Math.min(0.052 * unit, Math.max(0.042 * unit, knee.length ? knee[Math.floor(knee.length * 0.5)] : 0));
    const hiddenR = Math.min(...pr[11]) - 0.004 * unit;             // 裤口里侧，不能顶出布料

    // 脚底高度：连鞋一起量，补出来的脚正好踩在原来的地面上
    let sole = Infinity;
    for (const m of info.meshes) {
      if (m.cloth && !/Shoes/i.test((Array.isArray(m.mesh.material) ? m.mesh.material[0] : m.mesh.material).name)) continue;
      const pos = m.mesh.geometry.attributes.position;
      for (let i = 0; i < pos.count; i++) if (m.cloth || m.region[i] === `${side}Foot`) sole = Math.min(sole, pos.getY(i));
    }
    if (!Number.isFinite(sole)) throw new Error('量不到脚');
    const heel = new THREE.Vector3(ft.x, sole + 0.034 * unit, ft.z);
    const profile = [[0, 1.0], [0.25, 1.03], [0.5, 0.88], [0.78, 0.62], [1, 0.56]];
    flesh([ul.clone().lerp(ll, 0.52), ll.clone(), heel], 24, zRef, (s, f) => {
      if (s < f.joint) return Math.min(hiddenR, rk * (1.16 - 0.16 * (s / f.joint)));
      const t = (s - f.joint) / (f.total - f.joint);
      const i = profile.findIndex((q) => q[0] >= t - 1e-6);
      if (i <= 0) return rk;
      const [t0, a] = profile[i - 1];
      const [t1, b] = profile[i];
      return rk * (a + (b - a) * smooth(t0, t1, t));
    }, `${side}UpperLeg`, `${side}LowerLeg`, `${side}Foot`, Math.max(0.01, ft.y - heel.y));
    const w = { [`${side}Foot`]: 1 };
    const foot = new THREE.Vector3(ft.x, sole + 0.036 * unit, ft.z + front * 0.045 * unit);
    skin.blob(foot, new THREE.Vector3(0.034, 0.026, 0.086).multiplyScalar(unit), WHITE, w, null, new THREE.SphereGeometry(1, 18, 12));

    // —— 夏天的露跟小拖鞋：薄底 + 一条带猫耳的宽带 ——
    shoe.blob(new THREE.Vector3(foot.x, sole + 0.009 * unit, foot.z), new THREE.Vector3(0.046, 0.010, 0.102).multiplyScalar(unit), WHITE, w, null, new THREE.SphereGeometry(1, 18, 10));
    const strap = new THREE.Vector3(foot.x, sole + 0.030 * unit, foot.z + front * 0.045 * unit);
    shoe.blob(strap, new THREE.Vector3(0.043, 0.036, 0.046).multiplyScalar(unit), FABRIC, w, null, new THREE.SphereGeometry(1, 18, 12));
    for (const s of [-1, 1]) {
      shoe.blob(strap.clone().add(new THREE.Vector3(s * 0.020 * unit, 0.036 * unit, 0)), new THREE.Vector3(0.009, 0.013, 0.006).multiplyScalar(unit), FABRIC, w, [0, 0, -s * 0.3], new THREE.ConeGeometry(1, 2, 8));
      shoe.blob(strap.clone().add(new THREE.Vector3(s * 0.013 * unit, 0.018 * unit, front * 0.037 * unit)), new THREE.Vector3(0.004, 0.005, 0.003).multiplyScalar(unit), [0.35, 0.25, 0.42], w);
    }
    info.sole = Math.min(info.sole === undefined ? Infinity : info.sole, sole);
  }

  const bones = names.map((n) => info.raw[n]);
  const inverses = names.map((n) => info.inverse[n]);
  const wear = (builder, material, name) => {
    const mesh = new THREE.SkinnedMesh(builder.build(), material);
    mesh.name = name;
    mesh.frustumCulled = false;
    mesh.castShadow = body.castShadow;
    mesh.receiveShadow = body.receiveShadow;
    mesh.layers.mask = body.layers.mask;
    mesh.position.copy(body.position);
    mesh.quaternion.copy(body.quaternion);
    mesh.scale.copy(body.scale);
    mesh.visible = false;
    mesh.bind(new THREE.Skeleton(bones, inverses), body.bindMatrix);
    return mesh;
  };
  const clothMat = new THREE.MeshToonMaterial({ map: createFabricTexture(), vertexColors: true, side: THREE.DoubleSide });
  clothMat.name = 'NekoPajama_gen';
  const mesh = wear(g, clothMat, 'NekoPajama');
  const skinMesh = wear(skin, sampleSkin(info), 'NekoPajamaSkin');
  const shoeMesh = wear(shoe, clothMat, 'NekoSlippers');
  body.parent.add(mesh, skinMesh, shoeMesh);
  // 脱在床边的那双：同一份几何，不跟骨骼
  const floorShoes = new THREE.Mesh(shoeMesh.geometry, clothMat);
  floorShoes.name = 'NekoSlippersOnFloor';
  floorShoes.userData.offset = new THREE.Vector3(-rest.hips.x, -info.sole, -rest.leftFoot.z);
  floorShoes.userData.flip = front < 0;
  return { mesh, skinMesh, shoeMesh, floorShoes, cover, collarY, unit, hideNeck: info.neckSkinY !== null };
}

/** 去掉确实被睡衣盖住（或已由补出的皮肤代替）的三角面；头发、手、脖子一律保留 */
function coveredIndex(m, { cover, collarY, unit, hideNeck }) {
  const geo = m.mesh.geometry;
  const pos = geo.attributes.position;
  const gone = new Uint8Array(pos.count);
  const v = new THREE.Vector3();
  for (let i = 0; i < pos.count; i++) {
    const region = m.region[i];
    if (region === 'keep') continue;
    if (region === 'hide') { gone[i] = 1; continue; }
    v.fromBufferAttribute(pos, i);
    // 脖子皮肤另有网格时，身体网格上的脖子部分只剩原衣服的领子，一并收起
    if (region === 'neck' && (hideNeck || v.y < collarY - 0.012 * unit)) { gone[i] = 1; continue; }
    for (const c of cover) {
      if (c.all) { if (c.all.has(region)) gone[i] = 1; continue; }
      if (c.regions.has(region) && v.y <= collarY - 0.012 * unit) gone[i] = 1;
    }
  }
  const src = geo.index;
  const keep = [];
  for (let i = 0; i < src.count; i += 3) {
    const a = src.getX(i);
    const b = src.getX(i + 1);
    const c = src.getX(i + 2);
    if (gone[a] + gone[b] + gone[c] < 2) keep.push(a, b, c);
  }
  return new THREE.BufferAttribute(new src.array.constructor(keep), 1);
}

/** 手长在手套 / 衣服网格上的模型：只留手的三角面，没有手则返回 null */
function handIndex(m) {
  const src = m.mesh.geometry.index;
  const hand = (i) => m.region[i] === 'leftHand' || m.region[i] === 'rightHand';
  const keep = [];
  for (let i = 0; i < src.count; i += 3) {
    const t = [src.getX(i), src.getX(i + 1), src.getX(i + 2)];
    if (t.filter(hand).length >= 2) keep.push(...t);
  }
  return keep.length ? new THREE.BufferAttribute(new src.array.constructor(keep), 1) : null;
}

function build(vrm) {
  const info = survey(vrm);
  const toes = vrm.humanoid.getRawBoneNode('leftToes');
  let frontZ = 1;
  if (toes) {
    for (const { mesh } of info.meshes) {
      const i = mesh.skeleton.bones.indexOf(toes);
      if (i >= 0) { frontZ = new THREE.Vector3().setFromMatrixPosition(mesh.skeleton.boneInverses[i].clone().invert()).z - info.rest.leftFoot.z; break; }
    }
  } else {
    frontZ = vrm.meta && String(vrm.meta.metaVersion) === '0' ? -1 : 1;
  }
  info.frontZ = frontZ;
  const garment = buildGarment(info);
  const { mesh, skinMesh, shoeMesh, floorShoes } = garment;
  const swaps = [];
  // 手另有独立网格的模型，裙子可以整层收起；否则袖口和披肩的碎边会从睡衣里露出来
  const materialName = (m) => [].concat(m.mesh.material)[0].name || '';
  const ownHands = info.meshes.some((m) => materialName(m) === 'Body_Hand');
  const bareHands = Boolean([].concat(info.body.material)[0].userData.nekoVertexColor); // 手和身体是一整块，衣服全都能收
  for (const m of info.meshes) {
    const geo = m.mesh.geometry;
    if ((ownHands && materialName(m) === 'Body_Dress') || (bareHands && m.cloth)) {
      swaps.push({ mesh: m.mesh, wasVisible: m.mesh.visible });
      continue;
    }
    if (m.cloth) {
      const hands = handIndex(m);
      if (hands) swaps.push({ handMesh: m.mesh, geo, before: geo.index, after: hands, material: m.mesh.material, skin: skinMesh.material });
      else swaps.push({ mesh: m.mesh, wasVisible: m.mesh.visible });
      continue;
    }
    swaps.push({ geo, before: geo.index, after: coveredIndex(m, garment), groups: geo.groups.map((q) => ({ ...q })) });
  }
  // 龙尾、翅膀、大鲸鱼尾盖不进被子，躺下时收起
  const dragon = [];
  vrm.scene.traverse((o) => {
    if (!o.isMesh) return;
    const mname = ([].concat(o.material)[0] || {}).name || '';
    if (mname === 'Dragon' || /WhaleTail/i.test(mname)) dragon.push(o);
  });
  // 若该模型启用顶点色受光曝光保护（如白龙娘），把睡衣皮肤补件纳入同一动态压光队列，消除手腕明暗接缝
  if (skinMesh && skinMesh.material && skinMesh.material.userData && skinMesh.material.userData.__nekoOrigColor
      && vrm.userData && Array.isArray(vrm.userData.__nekoVCExposedMats)) {
    vrm.userData.__nekoVCExposedMats.push(skinMesh.material);
    vrm.userData.__nekoLastExposure = -1;
  }
  return { vrm, mesh, skinMesh, shoeMesh, floorShoes, swaps, dragon, worn: false };
}

function apply(suit, worn) {
  for (const s of suit.swaps) {
    if (s.mesh) { s.mesh.visible = worn ? false : s.wasVisible; continue; }
    if (s.handMesh) {
      s.geo.setIndex(worn ? s.after : s.before);
      s.handMesh.material = worn ? s.skin : s.material; // 手套换成肤色
      continue;
    }
    const next = worn ? s.after : s.before;
    s.geo.setIndex(next);
    // MToon 描边用两个相同范围的 group，范围要跟着新索引长度走
    s.groups.forEach((q, i) => { s.geo.groups[i].count = worn && q.count === s.before.count ? next.count : q.count; });
  }
  suit.mesh.visible = suit.skinMesh.visible = suit.shoeMesh.visible = worn;
  suit.worn = worn;
}

export function createPajamaController() {
  let suit = null;
  return {
    /** 每帧可重复调用；返回当前是否真的穿着睡衣 */
    setWorn(vrm, worn) {
      if (suit && suit.vrm !== vrm) { // 换模型：旧网格随旧模型一起释放
        if (suit.floorShoes) suit.floorShoes.removeFromParent();
        suit = null;
      }
      if (!vrm || (!worn && !suit)) return false;
      if (!suit) {
        try {
          suit = build(vrm);
        } catch (err) {
          console.warn('[pajama] 生成失败，保持原衣服：', err && err.message);
          suit = { vrm, failed: true };
        }
      }
      if (suit.failed) return false;
      if (suit.worn !== worn) apply(suit, worn);
      return suit.worn;
    },
    /** 上床时把拖鞋脱在 (x, z)；off=false 穿回脚上 */
    setSlippersOff(off, parent, material, x, z) {
      if (!suit || suit.failed) return;
      const show = off && suit.worn;
      suit.shoeMesh.visible = suit.worn && !off;
      for (const o of suit.dragon) o.visible = !show;
      if (!show) { suit.floorShoes.removeFromParent(); return; }
      if (suit.floorShoes.parent === parent) return;
      const { offset, flip } = suit.floorShoes.userData;
      suit.floorShoes.material = material;
      suit.floorShoes.rotation.y = flip ? Math.PI : 0;
      suit.floorShoes.position.set(x + offset.x * (flip ? -1 : 1), offset.y, z + offset.z * (flip ? -1 : 1));
      parent.add(suit.floorShoes);
    },
    /** 释放旧 VRM 关联的睡衣缓存与床边拖鞋，避免切模型时强引用已释放骨架 */
    dispose() {
      if (suit && suit.floorShoes) suit.floorShoes.removeFromParent();
      suit = null;
    }
  };
}
