import * as THREE from 'three';
import { createNormalExtrudeOutlineMaterial } from './vrm_fx.js';

/**
 * 构建二次元赛璐璐 Toon 色阶梯度贴图（严格 NearestFilter + 无 mipmap + NoColorSpace，杜绝退化成平滑 Lambert）
 */
export function createToonGradientTexture(steps) {
  const data = new Uint8Array(steps.length * 4);
  for (let i = 0; i < steps.length; i++) {
    const v = steps[i];
    data[i * 4] = v;
    data[i * 4 + 1] = v;
    data[i * 4 + 2] = v;
    data[i * 4 + 3] = 255;
  }
  const tex = new THREE.DataTexture(data, steps.length, 1, THREE.RGBAFormat);
  tex.colorSpace = THREE.NoColorSpace;
  tex.minFilter = THREE.NearestFilter;
  tex.magFilter = THREE.NearestFilter;
  tex.generateMipmaps = false;
  tex.needsUpdate = true;
  return tex;
}

/**
 * 为圆润/平滑家具件添加沿顶点法线外扩的二次元 BackSide 柔描边（复用 vrm_fx.js Shader，告别 scale 放大错位）
 */
export function addSoftAnimeOutline(mesh, scaleRatio = 1.04, colorHex = 0x5d466b, opacity = 0.72) {
  if (!mesh || !mesh.geometry) return null;
  mesh.geometry.computeBoundingSphere();
  const radius = (mesh.geometry.boundingSphere && mesh.geometry.boundingSphere.radius > 0.001)
    ? mesh.geometry.boundingSphere.radius
    : 0.12;
  const thickness = Math.max(0.0022, Math.min(0.0095, radius * Math.max(0.015, scaleRatio - 1.0) * 0.72));
  const outlineMat = createNormalExtrudeOutlineMaterial(colorHex, thickness, opacity);
  const shell = new THREE.Mesh(mesh.geometry, outlineMat);
  shell.userData.isOutlineShell = true;
  shell.userData.shadowRole = 'none';
  shell.castShadow = false;
  shell.receiveShadow = false;
  mesh.add(shell);
  return shell;
}

/**
 * 1. 有机盆栽：温润卷边陶瓷盆 + 弯曲叶柄 + 弧面水滴真叶片（彻底替换绿球多肉）
 */
export function buildOrganicPottedPlant(potMat, leafDarkMat, leafLightMat, soilMat, scale = 1.0) {
  const group = new THREE.Group();
  const potPts = [
    new THREE.Vector2(0.001, 0.0),
    new THREE.Vector2(0.044, 0.0),
    new THREE.Vector2(0.056, 0.075),
    new THREE.Vector2(0.062, 0.088),
    new THREE.Vector2(0.054, 0.092),
    new THREE.Vector2(0.048, 0.080)
  ];
  const potGeo = new THREE.LatheGeometry(potPts, 18);
  const pot = new THREE.Mesh(potGeo, potMat);
  addSoftAnimeOutline(pot, 1.045, 0x624d6c, 0.55);
  group.add(pot);

  const soil = new THREE.Mesh(new THREE.CylinderGeometry(0.050, 0.048, 0.010, 14), soilMat);
  soil.position.y = 0.080;
  group.add(soil);

  // 水滴/心形真叶片（沿中脉略微上翘呈自然弧面）
  const leafShape = new THREE.Shape();
  leafShape.moveTo(0, 0);
  leafShape.bezierCurveTo(0.024, 0.012, 0.032, 0.048, 0, 0.078);
  leafShape.bezierCurveTo(-0.032, 0.048, -0.024, 0.012, 0, 0);
  const leafGeo = new THREE.ShapeGeometry(leafShape, 8);
  const posAttr = leafGeo.attributes.position;
  for (let i = 0; i < posAttr.count; i++) {
    const lx = posAttr.getX(i);
    const ly = posAttr.getY(i);
    const archZ = Math.sin((ly / 0.078) * Math.PI) * 0.012 - Math.abs(lx) * 0.22;
    posAttr.setZ(i, archZ);
  }
  leafGeo.computeVertexNormals();

  const stemCount = 7;
  for (let i = 0; i < stemCount; i++) {
    const a = (i / stemCount) * Math.PI * 2 + (i % 2) * 0.22;
    const spread = 0.042 + (i % 3) * 0.016;
    const h = 0.085 + (i % 3) * 0.026;
    const p0 = new THREE.Vector3(Math.cos(a) * 0.008, 0.082, Math.sin(a) * 0.008);
    const p1 = new THREE.Vector3(Math.cos(a) * spread * 0.55, 0.082 + h * 0.72, Math.sin(a) * spread * 0.55);
    const p2 = new THREE.Vector3(Math.cos(a) * spread, 0.082 + h, Math.sin(a) * spread);
    const curve = new THREE.QuadraticBezierCurve3(p0, p1, p2);
    const stem = new THREE.Mesh(new THREE.TubeGeometry(curve, 8, 0.0032, 6, false), leafDarkMat);
    group.add(stem);

    const leafMat = (i % 2 === 0) ? leafLightMat : leafDarkMat;
    const leaf = new THREE.Mesh(leafGeo, leafMat);
    leaf.position.copy(p2);
    leaf.rotation.set(-0.55 - (i % 2) * 0.22, -a + Math.PI * 0.5, 0.0);
    const ls = 0.85 + (i % 3) * 0.16;
    leaf.scale.set(ls, ls, ls);
    group.add(leaf);
  }

  group.scale.setScalar(scale);
  return group;
}

/**
 * 2. 褶皱垂坠布艺窗帘几何（正弦波褶皱 + 底部自然微散开，告别刚硬半圆管）
 */
export function createPleatedCurtainGeometry(width = 0.42, height = 2.12, folds = 4.5) {
  const geo = new THREE.PlaneGeometry(width, height, 28, 14);
  const pos = geo.attributes.position;
  for (let i = 0; i < pos.count; i++) {
    const x = pos.getX(i);
    const y = pos.getY(i);
    const u = (x + width * 0.5) / width;
    const v = 0.5 - y / height;
    const flare = 1.0 + v * 0.24;
    const wave = Math.sin(u * Math.PI * 2.0 * folds) * (0.022 + v * 0.018);
    const pinch = Math.sin(v * Math.PI) * 0.015;
    pos.setX(i, x * flare);
    pos.setZ(i, wave + pinch);
  }
  geo.computeVertexNormals();
  return geo;
}

/**
 * 3. 柔软褶皱饱满抱枕几何（四角微翘、中部柔和鼓起，取代僵硬纯球体）
 */
export function createPlushPillowGeometry(w = 0.28, h = 0.24, d = 0.11) {
  const geo = new THREE.SphereGeometry(0.5, 24, 18);
  const pos = geo.attributes.position;
  for (let i = 0; i < pos.count; i++) {
    const nx = pos.getX(i) * 2.0;
    const ny = pos.getY(i) * 2.0;
    const nz = pos.getZ(i) * 2.0;
    const sx = Math.sign(nx) * Math.pow(Math.abs(nx), 0.78);
    const sy = Math.sign(ny) * Math.pow(Math.abs(ny), 0.78);
    const cornerBoost = 1.0 + 0.10 * Math.abs(sx * sy);
    const crease = 1.0 - 0.06 * Math.exp(-((sx * sx + sy * sy) * 3.2));
    pos.setXYZ(
      i,
      sx * (w * 0.5) * cornerBoost,
      sy * (h * 0.5) * cornerBoost,
      nz * (d * 0.5) * crease
    );
  }
  geo.computeVertexNormals();
  return geo;
}

/**
 * 手绘风暖樱桃木/日系橡木家具纹理（替代纯色塑料色块，赋予二次元手绘家具温度）
 */
export function createAnimeFurnitureWoodTexture(baseHex = '#dfb994', grainHex = 'rgba(138, 92, 58, 0.14)', highlightHex = 'rgba(255, 246, 232, 0.22)') {
  const c = document.createElement('canvas');
  c.width = 512;
  c.height = 512;
  const ctx = c.getContext('2d');
  if (!ctx) return null;

  ctx.fillStyle = baseHex;
  ctx.fillRect(0, 0, 512, 512);

  // 柔和手绘水彩渐变
  const grad = ctx.createLinearGradient(0, 0, 512, 512);
  grad.addColorStop(0, highlightHex);
  grad.addColorStop(0.55, 'rgba(255,255,255,0)');
  grad.addColorStop(1, 'rgba(122, 78, 56, 0.12)');
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, 512, 512);

  // 细腻流动手绘木纹
  ctx.strokeStyle = grainHex;
  ctx.lineWidth = 2.0;
  for (let i = 0; i < 28; i++) {
    const y = (i + 0.5) * (512 / 28);
    ctx.beginPath();
    ctx.moveTo(0, y);
    ctx.bezierCurveTo(
      170, y + Math.sin(i * 1.1) * 7,
      340, y - Math.cos(i * 0.9) * 6,
      512, y + Math.sin(i * 0.6) * 4
    );
    ctx.stroke();
  }
  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = THREE.RepeatWrapping;
  tex.wrapT = THREE.RepeatWrapping;
  return tex;
}

/**
 * 奶油针织布艺肌理贴图（用于沙发、软凳、抱枕，呈现细腻日系柔织物感）
 */
export function createAnimeFabricTexture(baseHex = '#f7f1ff', weaveHex = 'rgba(166, 146, 212, 0.11)') {
  const c = document.createElement('canvas');
  c.width = 256;
  c.height = 256;
  const ctx = c.getContext('2d');
  if (!ctx) return null;

  ctx.fillStyle = baseHex;
  ctx.fillRect(0, 0, 256, 256);

  ctx.strokeStyle = weaveHex;
  ctx.lineWidth = 1.2;
  for (let i = 0; i < 256; i += 8) {
    ctx.beginPath();
    ctx.moveTo(i, 0); ctx.lineTo(i, 256);
    ctx.moveTo(0, i); ctx.lineTo(256, i);
    ctx.stroke();
  }
  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = THREE.RepeatWrapping;
  tex.wrapT = THREE.RepeatWrapping;
  tex.repeat.set(3, 3);
  return tex;
}

/**
 * 二次元星月软萌大桌垫纹理（铺于书桌中央，打破大块光秃木板单调感）
 */
export function createDeskMatTexture() {
  const c = document.createElement('canvas');
  c.width = 512;
  c.height = 256;
  const ctx = c.getContext('2d');
  if (!ctx) return null;

  const grad = ctx.createLinearGradient(0, 0, 512, 256);
  grad.addColorStop(0, '#f3ebff');
  grad.addColorStop(0.5, '#f9f1fc');
  grad.addColorStop(1, '#fceef5');
  ctx.fillStyle = grad;
  ctx.beginPath();
  ctx.roundRect(6, 6, 500, 244, 24);
  ctx.fill();

  ctx.strokeStyle = '#c8b2f2';
  ctx.lineWidth = 5;
  ctx.beginPath();
  ctx.roundRect(14, 14, 484, 228, 18);
  ctx.stroke();

  ctx.strokeStyle = 'rgba(242, 206, 124, 0.85)';
  ctx.setLineDash([7, 6]);
  ctx.lineWidth = 2.5;
  ctx.beginPath();
  ctx.roundRect(24, 24, 464, 208, 14);
  ctx.stroke();
  ctx.setLineDash([]);

  // 四角点缀小星星与小猫爪印
  ctx.fillStyle = '#e7c47a';
  for (const [sx, sy] of [[44, 44], [468, 44], [44, 212], [468, 212]]) {
    ctx.beginPath();
    ctx.arc(sx, sy, 6, 0, Math.PI * 2);
    ctx.fill();
  }
  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

/**
 * 日系蕾丝花边椭圆茶几桌巾纹理
 */
export function createTeaDoilyTexture() {
  const c = document.createElement('canvas');
  c.width = 512;
  c.height = 256;
  const ctx = c.getContext('2d');
  if (!ctx) return null;

  ctx.clearRect(0, 0, 512, 256);
  // 外圈圆润蕾丝波浪花边
  ctx.fillStyle = 'rgba(255, 251, 255, 0.94)';
  for (let i = 0; i < 36; i++) {
    const a = (i / 36) * Math.PI * 2;
    const x = 256 + Math.cos(a) * 218;
    const y = 128 + Math.sin(a) * 98;
    ctx.beginPath();
    ctx.arc(x, y, 16, 0, Math.PI * 2);
    ctx.fill();
  }
  ctx.beginPath();
  ctx.ellipse(256, 128, 214, 96, 0, 0, Math.PI * 2);
  ctx.fill();

  ctx.strokeStyle = 'rgba(202, 180, 236, 0.62)';
  ctx.lineWidth = 3;
  ctx.setLineDash([6, 6]);
  ctx.beginPath();
  ctx.ellipse(256, 128, 186, 78, 0, 0, Math.PI * 2);
  ctx.stroke();
  ctx.setLineDash([]);

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

export function createRoundedSlabGeometry(width, depth, thickness, radius = 0.04) {
  const hw = width * 0.5;
  const hd = depth * 0.5;
  const r = Math.min(radius, hw * 0.45, hd * 0.45);
  const shape = new THREE.Shape();
  shape.moveTo(-hw + r, -hd);
  shape.lineTo(hw - r, -hd);
  shape.quadraticCurveTo(hw, -hd, hw, -hd + r);
  shape.lineTo(hw, hd - r);
  shape.quadraticCurveTo(hw, hd, hw - r, hd);
  shape.lineTo(-hw + r, hd);
  shape.quadraticCurveTo(-hw, hd, -hw, hd - r);
  shape.lineTo(-hw, -hd + r);
  shape.quadraticCurveTo(-hw, -hd, -hw + r, -hd);

  const geo = new THREE.ExtrudeGeometry(shape, {
    depth: thickness,
    bevelEnabled: true,
    bevelThickness: Math.min(0.012, thickness * 0.3),
    bevelSize: Math.min(0.012, r * 0.35),
    bevelSegments: 2
  });
  geo.rotateX(-Math.PI * 0.5);
  return geo;
}

/**
 * 细腻暖橡木长条地板纹理（高分辨率细密木纹，告别大块马赛克方块感）
 */
export function createWarmWoodFloorTexture() {
  const c = document.createElement('canvas');
  c.width = 1024;
  c.height = 1024;
  const ctx = c.getContext('2d');
  if (!ctx) return null;

  ctx.fillStyle = '#dcb997';
  ctx.fillRect(0, 0, 1024, 1024);

  const rows = 16;
  const plankH = 1024 / rows;
  const tones = ['#e4c5a6', '#dbb795', '#d5af8c', '#e0bfa0', '#cfa884', '#e6c9ac'];

  for (let r = 0; r < rows; r++) {
    const y = r * plankH;
    const offset = (r % 3) * 190 + (r % 2) * 85;
    for (let k = -1; k < 5; k++) {
      const x = k * 340 + (offset % 340);
      const w = 340;
      const tone = tones[(r * 5 + k + 12) % tones.length];
      ctx.fillStyle = tone;
      ctx.fillRect(x, y, w, plankH);

      // 细腻顺木纹丝线
      ctx.strokeStyle = 'rgba(138, 98, 66, 0.085)';
      ctx.lineWidth = 1.1;
      for (let g = 0; g < 6; g++) {
        const gy = y + 6 + g * (plankH / 6.5);
        ctx.beginPath();
        ctx.moveTo(x + 2, gy);
        ctx.bezierCurveTo(
          x + w * 0.33, gy + ((r + g) % 2 ? 1.8 : -1.8),
          x + w * 0.66, gy + ((r + g) % 2 ? -1.4 : 1.4),
          x + w - 2, gy
        );
        ctx.stroke();
      }
      // 柔和细拼接缝
      ctx.strokeStyle = 'rgba(120, 84, 56, 0.16)';
      ctx.lineWidth = 1.4;
      ctx.strokeRect(x, y, w, plankH);
    }
  }

  // 整体柔和暖晕
  const vig = ctx.createRadialGradient(512, 512, 160, 512, 512, 700);
  vig.addColorStop(0, 'rgba(255, 248, 236, 0.08)');
  vig.addColorStop(1, 'rgba(90, 62, 48, 0.14)');
  ctx.fillStyle = vig;
  ctx.fillRect(0, 0, 1024, 1024);

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = THREE.RepeatWrapping;
  tex.wrapT = THREE.RepeatWrapping;
  tex.repeat.set(2.4, 1.8);
  tex.anisotropy = 4;
  return tex;
}

/**
 * 奶油杏紫暗纹壁纸纹理（上半墙）
 */
export function createCreamWallTexture() {
  const c = document.createElement('canvas');
  c.width = 512;
  c.height = 512;
  const ctx = c.getContext('2d');
  if (!ctx) return null;

  const grad = ctx.createLinearGradient(0, 0, 0, 512);
  grad.addColorStop(0, '#f4ecfb');
  grad.addColorStop(0.55, '#f9f3f8');
  grad.addColorStop(1, '#f4ebea');
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, 512, 512);

  // 极柔和的法式淡竖暗纹
  ctx.fillStyle = 'rgba(176, 152, 212, 0.055)';
  for (let x = 0; x < 512; x += 24) {
    ctx.fillRect(x, 0, 8, 512);
  }

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = THREE.RepeatWrapping;
  tex.wrapT = THREE.ClampToEdgeWrapping;
  tex.repeat.set(2.6, 1.0);
  return tex;
}

/**
 * 柔和家具落地假阴影贴片（全房间共享单张 128×128 径向渐变纹理，消除 12 份重复 CanvasTexture 分配）
 */
let sharedContactDecalTex = null;
function getSharedContactDecalTexture() {
  if (sharedContactDecalTex) return sharedContactDecalTex;
  const c = document.createElement('canvas');
  c.width = 128;
  c.height = 128;
  const ctx = c.getContext('2d');
  if (ctx) {
    const g = ctx.createRadialGradient(64, 64, 10, 64, 64, 60);
    g.addColorStop(0, 'rgba(42, 30, 66, 1.0)');
    g.addColorStop(0.6, 'rgba(42, 30, 66, 0.4)');
    g.addColorStop(1, 'rgba(42, 30, 66, 0.0)');
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, 128, 128);
  }
  sharedContactDecalTex = new THREE.CanvasTexture(c);
  return sharedContactDecalTex;
}

export function createContactDecal(rx, rz, opacity = 0.28) {
  const mat = new THREE.MeshBasicMaterial({ map: getSharedContactDecalTexture(), transparent: true, depthWrite: false, opacity });
  const mesh = new THREE.Mesh(new THREE.PlaneGeometry(rx * 2, rz * 2), mat);
  mesh.rotation.x = -Math.PI * 0.5;
  mesh.position.y = 0.005;
  mesh.userData.isContactDecal = true;
  mesh.userData.baseDecalOpacity = opacity;
  return mesh;
}

/**
 * 书桌笔记本低频更新画布纹理
 */
export function createLaptopScreenCanvas() {
  const c = document.createElement('canvas');
  c.width = 256;
  c.height = 160;
  const ctx = c.getContext('2d');
  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  return { canvas: c, ctx, tex };
}

/**
 * 猫爪杯柔和升腾热气纹理
 */
export function createSteamTexture() {
  const c = document.createElement('canvas');
  c.width = 64;
  c.height = 64;
  const ctx = c.getContext('2d');
  if (ctx) {
    const g = ctx.createRadialGradient(32, 32, 4, 32, 32, 28);
    g.addColorStop(0, 'rgba(255, 250, 245, 0.72)');
    g.addColorStop(0.6, 'rgba(255, 250, 245, 0.22)');
    g.addColorStop(1, 'rgba(255, 250, 245, 0)');
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, 64, 64);
  }
  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

/**
 * 窗外雨丝着色器（纯数学驱动，低帧率也平滑自然）
 */
export function createRainShaderMaterial() {
  return new THREE.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    uniforms: {
      uTime: { value: 0 },
      uOpacity: { value: 0 }
    },
    vertexShader: `
      varying vec2 vUv;
      void main() {
        vUv = uv;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
      }
    `,
    fragmentShader: `
      uniform float uTime;
      uniform float uOpacity;
      varying vec2 vUv;
      float hash(vec2 p) {
        return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
      }
      void main() {
        if (uOpacity <= 0.01) discard;
        vec2 uv = vUv;
        uv.x += uv.y * 0.14;
        float col = floor(uv.x * 34.0);
        float speed = 0.65 + hash(vec2(col, 1.3)) * 0.65;
        float y = fract(uv.y * 3.8 + uTime * speed + hash(vec2(col, 4.7)));
        float xInCell = fract(uv.x * 34.0);
        float streak = smoothstep(0.18, 0.0, abs(xInCell - 0.5)) * smoothstep(0.0, 0.12, y) * smoothstep(0.62, 0.12, y);
        float alpha = streak * uOpacity * 0.50;
        if (alpha <= 0.01) discard;
        gl_FragColor = vec4(0.76, 0.87, 1.0, alpha);
      }
    `
  });
}

export function tagInteractive(obj, targetName) {
  obj.traverse((child) => {
    if (child.isMesh) {
      child.userData.interactTarget = targetName;
    }
  });
}
