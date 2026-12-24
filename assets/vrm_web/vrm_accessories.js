import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { VRMUtils } from '@pixiv/three-vrm';
import {
  createGeminiStarClipMesh,
  createGeminiAhogeMesh,
  createGeminiCatTailRig
} from './vrm_fx.js';

const MAX_CUSTOM_GLB_TRIANGLES = 20000;
const MAX_OUTFIT_VRAM_BYTES = 18 * 1024 * 1024;
const UNSAFE_THEME_MATERIAL_RE = /skin|face|mouth|brow|lash|eyeline|eyewhite|highlight|sclera|tongue|teeth/i;
const OUTFIT_BASE_URL = 'neko-live2d://vrmlocal/outfits/';
const OUTFIT_THEME_IDS = new Set(['sakura', 'maid', 'mint', 'aurora', 'pajama']);

const OUTFIT_CHANNEL_MATCHERS = [
  { key: 'shoes_01', re: /Shoes_01_CLOTH/i },
  { key: 'onepiece_01', re: /Onepiece_00_CLOTH_01/i },
  { key: 'onepiece_02', re: /Onepiece_00_CLOTH_02/i },
  { key: 'onepiece_03', re: /Onepiece_00_CLOTH_03/i },
  { key: 'onepiece_04', re: /Onepiece_00_CLOTH_04/i },
  { key: 'tops_01', re: /Tops_01_CLOTH_01/i },
  { key: 'tops_02', re: /Tops_01_CLOTH_02/i },
  { key: 'tops_03', re: /Tops_01_CLOTH_03/i },
  { key: 'tops_04', re: /Tops_01_CLOTH_04/i }
];

function matchOutfitChannel(matName) {
  const s = String(matName || '');
  for (const item of OUTFIT_CHANNEL_MATCHERS) {
    if (item.re.test(s)) return item.key;
  }
  return null;
}

function parseHexColor(hex, fallbackHex) {
  const safe = (typeof hex === 'string' && /^#[0-9a-fA-F]{6}$/.test(hex)) ? hex : fallbackHex;
  return new THREE.Color(safe);
}

function countMeshTriangles(root) {
  let tris = 0;
  root.traverse((obj) => {
    if (obj.isMesh && obj.geometry) {
      const idx = obj.geometry.index;
      const pos = obj.geometry.attributes.position;
      tris += idx ? Math.floor(idx.count / 3) : (pos ? Math.floor(pos.count / 3) : 0);
    }
  });
  return tris;
}

function createAngelHaloMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccAngelHalo';
  const ringMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#F6DB8E'),
    emissive: parseHexColor(primaryHex, '#7A86FA'),
    emissiveIntensity: 0.72,
    roughness: 0.18,
    metalness: 0.55
  });
  const torus = new THREE.Mesh(new THREE.TorusGeometry(0.105, 0.0095, 14, 42), ringMat);
  torus.rotation.x = Math.PI * 0.5;
  group.add(torus);

  const glowMat = new THREE.MeshBasicMaterial({
    color: parseHexColor(accentHex, '#FFF0B8'),
    transparent: true,
    opacity: 0.32,
    depthWrite: false
  });
  const haloGlow = new THREE.Mesh(new THREE.TorusGeometry(0.105, 0.017, 10, 36), glowMat);
  haloGlow.rotation.x = Math.PI * 0.5;
  group.add(haloGlow);

  group.position.set(0.0, 0.255, -0.008);
  group.rotation.x = 0.08;
  return group;
}

function createRibbonBowMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccRibbonBow';
  const mainMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#7A86FA'),
    emissive: parseHexColor(primaryHex, '#7A86FA'),
    emissiveIntensity: 0.16,
    roughness: 0.42,
    metalness: 0.12
  });
  const accentMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#F6DB8E'),
    emissive: parseHexColor(accentHex, '#F6DB8E'),
    emissiveIntensity: 0.25,
    roughness: 0.25,
    metalness: 0.45
  });

  const leftWing = new THREE.Mesh(new THREE.ConeGeometry(0.036, 0.068, 12), mainMat);
  leftWing.rotation.z = -Math.PI * 0.54;
  leftWing.scale.set(1.0, 1.0, 0.42);
  leftWing.position.set(-0.034, 0.004, 0);
  group.add(leftWing);

  const rightWing = new THREE.Mesh(new THREE.ConeGeometry(0.036, 0.068, 12), mainMat);
  rightWing.rotation.z = Math.PI * 0.54;
  rightWing.scale.set(1.0, 1.0, 0.42);
  rightWing.position.set(0.034, 0.004, 0);
  group.add(rightWing);

  const knot = new THREE.Mesh(new THREE.SphereGeometry(0.014, 12, 10), accentMat);
  knot.scale.set(1.1, 0.9, 0.75);
  group.add(knot);

  const tailGeo = new THREE.BoxGeometry(0.016, 0.052, 0.005);
  const leftTail = new THREE.Mesh(tailGeo, mainMat);
  leftTail.position.set(-0.015, -0.028, -0.002);
  leftTail.rotation.z = -0.24;
  group.add(leftTail);

  const rightTail = new THREE.Mesh(tailGeo, mainMat);
  rightTail.position.set(0.015, -0.028, -0.002);
  rightTail.rotation.z = 0.24;
  group.add(rightTail);

  group.position.set(-0.088, 0.148, 0.078);
  group.rotation.set(0.08, -0.26, 0.22);
  return group;
}

function createMiniCrownMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccMiniCrown';
  const goldMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#F6DB8E'),
    emissive: 0x8b671f,
    emissiveIntensity: 0.28,
    roughness: 0.22,
    metalness: 0.74
  });
  const gemMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#7A86FA'),
    emissive: parseHexColor(primaryHex, '#7A86FA'),
    emissiveIntensity: 0.65,
    roughness: 0.15,
    metalness: 0.25
  });

  const band = new THREE.Mesh(new THREE.CylinderGeometry(0.044, 0.038, 0.022, 18, 1, true), goldMat);
  band.material.side = THREE.DoubleSide;
  group.add(band);

  for (let i = 0; i < 5; i++) {
    const a = (i / 5) * Math.PI * 2;
    const spike = new THREE.Mesh(new THREE.ConeGeometry(0.012, 0.032, 6), goldMat);
    spike.position.set(Math.sin(a) * 0.040, 0.022, Math.cos(a) * 0.040);
    group.add(spike);

    const pearl = new THREE.Mesh(new THREE.SphereGeometry(0.0055, 8, 8), gemMat);
    pearl.position.set(Math.sin(a) * 0.040, 0.040, Math.cos(a) * 0.040);
    group.add(pearl);
  }

  group.position.set(0.036, 0.194, 0.020);
  group.rotation.set(0.10, 0.0, -0.18);
  return group;
}

function createCatHeadphonesMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccCatHeadphones';
  const bodyMat = new THREE.MeshStandardMaterial({
    color: 0x26293d,
    roughness: 0.32,
    metalness: 0.42
  });
  const ledMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#7A86FA'),
    emissive: parseHexColor(accentHex, '#78F0FF'),
    emissiveIntensity: 0.85,
    roughness: 0.2,
    metalness: 0.2
  });

  const band = new THREE.Mesh(new THREE.TorusGeometry(0.128, 0.011, 12, 36, Math.PI), bodyMat);
  band.position.set(0, 0.088, -0.004);
  group.add(band);

  for (const side of [-1, 1]) {
    const cup = new THREE.Mesh(new THREE.CylinderGeometry(0.042, 0.042, 0.024, 20), bodyMat);
    cup.rotation.z = Math.PI * 0.5;
    cup.position.set(side * 0.128, 0.082, -0.004);
    group.add(cup);

    const ring = new THREE.Mesh(new THREE.TorusGeometry(0.031, 0.0045, 8, 24), ledMat);
    ring.rotation.y = Math.PI * 0.5;
    ring.position.set(side * 0.141, 0.082, -0.004);
    group.add(ring);

    const ear = new THREE.Mesh(new THREE.ConeGeometry(0.022, 0.040, 4), ledMat);
    ear.position.set(side * 0.074, 0.214, -0.004);
    ear.rotation.z = -side * 0.34;
    group.add(ear);
  }
  return group;
}

function createMaidHeadbandMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccMaidHeadband';
  const bandMat = new THREE.MeshStandardMaterial({
    color: 0x222030,
    roughness: 0.48,
    metalness: 0.14
  });
  const laceMat = new THREE.MeshStandardMaterial({
    color: 0xfffcff,
    emissive: 0xebe6ff,
    emissiveIntensity: 0.14,
    roughness: 0.52,
    metalness: 0.04
  });
  const goldMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#F6DB8E'),
    emissive: 0x7a5c1b,
    emissiveIntensity: 0.25,
    roughness: 0.24,
    metalness: 0.65
  });

  // 贴合发冠的丝绒发箍主体
  const R = 0.126;
  const band = new THREE.Mesh(new THREE.TorusGeometry(R, 0.0095, 10, 36, Math.PI * 0.94), bandMat);
  band.rotation.z = Math.PI * 0.03;
  group.add(band);

  // 顶沿一排洁白波浪蕾丝花边（女仆辨识核心）
  const frillCount = 11;
  for (let i = 0; i < frillCount; i++) {
    const t = i / (frillCount - 1);
    const angle = THREE.MathUtils.lerp(Math.PI * 0.16, Math.PI * 0.84, t);
    const petal = new THREE.Mesh(new THREE.SphereGeometry(0.017, 10, 8), laceMat);
    petal.scale.set(1.05, 1.38, 0.32);
    petal.position.set(Math.cos(angle) * (R + 0.015), Math.sin(angle) * (R + 0.015), 0.004);
    petal.rotation.z = angle - Math.PI * 0.5;
    group.add(petal);
  }

  // 发箍左右两侧黑金小蝴蝶结
  for (const side of [-1, 1]) {
    const bow = new THREE.Group();
    const wingGeo = new THREE.ConeGeometry(0.014, 0.028, 8);
    const wL = new THREE.Mesh(wingGeo, bandMat);
    wL.rotation.z = -Math.PI * 0.52;
    wL.scale.set(1, 1, 0.42);
    wL.position.set(-0.013, 0, 0);
    const wR = new THREE.Mesh(wingGeo, bandMat);
    wR.rotation.z = Math.PI * 0.52;
    wR.scale.set(1, 1, 0.42);
    wR.position.set(0.013, 0, 0);
    const knot = new THREE.Mesh(new THREE.SphereGeometry(0.006, 8, 8), goldMat);
    bow.add(wL, wR, knot);
    bow.position.set(side * (R - 0.002), 0.032, 0.010);
    bow.rotation.set(0.1, side * 0.45, -side * 0.35);
    group.add(bow);
  }

  group.position.set(0, 0.094, 0.018);
  group.rotation.x = 0.24;
  return group;
}

function createSleepMaskBandMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccSleepMask';
  const pillowMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#B49EE8'),
    emissive: parseHexColor(primaryHex, '#B49EE8'),
    emissiveIntensity: 0.12,
    roughness: 0.72,
    metalness: 0.04
  });
  const earInnerMat = new THREE.MeshStandardMaterial({
    color: 0xffd2e6,
    roughness: 0.68,
    metalness: 0.02
  });
  const moonMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#FFF0B8'),
    emissive: parseHexColor(accentHex, '#FFE48A'),
    emissiveIntensity: 0.55,
    roughness: 0.26,
    metalness: 0.28
  });

  // 绕头顶发际线的细柔发带
  const strap = new THREE.Mesh(new THREE.TorusGeometry(0.117, 0.0065, 10, 32, Math.PI * 0.90), pillowMat);
  strap.rotation.z = Math.PI * 0.05;
  strap.position.set(0, 0.088, 0.006);
  strap.rotation.x = 0.28;
  group.add(strap);

  // 额头上方云朵睡眠眼罩本体
  const mask = new THREE.Group();
  const centerBridge = new THREE.Mesh(new THREE.SphereGeometry(0.024, 12, 10), pillowMat);
  centerBridge.scale.set(1.55, 0.85, 0.52);
  mask.add(centerBridge);

  for (const side of [-1, 1]) {
    const lobe = new THREE.Mesh(new THREE.SphereGeometry(0.032, 14, 12), pillowMat);
    lobe.scale.set(1.24, 0.88, 0.52);
    lobe.position.set(side * 0.034, -0.002, -0.004);
    lobe.rotation.y = -side * 0.22;
    mask.add(lobe);

    // 眼罩顶部毛绒小猫耳
    const ear = new THREE.Mesh(new THREE.ConeGeometry(0.017, 0.030, 8), pillowMat);
    ear.scale.set(1.0, 1.0, 0.55);
    ear.position.set(side * 0.036, 0.032, -0.002);
    ear.rotation.z = -side * 0.28;
    mask.add(ear);

    const earIn = new THREE.Mesh(new THREE.ConeGeometry(0.010, 0.019, 8), earInnerMat);
    earIn.scale.set(1.0, 1.0, 0.45);
    earIn.position.set(side * 0.036, 0.030, 0.004);
    earIn.rotation.z = -side * 0.28;
    mask.add(earIn);
  }

  // 眼罩正面暖金弯月与星点刺绣
  const moon = new THREE.Mesh(new THREE.TorusGeometry(0.011, 0.0028, 8, 18, Math.PI * 1.35), moonMat);
  moon.position.set(0.0, 0.001, 0.0145);
  moon.rotation.z = 0.65;
  mask.add(moon);
  for (const sx of [-0.036, 0.036]) {
    const dot = new THREE.Mesh(new THREE.OctahedronGeometry(0.0045, 0), moonMat);
    dot.position.set(sx, 0.002, 0.012);
    mask.add(dot);
  }

  mask.position.set(0, 0.176, 0.104);
  mask.rotation.x = -0.34;
  group.add(mask);
  return group;
}

function createSakuraBowHeadpieceMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccSakuraBow';
  const pinkMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#F29AC0'),
    emissive: 0xf7b2d1,
    emissiveIntensity: 0.18,
    roughness: 0.42,
    metalness: 0.08
  });
  const creamMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#FFF0F6'),
    emissive: 0xffe0ee,
    emissiveIntensity: 0.16,
    roughness: 0.36,
    metalness: 0.10
  });
  const pearlMat = new THREE.MeshStandardMaterial({
    color: 0xfff8e6,
    emissive: 0xffe4a8,
    emissiveIntensity: 0.32,
    roughness: 0.18,
    metalness: 0.35
  });

  // 双层大蝴蝶结
  for (const side of [-1, 1]) {
    const outerWing = new THREE.Mesh(new THREE.ConeGeometry(0.042, 0.078, 12), pinkMat);
    outerWing.rotation.z = side * Math.PI * 0.54;
    outerWing.scale.set(1.0, 1.0, 0.38);
    outerWing.position.set(side * 0.038, 0.005, 0);
    group.add(outerWing);

    const innerWing = new THREE.Mesh(new THREE.ConeGeometry(0.028, 0.056, 10), creamMat);
    innerWing.rotation.z = side * Math.PI * 0.50;
    innerWing.scale.set(1.0, 1.0, 0.36);
    innerWing.position.set(side * 0.030, 0.004, 0.008);
    group.add(innerWing);

    const tail = new THREE.Mesh(new THREE.BoxGeometry(0.017, 0.062, 0.005), pinkMat);
    tail.position.set(side * 0.018, -0.034, -0.002);
    tail.rotation.z = side * 0.28;
    group.add(tail);
  }
  const knot = new THREE.Mesh(new THREE.SphereGeometry(0.014, 12, 10), pearlMat);
  knot.position.set(0, 0.003, 0.008);
  group.add(knot);

  group.position.set(-0.086, 0.164, 0.072);
  group.rotation.set(0.10, -0.34, 0.30);
  return group;
}

function createMintLeafHeadpieceMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccMintLeaf';
  const bandMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#4C8C74'),
    roughness: 0.52,
    metalness: 0.08
  });
  const leafMat = new THREE.MeshStandardMaterial({
    color: 0x6ec99f,
    emissive: 0x2f6b50,
    emissiveIntensity: 0.18,
    roughness: 0.42,
    metalness: 0.06
  });
  const flowerMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#F4FFF8'),
    emissive: 0xdfffea,
    emissiveIntensity: 0.22,
    roughness: 0.35,
    metalness: 0.05
  });
  const coreMat = new THREE.MeshStandardMaterial({
    color: 0xffe084,
    emissive: 0xf0be4a,
    emissiveIntensity: 0.35,
    roughness: 0.28,
    metalness: 0.2
  });

  // 细巧抹茶发箍
  const band = new THREE.Mesh(new THREE.TorusGeometry(0.124, 0.0068, 10, 32, Math.PI * 0.92), bandMat);
  band.rotation.z = Math.PI * 0.04;
  band.position.set(0, 0.096, 0.014);
  band.rotation.x = 0.24;
  group.add(band);

  // 右上方森女双叶 + 五瓣小白花
  const cluster = new THREE.Group();
  for (const [rx, ry, rz, px, py] of [
    [0.15, 0.25, -0.52, 0.022, 0.016],
    [-0.10, -0.20, 0.42, -0.018, 0.014]
  ]) {
    const leaf = new THREE.Mesh(new THREE.SphereGeometry(0.020, 10, 8), leafMat);
    leaf.scale.set(0.62, 1.55, 0.22);
    leaf.position.set(px, py, -0.004);
    leaf.rotation.set(rx, ry, rz);
    cluster.add(leaf);
  }
  for (let i = 0; i < 5; i++) {
    const a = (i / 5) * Math.PI * 2;
    const p = new THREE.Mesh(new THREE.SphereGeometry(0.011, 8, 8), flowerMat);
    p.scale.set(1.0, 1.0, 0.45);
    p.position.set(Math.cos(a) * 0.014, Math.sin(a) * 0.014, 0.004);
    cluster.add(p);
  }
  const core = new THREE.Mesh(new THREE.SphereGeometry(0.0075, 8, 8), coreMat);
  core.position.set(0, 0, 0.008);
  cluster.add(core);

  cluster.position.set(0.084, 0.184, 0.062);
  cluster.rotation.set(-0.18, 0.36, -0.24);
  group.add(cluster);
  return group;
}

function createAuroraWinterHeadpieceMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccAuroraMiniHat';
  const velvetMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#A82A43'),
    emissive: 0x450d18,
    emissiveIntensity: 0.18,
    roughness: 0.55,
    metalness: 0.10
  });
  const goldMat = new THREE.MeshStandardMaterial({
    color: 0xf7d88b,
    emissive: 0x87621e,
    emissiveIntensity: 0.28,
    roughness: 0.24,
    metalness: 0.68
  });
  const pomMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#FFF7F2'),
    emissive: 0xffeef0,
    emissiveIntensity: 0.18,
    roughness: 0.78,
    metalness: 0.02
  });

  // 复古冬日酒红迷你小礼帽
  const brim = new THREE.Mesh(new THREE.CylinderGeometry(0.066, 0.070, 0.008, 22), velvetMat);
  group.add(brim);

  const crown = new THREE.Mesh(new THREE.CylinderGeometry(0.044, 0.050, 0.048, 22), velvetMat);
  crown.position.set(0, 0.028, 0);
  group.add(crown);

  const ribbon = new THREE.Mesh(new THREE.CylinderGeometry(0.0512, 0.0518, 0.011, 22), goldMat);
  ribbon.position.set(0, 0.012, 0);
  group.add(ribbon);

  // 侧边雪白毛绒小球 + 金色星饰
  const pom = new THREE.Mesh(new THREE.SphereGeometry(0.017, 12, 10), pomMat);
  pom.position.set(0.046, 0.016, 0.024);
  group.add(pom);

  const star = new THREE.Mesh(new THREE.OctahedronGeometry(0.009, 0), goldMat);
  star.position.set(0.032, 0.024, 0.042);
  group.add(star);

  group.position.set(0.054, 0.182, 0.024);
  group.rotation.set(0.12, 0.16, -0.32);
  return group;
}

function createRoundGlassesMesh(primaryHex, accentHex, eyeSpan) {
  const group = new THREE.Group();
  group.name = 'AccRoundGlasses';
  const halfSpan = Math.max(0.026, Math.min(0.045, eyeSpan * 0.5));
  const lensR = halfSpan * 0.72;
  const frameMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#F6DB8E'),
    emissive: 0x6f5520,
    emissiveIntensity: 0.2,
    roughness: 0.22,
    metalness: 0.78
  });
  const glassMat = new THREE.MeshPhysicalMaterial({
    color: parseHexColor(primaryHex, '#D8E4FF'),
    transparent: true,
    opacity: 0.18,
    roughness: 0.05,
    metalness: 0.1,
    depthWrite: false
  });

  for (const side of [-1, 1]) {
    const rim = new THREE.Mesh(new THREE.TorusGeometry(lensR, 0.0036, 12, 32), frameMat);
    rim.position.set(side * halfSpan, 0, 0);
    group.add(rim);

    const lens = new THREE.Mesh(new THREE.CircleGeometry(lensR * 0.96, 24), glassMat);
    lens.position.set(side * halfSpan, 0, -0.0005);
    group.add(lens);

    const temple = new THREE.Mesh(new THREE.CylinderGeometry(0.0024, 0.0024, 0.115, 8), frameMat);
    temple.rotation.x = Math.PI * 0.5;
    temple.position.set(side * (halfSpan + lensR * 0.98), 0.004, -0.056);
    group.add(temple);
  }

  const bridgeW = Math.max(0.008, (halfSpan - lensR) * 2.0 + 0.004);
  const bridge = new THREE.Mesh(new THREE.CylinderGeometry(0.0028, 0.0028, bridgeW, 8), frameMat);
  bridge.rotation.z = Math.PI * 0.5;
  bridge.position.set(0, 0.003, 0);
  group.add(bridge);
  return group;
}

function createCyberVisorMesh(primaryHex, accentHex, eyeSpan) {
  const group = new THREE.Group();
  group.name = 'AccCyberVisor';
  const width = Math.max(0.115, Math.min(0.165, eyeSpan * 2.25));
  const shieldMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#7A86FA'),
    emissive: parseHexColor(accentHex, '#78F0FF'),
    emissiveIntensity: 0.55,
    transparent: true,
    opacity: 0.48,
    roughness: 0.12,
    metalness: 0.35,
    side: THREE.DoubleSide,
    depthWrite: false
  });
  const frameMat = new THREE.MeshStandardMaterial({
    color: 0x20253a,
    emissive: parseHexColor(accentHex, '#78F0FF'),
    emissiveIntensity: 0.25,
    roughness: 0.3,
    metalness: 0.65
  });

  const visor = new THREE.Mesh(
    new THREE.CylinderGeometry(width * 0.58, width * 0.58, 0.042, 28, 1, true, -0.95, 1.9),
    shieldMat
  );
  visor.position.set(0, 0.002, -width * 0.44);
  group.add(visor);

  const topBar = new THREE.Mesh(new THREE.BoxGeometry(width * 0.96, 0.008, 0.014), frameMat);
  topBar.position.set(0, 0.023, 0.012);
  group.add(topBar);
  return group;
}

function createBellCollarMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccBellCollar';
  const strapMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#7A86FA'),
    roughness: 0.45,
    metalness: 0.15
  });
  const bellMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#F6DB8E'),
    emissive: 0x8f6b1b,
    emissiveIntensity: 0.32,
    roughness: 0.2,
    metalness: 0.78
  });

  const collar = new THREE.Mesh(new THREE.TorusGeometry(0.056, 0.0075, 10, 28), strapMat);
  collar.rotation.x = Math.PI * 0.5;
  group.add(collar);

  const bell = new THREE.Mesh(new THREE.SphereGeometry(0.014, 14, 12), bellMat);
  bell.position.set(0, -0.014, 0.060);
  group.add(bell);
  return group;
}

function createStarBowtieMesh(primaryHex, accentHex) {
  const group = new THREE.Group();
  group.name = 'AccStarBowtie';
  const mat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#7A86FA'),
    emissive: parseHexColor(primaryHex, '#7A86FA'),
    emissiveIntensity: 0.22,
    roughness: 0.35,
    metalness: 0.18
  });
  const gemMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(accentHex, '#F6DB8E'),
    emissive: parseHexColor(accentHex, '#F6DB8E'),
    emissiveIntensity: 0.55,
    roughness: 0.2,
    metalness: 0.55
  });

  const left = new THREE.Mesh(new THREE.ConeGeometry(0.026, 0.050, 8), mat);
  left.rotation.z = -Math.PI * 0.5;
  left.scale.set(1.0, 1.0, 0.42);
  left.position.set(-0.025, 0, 0);
  group.add(left);

  const right = new THREE.Mesh(new THREE.ConeGeometry(0.026, 0.050, 8), mat);
  right.rotation.z = Math.PI * 0.5;
  right.scale.set(1.0, 1.0, 0.42);
  right.position.set(0.025, 0, 0);
  group.add(right);

  const gem = new THREE.Mesh(new THREE.OctahedronGeometry(0.011, 0), gemMat);
  gem.position.set(0, 0, 0.008);
  group.add(gem);
  return group;
}

function createStarWingsRig(primaryHex, accentHex) {
  const root = new THREE.Group();
  root.name = 'AccStarWingsRoot';
  root.position.set(0, 0.20, -0.105);

  const wingMat = new THREE.MeshStandardMaterial({
    color: parseHexColor(primaryHex, '#9676FF'),
    emissive: parseHexColor(accentHex, '#78F0FF'),
    emissiveIntensity: 0.52,
    transparent: true,
    opacity: 0.68,
    roughness: 0.2,
    metalness: 0.25,
    side: THREE.DoubleSide,
    depthWrite: false
  });

  const shape = new THREE.Shape();
  shape.moveTo(0, 0);
  shape.bezierCurveTo(0.09, 0.14, 0.24, 0.16, 0.26, 0.04);
  shape.bezierCurveTo(0.22, -0.03, 0.16, -0.02, 0.18, -0.10);
  shape.bezierCurveTo(0.11, -0.12, 0.05, -0.06, 0, -0.04);
  shape.closePath();

  const geo = new THREE.ShapeGeometry(shape, 12);
  const leftPivot = new THREE.Group();
  leftPivot.position.set(-0.04, 0, 0);
  const leftWing = new THREE.Mesh(geo, wingMat);
  leftWing.scale.x = -1;
  leftWing.rotation.y = 0.28;
  leftPivot.add(leftWing);
  root.add(leftPivot);

  const rightPivot = new THREE.Group();
  rightPivot.position.set(0.04, 0, 0);
  const rightWing = new THREE.Mesh(geo, wingMat);
  rightWing.rotation.y = -0.28;
  rightPivot.add(rightWing);
  root.add(rightPivot);

  return { root, leftPivot, rightPivot };
}

export function createAccessoryRegistry({ getMaxAniso, onStatus }) {
  // 独立纯 GLB 加载器：严禁注册 VRMLoaderPlugin / VRMAnimationLoaderPlugin，防误解析外置配饰
  const glbLoader = new GLTFLoader();
  glbLoader.crossOrigin = 'anonymous';
  const outfitTexLoader = new THREE.TextureLoader();
  outfitTexLoader.setCrossOrigin('anonymous');

  let currentVrm = null;
  let currentChibiHead = false;
  let currentModelHeight = 1.55;
  let modelFeatures = {
    hasBuiltinCatEars: false,
    hasBuiltinAhoge: false,
    hasBuiltinTail: false,
    outfitChannelCount: 0,
    supportsNineChannelOutfit: true,
    suppressDefaultHeadAccessory: false
  };
  let glbLoadGen = 0;
  let outfitLoadGen = 0;
  let activeOutfitThemeId = 'original';
  const activeOutfitTextures = new Map(); // channelKey -> THREE.Texture (单槽低显存，切主题/detach 前先还原再 dispose)

  let wardrobeState = {
    slots: { head: 'star_clip', hips: 'cat_tail' },
    colorTheme: {
      id: 'original',
      rimHex: '#B8C8FF',
      shadeHex: '#D8CEF2',
      primaryHex: '#7A86FA',
      accentHex: '#F6DB8E'
    },
    customGLB: null
  };

  // 已挂载节点统一登记表（detach / 切模 / dispose 全走这里，零显存泄漏）
  const activeSlotRoots = new Map(); // slot -> THREE.Group
  let customGLBRoot = null;
  let customGLBURL = null;

  // 供姿态动画驱动的动态引用
  const animRefs = {
    starClipMesh: null,
    ahogeMesh: null,
    catTailRig: null,
    haloMesh: null,
    wingsRig: null
  };

  function isVRM0(vrm) {
    return Boolean(vrm && vrm.meta && String(vrm.meta.metaVersion) === '0');
  }

  function resolveEyeMetrics(vrm, rawHead) {
    // 尝试基于 leftEye / rightEye 真实骨骼中点定位眼镜，无眼骨时回退标准人脸偏移
    const leftEye = vrm.humanoid ? vrm.humanoid.getRawBoneNode('leftEye') : null;
    const rightEye = vrm.humanoid ? vrm.humanoid.getRawBoneNode('rightEye') : null;
    const zSign = isVRM0(vrm) ? -1.0 : 1.0;
    if (leftEye && rightEye && rawHead) {
      rawHead.updateMatrixWorld(true);
      const lPos = new THREE.Vector3();
      const rPos = new THREE.Vector3();
      leftEye.getWorldPosition(lPos);
      rightEye.getWorldPosition(rPos);
      rawHead.worldToLocal(lPos);
      rawHead.worldToLocal(rPos);
      const mid = lPos.clone().add(rPos).multiplyScalar(0.5);
      const span = Math.max(0.058, Math.min(0.098, lPos.distanceTo(rPos)));
      // 眼骨位于眼球中心，需沿面部正方向前移 0.068m 越过睫毛与鼻梁皮肤防遮挡
      mid.z += 0.068 * zSign;
      return { center: mid, span };
    }
    return {
      center: new THREE.Vector3(0, 0.088, 0.132 * zSign),
      span: 0.072
    };
  }

  function createSlotPivot(slot, vrm, rawBone) {
    const pivot = new THREE.Group();
    pivot.name = `WardrobeSlot_${slot}`;
    // WHY-NOT: VRMUtils.rotateVRM0 只旋转 vrm.scene.rotation.y = Math.PI，不旋转内部骨骼局部坐标；
    // VRM 0.x 挂点必须补 rotation.y = Math.PI，否则发夹/眼镜会插进后脑勺、猫尾会从腹部伸出。
    if (isVRM0(vrm)) {
      pivot.rotation.y = Math.PI;
    }
    if (slot === 'hips') {
      const s = Math.max(0.72, Math.min(1.08, currentModelHeight / 1.59));
      pivot.scale.setScalar(s);
    } else if (slot === 'neck') {
      // 开启 1.55x Q 版大头模式时，颈胸挂件略向下前避让下巴防止穿模
      const yOffset = currentChibiHead ? -0.026 : 0.012;
      const zOffset = currentChibiHead ? 0.032 : 0.016;
      pivot.position.set(0, yOffset, zOffset);
    }
    rawBone.add(pivot);
    return pivot;
  }

  function resolveHostBone(vrm, slot) {
    if (!vrm || !vrm.humanoid) return null;
    switch (slot) {
      case 'head':
      case 'glasses':
        return vrm.humanoid.getRawBoneNode('head');
      case 'neck':
        return vrm.humanoid.getRawBoneNode('neck') || vrm.humanoid.getRawBoneNode('upperChest') || vrm.humanoid.getRawBoneNode('chest');
      case 'hips':
        return vrm.humanoid.getRawBoneNode('hips');
      default:
        return vrm.humanoid.getRawBoneNode('head');
    }
  }

  function disposeNode(node) {
    if (!node) return;
    if (node.parent) node.parent.remove(node);
    try { VRMUtils.deepDispose(node); } catch (_) {}
  }

  function clearProceduralSlots() {
    for (const [, node] of activeSlotRoots.entries()) {
      disposeNode(node);
    }
    activeSlotRoots.clear();
    animRefs.starClipMesh = null;
    animRefs.ahogeMesh = null;
    animRefs.catTailRig = null;
    animRefs.haloMesh = null;
    animRefs.wingsRig = null;
  }

  function clearCustomGLB() {
    ++glbLoadGen;
    if (customGLBRoot) {
      disposeNode(customGLBRoot);
      customGLBRoot = null;
    }
    customGLBURL = null;
  }

  function restoreAndDisposeOutfitTextures(vrm) {
    ++outfitLoadGen;
    // 1. 先将所有受影响的主材质与 isOutline 描边材质还原为原始贴图，防引用已 dispose 纹理黑屏
    if (vrm && vrm.scene) {
      vrm.scene.traverse((obj) => {
        if (!obj.isMesh || !obj.material) return;
        const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
        for (const mat of mats) {
          const orig = mat && mat.userData && mat.userData.__nekoOrigOutfit;
          if (!orig) continue;
          if ('map' in mat) mat.map = orig.map;
          if ('shadeMultiplyTexture' in mat) mat.shadeMultiplyTexture = orig.shadeMap;
          if (orig.shadeColor && mat.shadeColorFactor && mat.shadeColorFactor.isColor) {
            mat.shadeColorFactor.copy(orig.shadeColor);
          }
          mat.needsUpdate = true;
        }
      });
    }
    // 2. 释放单槽换肤纹理显存，零泄漏
    for (const tex of activeOutfitTextures.values()) {
      try { tex.dispose(); } catch (_) {}
    }
    activeOutfitTextures.clear();
    activeOutfitThemeId = 'original';
  }

  function isAttachedAccessoryNode(obj) {
    let cur = obj;
    while (cur) {
      const n = String(cur.name || '');
      if (n.startsWith('WardrobeSlot_') || n === 'CustomGLBAttachment' || n.startsWith('Acc') || n === 'GeminiStarClip' || n === 'GeminiAhoge' || n === 'GeminiCatTailRoot') {
        return true;
      }
      cur = cur.parent;
    }
    return false;
  }

  /**
   * 纯通用运行时模型特征探测（绝不硬编码模型文件名）：
   * - 识别自带猫耳、呆毛、猫尾的成品模型，自动关闭冲突程序化挂件；
   * - 识别标准 9 通道 CLOTH 换肤素体，非 9 通道模型自动关闭 9 通道换肤与全局材质染色。
   */
  function inspectModelFeatures(vrm) {
    const features = {
      hasBuiltinCatEars: false,
      hasBuiltinAhoge: false,
      hasBuiltinTail: false,
      outfitChannelCount: 0,
      supportsNineChannelOutfit: false,
      suppressDefaultHeadAccessory: false,
      tailPalette: null // 模型材质 extras.nekoTail 自带的尾巴 / 呆毛配色
    };
    if (!vrm || !vrm.scene) return features;

    const CAT_EAR_RE = /(cat[_\-\s]?ear|neko[_\-\s]?ear|kemono[_\-\s]?ear|fox[_\-\s]?ear|animal[_\-\s]?ear)/i;
    const AHOGE_RE = /ahoge/i;
    const TAIL_RE = /(^|[_\-\s.])(cat[_\-\s]?tail|neko[_\-\s]?tail|shippo|tail([_\-\s.]?\d+|_end|_root|_base)?)($|[_\-\s.])/i;
    const TAIL_EXCLUDE_RE = /(pony|twin|pig|hair).*tail|detail/i;

    const scanName = (raw) => {
      const s = String(raw || '');
      if (!s) return;
      if (CAT_EAR_RE.test(s)) features.hasBuiltinCatEars = true;
      if (AHOGE_RE.test(s)) features.hasBuiltinAhoge = true;
      if (TAIL_RE.test(s) && !TAIL_EXCLUDE_RE.test(s)) features.hasBuiltinTail = true;
    };

    vrm.scene.traverse((obj) => {
      if (isAttachedAccessoryNode(obj)) return;
      scanName(obj.name);
      if (obj.isMesh && obj.material) {
        const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
        for (const m of mats) {
          if (!m) continue;
          scanName(m.name);
          const pal = m.userData && m.userData.nekoTail;
          if (Array.isArray(pal) && pal.length === 3 && pal.every((c) => /^#[0-9a-f]{6}$/i.test(c))) features.tailPalette = pal;
        }
      }
    });

    const channelMats = collectOutfitChannelMaterials(vrm);
    features.outfitChannelCount = channelMats.size;
    features.supportsNineChannelOutfit = channelMats.size >= 4;
    // 非 9 通道换肤素体且自带猫耳/呆毛/猫尾的成品模型，自动关闭按素体头围标定的冲突默认头饰
    features.suppressDefaultHeadAccessory = !features.supportsNineChannelOutfit
      && (features.hasBuiltinCatEars || features.hasBuiltinAhoge);
    return features;
  }

  function detachAll() {
    restoreAndDisposeOutfitTextures(currentVrm);
    clearProceduralSlots();
    clearCustomGLB();
    currentVrm = null;
    modelFeatures = {
      hasBuiltinCatEars: false,
      hasBuiltinAhoge: false,
      hasBuiltinTail: false,
      outfitChannelCount: 0,
      supportsNineChannelOutfit: true,
      suppressDefaultHeadAccessory: false
    };
  }

  function buildProceduralSlots() {
    clearProceduralSlots();
    if (!currentVrm || !currentVrm.humanoid) return;

    const slots = wardrobeState.slots || {};
    const theme = wardrobeState.colorTheme || {};
    // 原版主题的配件默认是蓝紫；模型自带暖色配色时改用它的尾尖色
    const ownColor = modelFeatures.tailPalette && (!theme.id || theme.id === 'original');
    const primaryHex = ownColor ? modelFeatures.tailPalette[2] : (theme.primaryHex || '#7A86FA');
    const accentHex = theme.accentHex || '#F6DB8E';
    const allowAhoge = !modelFeatures.hasBuiltinAhoge;
    const allowNineChannelHeadTheme = modelFeatures.supportsNineChannelOutfit;

    // 1. head 槽（自带猫耳/呆毛的非 9 通道模型自动跳过冲突默认头饰与发箍）
    if (slots.head) {
      const headConflicts = modelFeatures.suppressDefaultHeadAccessory
        && (slots.head === 'star_clip' || slots.head === 'maid_headband' || slots.head === 'sleep_mask' || slots.head === 'cat_headphones');
      const rawHead = headConflicts ? null : resolveHostBone(currentVrm, 'head');
      if (rawHead) {
        const pivot = createSlotPivot('head', currentVrm, rawHead);
        if (slots.head === 'star_clip') {
          const themeId = (allowNineChannelHeadTheme && theme && theme.id) ? String(theme.id) : 'original';
          // 换装协同：标准 9 通道素体的默认头饰槽随 6 套主题自动切换专属 3D 造型头饰
          if (themeId === 'maid') {
            pivot.add(createMaidHeadbandMesh(primaryHex, accentHex));
          } else if (themeId === 'pajama') {
            pivot.add(createSleepMaskBandMesh(primaryHex, accentHex));
          } else if (themeId === 'sakura') {
            pivot.add(createSakuraBowHeadpieceMesh(primaryHex, accentHex));
          } else if (themeId === 'mint') {
            pivot.add(createMintLeafHeadpieceMesh(primaryHex, accentHex));
          } else if (themeId === 'aurora') {
            pivot.add(createAuroraWinterHeadpieceMesh(primaryHex, accentHex));
          } else {
            const clip = createGeminiStarClipMesh(modelFeatures.tailPalette);
            pivot.add(clip);
            animRefs.starClipMesh = clip;
          }
          if (allowAhoge) {
            const ahoge = createGeminiAhogeMesh(modelFeatures.tailPalette);
            pivot.add(ahoge);
            animRefs.ahogeMesh = ahoge;
          }
        } else if (slots.head === 'maid_headband') {
          pivot.add(createMaidHeadbandMesh(primaryHex, accentHex));
          if (allowAhoge) {
            const ahoge = createGeminiAhogeMesh(modelFeatures.tailPalette);
            pivot.add(ahoge);
            animRefs.ahogeMesh = ahoge;
          }
        } else if (slots.head === 'sleep_mask') {
          pivot.add(createSleepMaskBandMesh(primaryHex, accentHex));
          if (allowAhoge) {
            const ahoge = createGeminiAhogeMesh(modelFeatures.tailPalette);
            pivot.add(ahoge);
            animRefs.ahogeMesh = ahoge;
          }
        } else if (slots.head === 'angel_halo') {
          const halo = createAngelHaloMesh(primaryHex, accentHex);
          pivot.add(halo);
          animRefs.haloMesh = halo;
        } else if (slots.head === 'ribbon_bow') {
          pivot.add(createRibbonBowMesh(primaryHex, accentHex));
        } else if (slots.head === 'mini_crown') {
          pivot.add(createMiniCrownMesh(primaryHex, accentHex));
        } else if (slots.head === 'cat_headphones') {
          pivot.add(createCatHeadphonesMesh(primaryHex, accentHex));
        }
        activeSlotRoots.set('head', pivot);
      }
    }

    // 2. glasses 槽
    if (slots.glasses) {
      const rawHead = resolveHostBone(currentVrm, 'glasses');
      if (rawHead) {
        const metrics = resolveEyeMetrics(currentVrm, rawHead);
        const pivot = createSlotPivot('glasses', currentVrm, rawHead);
        // resolveEyeMetrics 已在 rawHead 原始空间计算好位置，直接挂在 pivot 外层或补偿 z
        pivot.position.copy(metrics.center);
        if (slots.glasses === 'round_glasses') {
          pivot.add(createRoundGlassesMesh(primaryHex, accentHex, metrics.span));
        } else if (slots.glasses === 'cyber_visor') {
          pivot.add(createCyberVisorMesh(primaryHex, accentHex, metrics.span));
        }
        activeSlotRoots.set('glasses', pivot);
      }
    }

    // 3. neck 槽
    if (slots.neck) {
      const rawNeck = resolveHostBone(currentVrm, 'neck');
      if (rawNeck) {
        const pivot = createSlotPivot('neck', currentVrm, rawNeck);
        if (slots.neck === 'bell_collar') {
          pivot.add(createBellCollarMesh(primaryHex, accentHex));
        } else if (slots.neck === 'star_bowtie') {
          const bow = createStarBowtieMesh(primaryHex, accentHex);
          bow.position.set(0, -0.028, 0.056);
          pivot.add(bow);
        }
        activeSlotRoots.set('neck', pivot);
      }
    }

    // 4. hips 槽（模型自带猫尾时自动跳过冲突的程序化猫尾，避免双尾穿模）
    if (slots.hips) {
      const skipTail = slots.hips === 'cat_tail' && modelFeatures.hasBuiltinTail;
      const rawHips = skipTail ? null : resolveHostBone(currentVrm, 'hips');
      if (rawHips) {
        const pivot = createSlotPivot('hips', currentVrm, rawHips);
        if (slots.hips === 'cat_tail') {
          const rig = createGeminiCatTailRig(getMaxAniso ? getMaxAniso() : 4, modelFeatures.tailPalette);
          pivot.add(rig.root);
          animRefs.catTailRig = rig;
        } else if (slots.hips === 'star_wings') {
          const rig = createStarWingsRig(primaryHex, accentHex);
          pivot.add(rig.root);
          animRefs.wingsRig = rig;
        }
        activeSlotRoots.set('hips', pivot);
      }
    }
  }

  function collectOutfitChannelMaterials(vrm) {
    const byChannel = new Map();
    if (!vrm || !vrm.scene) return byChannel;
    vrm.scene.traverse((obj) => {
      if (!obj.isMesh || !obj.material) return;
      if (obj.name && (obj.name.startsWith('Acc') || obj.name.startsWith('Gemini'))) return;
      const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
      for (const mat of mats) {
        if (!mat) continue;
        // 同步捕获主材质与对应的 isOutline 描边材质（二者均携带同系列 *_CLOTH_* 名称）
        const ch = matchOutfitChannel(mat.name || obj.name);
        if (!ch) continue;
        if (!mat.userData) mat.userData = {};
        if (!mat.userData.__nekoOrigOutfit) {
          mat.userData.__nekoOrigOutfit = {
            map: mat.map || null,
            shadeMap: ('shadeMultiplyTexture' in mat) ? (mat.shadeMultiplyTexture || null) : null,
            shadeColor: (mat.shadeColorFactor && mat.shadeColorFactor.isColor) ? mat.shadeColorFactor.clone() : null
          };
        }
        if (!byChannel.has(ch)) byChannel.set(ch, []);
        const list = byChannel.get(ch);
        if (!list.includes(mat)) list.push(mat);
      }
    });
    return byChannel;
  }

  async function applyOutfitTexturePack(vrm, theme) {
    const themeId = (theme && theme.id) ? String(theme.id) : 'original';
    if (!vrm || !vrm.scene) return;

    // 切回原版或非 8 通道主题时，先恢复原图并彻底释放换肤纹理
    if (themeId === 'original' || !OUTFIT_THEME_IDS.has(themeId)) {
      restoreAndDisposeOutfitTextures(vrm);
      return;
    }

    // 第三方非标准 VRM（无标准 CLOTH 通道）：自动安全降级，仅走原有 rim/shade 染色
    const channelMats = collectOutfitChannelMaterials(vrm);
    if (channelMats.size === 0) {
      restoreAndDisposeOutfitTextures(vrm);
      return;
    }

    // 若已是当前生效主题且贴图在槽，直接复写一次即可免重复 IO
    if (activeOutfitThemeId === themeId && activeOutfitTextures.size > 0) {
      const shadeTarget = parseHexColor(theme && theme.shadeHex, '#D8CEF2');
      for (const [ch, mats] of channelMats.entries()) {
        const tex = activeOutfitTextures.get(ch);
        if (!tex) continue;
        for (const mat of mats) {
          if ('map' in mat) mat.map = tex;
          if ('shadeMultiplyTexture' in mat && mat.userData.__nekoOrigOutfit && mat.userData.__nekoOrigOutfit.shadeMap) {
            mat.shadeMultiplyTexture = tex;
          }
          if (mat.shadeColorFactor && mat.shadeColorFactor.isColor && mat.userData.__nekoOrigOutfit && mat.userData.__nekoOrigOutfit.shadeColor) {
            mat.shadeColorFactor.copy(mat.userData.__nekoOrigOutfit.shadeColor).lerp(shadeTarget, 0.35);
          }
          mat.needsUpdate = true;
        }
      }
      return;
    }

    // 先还原并彻底释放旧单槽纹理再自增代次加载新主题（消除双槽峰值，且避免 restore 内部 ++outfitLoadGen 误伤 myGen）
    restoreAndDisposeOutfitTextures(vrm);
    const myGen = ++outfitLoadGen;
    const hostVrm = vrm;
    const maxAniso = getMaxAniso ? getMaxAniso() : 4;
    const loadedMap = new Map();

    const entries = Array.from(channelMats.keys());
    let estimatedVramBytes = 0;
    await Promise.all(entries.map(async (ch) => {
      const url = `${OUTFIT_BASE_URL}${encodeURIComponent(themeId)}/${encodeURIComponent(ch)}.png`;
      try {
        const tex = await outfitTexLoader.loadAsync(url);
        const img = tex.image;
        if (img && img.width && img.height) {
          estimatedVramBytes += Math.round(img.width * img.height * 4 * 1.33);
        }
        tex.colorSpace = THREE.SRGBColorSpace;
        // WHY-NOT: glTF/VRM UV 原点在左上角，TextureLoader 默认 flipY=true 会导致服装贴图上下颠倒错位！
        tex.flipY = false;
        tex.anisotropy = maxAniso;
        tex.needsUpdate = true;
        loadedMap.set(ch, tex);
      } catch (_) {
        // 单个通道缺失时静默保留原图，绝不报错崩渲染
      }
    }));

    // 竞态防线 + 单槽显存预算守卫：过期或超限立即释放并回退原图
    if (myGen !== outfitLoadGen || currentVrm !== hostVrm || estimatedVramBytes > MAX_OUTFIT_VRAM_BYTES) {
      for (const tex of loadedMap.values()) {
        try { tex.dispose(); } catch (_) {}
      }
      return;
    }

    const shadeTarget = parseHexColor(theme && theme.shadeHex, '#D8CEF2');
    for (const [ch, mats] of channelMats.entries()) {
      const tex = loadedMap.get(ch);
      if (!tex) continue;
      activeOutfitTextures.set(ch, tex);
      for (const mat of mats) {
        if ('map' in mat) mat.map = tex;
        if ('shadeMultiplyTexture' in mat && mat.userData.__nekoOrigOutfit && mat.userData.__nekoOrigOutfit.shadeMap) {
          mat.shadeMultiplyTexture = tex;
        }
        if (mat.shadeColorFactor && mat.shadeColorFactor.isColor && mat.userData.__nekoOrigOutfit && mat.userData.__nekoOrigOutfit.shadeColor) {
          mat.shadeColorFactor.copy(mat.userData.__nekoOrigOutfit.shadeColor).lerp(shadeTarget, 0.35);
        }
        mat.needsUpdate = true;
      }
    }
    activeOutfitThemeId = loadedMap.size > 0 ? themeId : 'original';

    if (onStatus) {
      onStatus({ type: 'outfitThemeLoaded', themeId: activeOutfitThemeId, channels: loadedMap.size });
    }
  }

  function applyColorTheme(vrm, theme) {
    if (!vrm || !vrm.scene) return;
    // 非 9 通道标准素体（如自带独立套装/单张 4K 合图的高定模型）自动关闭 9 通道换肤与全局材质染色，避免染脏皮肤或合图阴影
    const effectiveThemeId = modelFeatures.supportsNineChannelOutfit
      ? ((theme && theme.id) ? theme.id : 'original')
      : 'original';
    const rimTarget = parseHexColor(theme && theme.rimHex, '#B8C8FF');
    const shadeTarget = parseHexColor(theme && theme.shadeHex, '#D8CEF2');

    vrm.scene.traverse((obj) => {
      if (!obj.isMesh || !obj.material) return;
      // 跳过已挂载的程序化/外置配饰节点本身
      if (isAttachedAccessoryNode(obj)) return;
      const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
      for (const mat of mats) {
        const nameStr = String(mat.name || obj.name || '');
        // 严格黑名单：严禁修改皮肤、面部、眼白、虹膜高光、眉睫材质，杜绝恐怖染花画风
        if (UNSAFE_THEME_MATERIAL_RE.test(nameStr)) continue;

        if (!mat.userData) mat.userData = {};
        if (!mat.userData.__nekoOrigTheme) {
          mat.userData.__nekoOrigTheme = {
            rim: mat.parametricRimColorFactor && mat.parametricRimColorFactor.isColor ? mat.parametricRimColorFactor.clone() : null,
            rimStrength: typeof mat.parametricRimLiftFactor === 'number' ? mat.parametricRimLiftFactor : null,
            shade: mat.shadeColorFactor && mat.shadeColorFactor.isColor ? mat.shadeColorFactor.clone() : null
          };
        }
        const orig = mat.userData.__nekoOrigTheme;

        if (effectiveThemeId === 'original') {
          if (orig.rim && mat.parametricRimColorFactor) mat.parametricRimColorFactor.copy(orig.rim);
          if (orig.rimStrength !== null && typeof mat.parametricRimLiftFactor === 'number') {
            mat.parametricRimLiftFactor = orig.rimStrength;
          }
          if (orig.shade && mat.shadeColorFactor) mat.shadeColorFactor.copy(orig.shade);
          mat.needsUpdate = true;
          continue;
        }

        if (orig.rim && mat.parametricRimColorFactor) {
          mat.parametricRimColorFactor.copy(orig.rim).lerp(rimTarget, 0.55);
        }
        if (orig.rimStrength !== null && typeof mat.parametricRimLiftFactor === 'number') {
          mat.parametricRimLiftFactor = Math.max(orig.rimStrength, 0.14);
        }
        if (orig.shade && mat.shadeColorFactor) {
          mat.shadeColorFactor.copy(orig.shade).lerp(shadeTarget, 0.28);
        }
        mat.needsUpdate = true;
      }
    });

    if (!modelFeatures.supportsNineChannelOutfit) {
      restoreAndDisposeOutfitTextures(vrm);
      return;
    }

    // 异步按需单槽加载 8+1 通道高清无黑边服装真换肤包（含 MToon Outline 同步替换）
    applyOutfitTexturePack(vrm, theme);
  }

  async function syncCustomGLB() {
    const cfg = wardrobeState.customGLB;
    if (!currentVrm || !cfg || !cfg.url) {
      clearCustomGLB();
      return;
    }

    // 同一 URL 仅更新偏移与槽位，不重复 IO 解码
    if (customGLBRoot && customGLBURL === cfg.url) {
      const targetSlot = cfg.slot || 'head';
      const hostBone = resolveHostBone(currentVrm, targetSlot);
      if (hostBone && customGLBRoot.parent !== hostBone) {
        hostBone.add(customGLBRoot);
      }
      applyCustomGLBTransform(customGLBRoot, cfg);
      return;
    }

    clearCustomGLB();
    const myGen = ++glbLoadGen;
    const hostVrm = currentVrm;

    try {
      const gltf = await glbLoader.loadAsync(cfg.url);
      if (myGen !== glbLoadGen || currentVrm !== hostVrm) {
        try { VRMUtils.deepDispose(gltf.scene); } catch (_) {}
        return;
      }
      const tris = countMeshTriangles(gltf.scene);
      if (tris > MAX_CUSTOM_GLB_TRIANGLES) {
        try { VRMUtils.deepDispose(gltf.scene); } catch (_) {}
        if (onStatus) {
          onStatus({ type: 'accessoryLoadFailed', reason: `外置配饰面数超限（${tris} > ${MAX_CUSTOM_GLB_TRIANGLES}）已拒绝加载` });
        }
        return;
      }

      const hostBone = resolveHostBone(hostVrm, cfg.slot || 'head');
      if (!hostBone) {
        try { VRMUtils.deepDispose(gltf.scene); } catch (_) {}
        return;
      }

      const wrapper = new THREE.Group();
      wrapper.name = 'CustomGLBAttachment';
      if (isVRM0(hostVrm)) {
        wrapper.rotation.y = Math.PI;
      }
      const inner = new THREE.Group();
      inner.add(gltf.scene);
      wrapper.add(inner);
      wrapper.userData.inner = inner;
      applyCustomGLBTransform(wrapper, cfg);

      hostBone.add(wrapper);
      customGLBRoot = wrapper;
      customGLBURL = cfg.url;
      if (onStatus) {
        onStatus({ type: 'accessoryLoaded', url: cfg.url, triangles: tris });
      }
    } catch (err) {
      if (myGen !== glbLoadGen) return;
      if (onStatus) {
        onStatus({ type: 'accessoryLoadFailed', reason: String(err && err.message ? err.message : err) });
      }
    }
  }

  function applyCustomGLBTransform(wrapper, cfg) {
    const inner = wrapper.userData.inner || wrapper;
    const ox = Number.isFinite(cfg.offsetX) ? Math.max(-0.35, Math.min(0.35, cfg.offsetX)) : 0;
    const oy = Number.isFinite(cfg.offsetY) ? Math.max(-0.35, Math.min(0.35, cfg.offsetY)) : 0;
    const oz = Number.isFinite(cfg.offsetZ) ? Math.max(-0.35, Math.min(0.35, cfg.offsetZ)) : 0;
    const rotY = Number.isFinite(cfg.rotationYDeg) ? THREE.MathUtils.degToRad(cfg.rotationYDeg) : 0;
    const sc = Number.isFinite(cfg.scale) ? Math.max(0.2, Math.min(2.5, cfg.scale)) : 1.0;
    inner.position.set(ox, oy, oz);
    inner.rotation.set(0, rotY, 0);
    inner.scale.setScalar(sc);
  }

  function bindToVRM(vrm, modelHeight, chibiHead) {
    detachAll();
    currentVrm = vrm;
    currentModelHeight = Number.isFinite(modelHeight) ? modelHeight : 1.55;
    currentChibiHead = !!chibiHead;
    if (!currentVrm) return;
    modelFeatures = inspectModelFeatures(currentVrm);
    buildProceduralSlots();
    applyColorTheme(currentVrm, wardrobeState.colorTheme);
    syncCustomGLB();
  }

  function setChibiHead(enabled) {
    const next = !!enabled;
    if (next === currentChibiHead) return;
    currentChibiHead = next;
    if (currentVrm) {
      buildProceduralSlots();
    }
  }

  function setLegacyStarClip(enabled) {
    const nextSlots = { ...(wardrobeState.slots || {}) };
    if (enabled) {
      nextSlots.head = nextSlots.head || 'star_clip';
      nextSlots.hips = nextSlots.hips || 'cat_tail';
    } else {
      if (nextSlots.head === 'star_clip') delete nextSlots.head;
      if (nextSlots.hips === 'cat_tail') delete nextSlots.hips;
    }
    wardrobeState.slots = nextSlots;
    if (currentVrm) {
      buildProceduralSlots();
    }
  }

  function setWardrobe(nextState) {
    if (!nextState || typeof nextState !== 'object') return;
    if (nextState.slots && typeof nextState.slots === 'object') {
      wardrobeState.slots = { ...nextState.slots };
    }
    if (nextState.colorTheme && typeof nextState.colorTheme === 'object') {
      wardrobeState.colorTheme = { ...nextState.colorTheme };
    }
    if ('customGLB' in nextState) {
      wardrobeState.customGLB = nextState.customGLB || null;
    }
    if (currentVrm) {
      buildProceduralSlots();
      applyColorTheme(currentVrm, wardrobeState.colorTheme);
      syncCustomGLB();
    }
  }

  function updateAnimations(simTime, state) {
    if (animRefs.haloMesh) {
      animRefs.haloMesh.position.y = 0.255 + Math.sin(simTime * 2.4) * 0.009;
      animRefs.haloMesh.rotation.y = simTime * 0.65;
    }
    if (animRefs.wingsRig) {
      const excited = state.currentMood === 'celebrating' || state.pettingGlow > 0.2;
      const flapSpeed = excited ? 6.8 : 2.1;
      const flapAmp = excited ? 0.24 : 0.09;
      const angle = Math.sin(simTime * flapSpeed) * flapAmp;
      animRefs.wingsRig.leftPivot.rotation.y = -angle;
      animRefs.wingsRig.rightPivot.rotation.y = angle;
    }
  }

  function getDebugInfo() {
    return {
      slots: { ...(wardrobeState.slots || {}) },
      colorTheme: wardrobeState.colorTheme ? wardrobeState.colorTheme.id : 'original',
      activeOutfitThemeId,
      activeOutfitTextureCount: activeOutfitTextures.size,
      activeProceduralCount: activeSlotRoots.size,
      hasCustomGLB: Boolean(customGLBRoot),
      modelFeatures: { ...modelFeatures },
      vrmMetaVersion: currentVrm && currentVrm.meta ? String(currentVrm.meta.metaVersion || '?') : null
    };
  }

  return {
    animRefs,
    bindToVRM,
    detachAll,
    setChibiHead,
    setLegacyStarClip,
    setWardrobe,
    updateAnimations,
    getModelFeatures: () => ({ ...modelFeatures }),
    getDebugInfo
  };
}
