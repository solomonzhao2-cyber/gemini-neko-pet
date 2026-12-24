import * as THREE from 'three';

// =========================================================================
// 二次元 MToon / PBR 剧场级四点通透布光（主光 + 薰衣草补光 + 蓝紫轮廓背光 + 天地半球光）
// =========================================================================
export function setupAnimeStudioLighting(scene) {
  // 1. 柔和暖蜜桃主光（侧前上方约 26°/28°，立体勾勒脸颊与鼻影，绝不过曝发白）
  const keyLight = new THREE.DirectionalLight(0xfff6ee, 1.02);
  keyLight.position.set(1.15, 1.45, 2.35).normalize();
  scene.add(keyLight);

  // 2. 轻柔冷薰衣草补光（提亮暗部同时保住脸颊层次）
  const fillLight = new THREE.DirectionalLight(0xe4dcff, 0.28);
  fillLight.position.set(-1.65, 1.05, 1.65).normalize();
  scene.add(fillLight);

  // 3. 柔和星蓝紫轮廓背光（勾勒发丝与服饰高光轮廓边）
  const rimLight = new THREE.DirectionalLight(0xb8c8ff, 0.52);
  rimLight.position.set(-1.1, 1.6, -2.2).normalize();
  scene.add(rimLight);

  // 4. 天空/地面双色半球环境光（适度压低防止肤色泛白冲平）
  const hemiLight = new THREE.HemisphereLight(0xf2f5ff, 0xcfc2eb, 0.46);
  scene.add(hemiLight);

  return { keyLight, fillLight, rimLight, hemiLight };
}

function setLightColorSafe(light, hex, fallbackHex) {
  if (!light) return;
  try {
    if (typeof hex === 'string' && /^#[0-9a-fA-F]{6}$/.test(hex)) {
      light.color.set(hex);
      return;
    }
  } catch (_) {}
  light.color.set(fallbackHex);
}

function setDirectionFromSpherical(light, azimuthRad, elevationRad) {
  if (!light) return;
  const cosEl = Math.cos(elevationRad);
  const x = cosEl * Math.sin(azimuthRad);
  const y = Math.sin(elevationRad);
  const z = cosEl * Math.cos(azimuthRad);
  light.position.set(x, y, z).normalize();
}

// 动态应用 3D 影棚四点布光（支持 360° 自由旋转主光 + 相对相机 / 固定世界两种坐标系）
export function applyAnimeStudioLighting(lights, params, cameraYawRad = 0) {
  if (!lights || !params) return;
  const { keyLight, fillLight, rimLight, hemiLight } = lights;
  const yawOffset = params.cameraRelativeLighting === false ? 0 : (Number(cameraYawRad) || 0);

  const keyAzDeg = Number.isFinite(params.keyLightAzimuthDeg) ? params.keyLightAzimuthDeg : 17.0;
  const keyElDeg = Number.isFinite(params.keyLightElevationDeg) ? params.keyLightElevationDeg : 33.0;
  const keyAzRad = THREE.MathUtils.degToRad(keyAzDeg) + yawOffset;
  const keyElRad = THREE.MathUtils.degToRad(Math.max(-15, Math.min(75, keyElDeg)));

  setDirectionFromSpherical(keyLight, keyAzRad, keyElRad);
  setLightColorSafe(keyLight, params.keyLightHex, '#FFFCF6');
  if (Number.isFinite(params.keyLightIntensity)) {
    keyLight.intensity = Math.max(0.4, Math.min(2.2, params.keyLightIntensity));
  }

  // 补光位于主光水平偏左约 62° 柔化暗部；轮廓背光位于相对主光/相机后方勾勒发丝边光
  const fillAzRad = keyAzRad - THREE.MathUtils.degToRad(62);
  const fillElRad = THREE.MathUtils.degToRad(24);
  setDirectionFromSpherical(fillLight, fillAzRad, fillElRad);
  setLightColorSafe(fillLight, params.fillLightHex, '#E2DCFF');
  if (Number.isFinite(params.fillLightIntensity)) {
    fillLight.intensity = Math.max(0.0, Math.min(1.2, params.fillLightIntensity));
  }

  const rimAzRad = keyAzRad + THREE.MathUtils.degToRad(156);
  const rimElRad = THREE.MathUtils.degToRad(32);
  setDirectionFromSpherical(rimLight, rimAzRad, rimElRad);
  setLightColorSafe(rimLight, params.rimLightHex, '#B8C8FF');
  if (Number.isFinite(params.rimLightIntensity)) {
    rimLight.intensity = Math.max(0.0, Math.min(1.8, params.rimLightIntensity));
  }

  if (hemiLight) {
    setLightColorSafe(hemiLight, params.hemiSkyHex, '#F6F8FF');
    try {
      const gHex = (typeof params.hemiGroundHex === 'string' && /^#[0-9a-fA-F]{6}$/.test(params.hemiGroundHex))
        ? params.hemiGroundHex
        : '#D8CEF2';
      hemiLight.groundColor.set(gHex);
    } catch (_) {}
    if (Number.isFinite(params.hemiIntensity)) {
      hemiLight.intensity = Math.max(0.1, Math.min(1.4, params.hemiIntensity));
    }
  }
}

// =========================================================================
// 柔和 3D 脚底接地阴影圆盘（随跳跃高度/拎起悬空自动缩淡，消除 3D 悬浮贴图感）
// =========================================================================
export function createContactShadowDisc() {
  const cv = document.createElement('canvas');
  cv.width = 128;
  cv.height = 128;
  const ctx = cv.getContext('2d');
  const grad = ctx.createRadialGradient(64, 64, 6, 64, 64, 60);
  grad.addColorStop(0.0, 'rgba(18, 16, 42, 0.42)');
  grad.addColorStop(0.45, 'rgba(32, 26, 68, 0.20)');
  grad.addColorStop(0.80, 'rgba(48, 40, 96, 0.05)');
  grad.addColorStop(1.0, 'rgba(0, 0, 0, 0.0)');
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, 128, 128);

  const tex = new THREE.CanvasTexture(cv);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.needsUpdate = true;

  const geo = new THREE.PlaneGeometry(0.68, 0.42);
  const mat = new THREE.MeshBasicMaterial({
    map: tex,
    transparent: true,
    depthWrite: false,
    opacity: 0.85
  });
  const mesh = new THREE.Mesh(geo, mat);
  mesh.name = 'GroundContactShadow';
  mesh.rotation.x = -Math.PI * 0.5;
  mesh.position.set(0, 0.003, 0);
  return mesh;
}

// =========================================================================
// 敲代码态专属 3D 悬浮发光全息星辰键盘（进入 coding 态丝滑浮现，退出自动隐去）
// =========================================================================
function buildHologramKeyboardTexture() {
  const cv = document.createElement('canvas');
  cv.width = 512;
  cv.height = 224;
  const ctx = cv.getContext('2d');
  ctx.clearRect(0, 0, 512, 224);

  // 深邃星夜蓝紫半透明全息底板（在深色/浅色桌面上都清晰锐利不发虚）
  const bg = ctx.createLinearGradient(0, 0, 512, 224);
  bg.addColorStop(0.0, 'rgba(30, 56, 118, 0.78)');
  bg.addColorStop(0.5, 'rgba(64, 48, 138, 0.82)');
  bg.addColorStop(1.0, 'rgba(92, 46, 136, 0.78)');
  ctx.fillStyle = bg;
  ctx.beginPath();
  ctx.roundRect(10, 10, 492, 204, 18);
  ctx.fill();

  // 外发光青紫边框
  ctx.strokeStyle = 'rgba(130, 232, 255, 0.96)';
  ctx.lineWidth = 5;
  ctx.stroke();

  // 精致全息键帽矩阵
  const rows = 4;
  const cols = 12;
  const padX = 28;
  const padY = 28;
  const gap = 8;
  const cellW = (512 - padX * 2 - gap * (cols - 1)) / cols;
  const cellH = (224 - padY * 2 - gap * (rows - 1)) / rows;

  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < cols; c++) {
      if (r === 3 && c >= 4 && c <= 7) {
        if (c > 4) continue;
        const x = padX + c * (cellW + gap);
        const y = padY + r * (cellH + gap);
        ctx.fillStyle = 'rgba(166, 238, 255, 0.85)';
        ctx.fillRect(x, y, cellW * 4 + gap * 3, cellH);
        continue;
      }
      const x = padX + c * (cellW + gap);
      const y = padY + r * (cellH + gap);
      const highlight = ((r + c) % 5 === 0);
      ctx.fillStyle = highlight ? 'rgba(224, 178, 255, 0.88)' : 'rgba(132, 224, 255, 0.68)';
      ctx.fillRect(x, y, cellW, cellH);
    }
  }

  const tex = new THREE.CanvasTexture(cv);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.needsUpdate = true;
  return tex;
}

export function createHologramKeyboard() {
  const group = new THREE.Group();
  group.name = 'CodingHologramKeyboard';
  group.visible = false;

  const keyTex = buildHologramKeyboardTexture();
  // 紧凑贴合十指跨度（0.38 × 0.165）并采用更平缓的 18° 倾角，便于指尖从上方轻敲并避让垂落广袖
  const boardGeo = new THREE.PlaneGeometry(0.38, 0.165);
  const boardMat = new THREE.MeshBasicMaterial({
    map: keyTex,
    transparent: true,
    opacity: 0.0,
    side: THREE.DoubleSide,
    depthWrite: false
  });
  const board = new THREE.Mesh(boardGeo, boardMat);
  board.rotation.x = -Math.PI * 0.40;
  group.add(board);

  // 键盘下方微弱星环光晕（仅光效轻脉动，位移严格保持稳态不抖）
  const ringGeo = new THREE.RingGeometry(0.10, 0.128, 32);
  const ringMat = new THREE.MeshBasicMaterial({
    color: 0x7ae4ff,
    transparent: true,
    opacity: 0.0,
    side: THREE.DoubleSide,
    depthWrite: false
  });
  const ring = new THREE.Mesh(ringGeo, ringMat);
  ring.rotation.x = -Math.PI * 0.40;
  ring.position.set(0, -0.014, 0.01);
  group.add(ring);

  const pos = new THREE.Vector3(0, 0.90, 0.30);
  let placed = false;
  let fitScale = 1.0;

  return {
    group,
    boardMat,
    ring,
    ringMat,
    alpha: 0.0,
    resetAnchor() {
      placed = false;
    },
    getDebugInfo() {
      return { visible: group.visible, alpha: this.alpha, pos: group.position.toArray(), scale: fitScale };
    },
    /** anchor: { x, y, z, scale }，由躯干位置与臂长算出；慢速跟随身体重心，不受敲击影响 */
    update(dtSec, active, simTime, anchor) {
      this.alpha += ((active ? 1.0 : 0.0) - this.alpha) * Math.min(1.0, dtSec * 6.5);
      if (this.alpha < 0.01 && !active) {
        this.alpha = 0.0;
        placed = false;
        group.visible = false;
        return;
      }
      group.visible = true;
      if (active && anchor) {
        fitScale = anchor.scale;
        if (placed) {
          pos.lerp(anchor, Math.min(1.0, dtSec * 4.5));
        } else {
          pos.set(anchor.x, anchor.y, anchor.z);
          placed = true;
        }
        group.position.copy(pos);
      }

      // 退出 coding 时原位淡出缩放，不跳回原点
      const s = (0.84 + 0.16 * this.alpha) * fitScale;
      group.scale.set(s, s, s);
      boardMat.opacity = 0.88 * this.alpha;
      const pulse = 0.5 + 0.5 * Math.sin(simTime * 6.0);
      ringMat.opacity = (0.24 + 0.24 * pulse) * this.alpha;
      const rs = 0.96 + 0.10 * pulse;
      ring.scale.set(rs, rs, 1);
    }
  };
}

// =========================================================================
// 可选 Gemini 专属定制挂件（四角星发饰 + 纤巧呆毛 + 丝绒猫尾，仅用户显式勾选时附加）
// =========================================================================
function buildStarGeometry(outer, inner, depth) {
  const shape = new THREE.Shape();
  shape.moveTo(0, outer);
  shape.quadraticCurveTo(inner * 0.6, inner * 0.6, outer, 0);
  shape.quadraticCurveTo(inner * 0.6, -inner * 0.6, 0, -outer);
  shape.quadraticCurveTo(-inner * 0.6, -inner * 0.6, -outer, 0);
  shape.quadraticCurveTo(-inner * 0.6, inner * 0.6, 0, outer);
  const geo = new THREE.ExtrudeGeometry(shape, {
    depth,
    bevelEnabled: true,
    bevelThickness: depth * 0.35,
    bevelSize: depth * 0.30,
    bevelSegments: 2
  });
  geo.center();
  return geo;
}

export function createGeminiStarClipMesh(palette = null) {
  const group = new THREE.Group();
  group.name = 'GeminiStarClip';

  const goldMat = new THREE.MeshStandardMaterial({
    color: 0xf6db8e,
    emissive: 0x997324,
    emissiveIntensity: 0.32,
    roughness: 0.22,
    metalness: 0.68
  });
  group.add(new THREE.Mesh(buildStarGeometry(0.029, 0.0095, 0.0048), goldMat));

  const gemMat = new THREE.MeshStandardMaterial({
    color: palette ? 0xfff0ec : 0xe2e6ff,
    emissive: palette ? 0xf0707e : 0x9580ff,
    emissiveIntensity: 0.78,
    roughness: 0.14,
    metalness: 0.20
  });
  const innerStar = new THREE.Mesh(buildStarGeometry(0.022, 0.0072, 0.0065), gemMat);
  innerStar.position.z = 0.0014;
  group.add(innerStar);

  const charmStar = new THREE.Mesh(buildStarGeometry(0.0105, 0.0036, 0.0035), gemMat);
  charmStar.position.set(0.004, -0.036, 0.001);
  group.add(charmStar);

  group.position.set(0.084, 0.130, 0.082);
  group.rotation.set(0.0, 0.22, -0.18);
  return group;
}

/** palette：模型自带的 [根部, 中段, 尾尖] 配色，缺省为蓝紫 */
export function createGeminiAhogeMesh(palette = null) {
  const curve = new THREE.CatmullRomCurve3([
    new THREE.Vector3(0.0, 0.0, 0.0),
    new THREE.Vector3(-0.005, 0.026, 0.004),
    new THREE.Vector3(0.010, 0.048, 0.008),
    new THREE.Vector3(0.031, 0.050, 0.006),
    new THREE.Vector3(0.043, 0.035, 0.004)
  ]);
  const tubularSegs = 28;
  const radialSegs = 10;
  const geo = new THREE.TubeGeometry(curve, tubularSegs, 0.0060, radialSegs, false);
  const pos = geo.attributes.position;
  const v = new THREE.Vector3();
  const c = new THREE.Vector3();
  for (let i = 0; i <= tubularSegs; i++) {
    const t = i / tubularSegs;
    curve.getPointAt(t, c);
    const taper = Math.sin(Math.min(1, t * 1.15) * Math.PI * 0.9) * (1.0 - t * 0.82);
    for (let j = 0; j <= radialSegs; j++) {
      const idx = i * (radialSegs + 1) + j;
      v.fromBufferAttribute(pos, idx).sub(c);
      v.x *= taper;
      v.y *= taper;
      v.z *= taper * 0.45;
      pos.setXYZ(idx, c.x + v.x, c.y + v.y, c.z + v.z);
    }
  }
  geo.computeVertexNormals();
  const mat = new THREE.MeshLambertMaterial({
    color: palette ? palette[1] : 0x7a86fa,
    emissive: palette ? 0x7a5a3c : 0x3b4296,
    emissiveIntensity: 0.35
  });
  const mesh = new THREE.Mesh(geo, mat);
  mesh.name = 'GeminiAhoge';
  mesh.position.set(0.0, 0.172, 0.004);
  return mesh;
}

function buildVelvetCatTailTexture(maxAniso, palette) {
  const cv = document.createElement('canvas');
  cv.width = 256;
  cv.height = 512;
  const ctx = cv.getContext('2d');
  const grad = ctx.createLinearGradient(0, 0, 256, 0);
  const stops = palette
    ? [[0.0, palette[0]], [0.52, palette[1]], [0.90, palette[2]], [1.0, palette[2]]]
    : [[0.0, '#6a78f7'], [0.52, '#9e80fb'], [0.86, '#eb99f8'], [1.0, '#fbc4fc']];
  for (const [t, c] of stops) grad.addColorStop(t, c);
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, 256, 512);

  for (let i = 0; i < 64; i++) {
    const y = (i / 64) * 512;
    ctx.strokeStyle = (i % 2 === 0) ? 'rgba(255,255,255,0.10)' : 'rgba(65,50,130,0.08)';
    ctx.lineWidth = 3.0;
    ctx.beginPath();
    ctx.moveTo(0, y);
    ctx.bezierCurveTo(85, y + 6, 170, y - 6, 256, y + 2);
    ctx.stroke();
  }
  const tex = new THREE.CanvasTexture(cv);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.anisotropy = maxAniso;
  tex.needsUpdate = true;
  return tex;
}

/**
 * 自定义沿顶点法线外扩的二次元 BackSide 描边 Shader（禁用 scale 放大，彻底消除细长猫尾/尖端错位）
 */
export function createNormalExtrudeOutlineMaterial(colorHex = 0x4b3869, outlineWidth = 0.0032, opacity = 0.82) {
  return new THREE.ShaderMaterial({
    uniforms: {
      uColor: { value: new THREE.Color(colorHex) },
      uWidth: { value: outlineWidth },
      uOpacity: { value: opacity }
    },
    side: THREE.BackSide,
    transparent: opacity < 0.99,
    depthWrite: opacity >= 0.99,
    vertexShader: `
      uniform float uWidth;
      void main() {
        vec3 extruded = position + normalize(normal) * uWidth;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(extruded, 1.0);
      }
    `,
    fragmentShader: `
      uniform vec3 uColor;
      uniform float uOpacity;
      void main() {
        gl_FragColor = vec4(uColor, uOpacity);
      }
    `
  });
}

function createCatTailToonGradient() {
  const steps = [158, 212, 255];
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

export function createGeminiCatTailRig(maxAniso, palette = null) {
  const root = new THREE.Group();
  root.name = 'GeminiCatTailRoot';
  root.position.set(0.0, -0.05, -0.10);

  const swingPivot = new THREE.Group();
  swingPivot.name = 'GeminiCatTailSwingPivot';
  root.add(swingPivot);

  const curve = new THREE.CatmullRomCurve3([
    new THREE.Vector3(0.0, 0.0, 0.0),
    new THREE.Vector3(-0.040, -0.15, -0.095),
    new THREE.Vector3(-0.125, -0.32, -0.105),
    new THREE.Vector3(-0.205, -0.44, -0.050),
    new THREE.Vector3(-0.238, -0.46, 0.015),
    new THREE.Vector3(-0.212, -0.39, 0.048)
  ]);

  const tubularSegs = 56;
  const radialSegs = 16;
  const geo = new THREE.TubeGeometry(curve, tubularSegs, 1.0, radialSegs, false);
  const pos = geo.attributes.position;
  const v = new THREE.Vector3();
  const c = new THREE.Vector3();

  for (let i = 0; i <= tubularSegs; i++) {
    const t = i / tubularSegs;
    curve.getPointAt(t, c);
    const smoothTip = Math.pow(Math.max(0, 1.0 - t), 0.65);
    const belly = 0.014 + Math.sin(Math.pow(t, 0.78) * Math.PI) * 0.036;
    const radius = (i === tubularSegs) ? 0.0 : belly * smoothTip;
    for (let j = 0; j <= radialSegs; j++) {
      const idx = i * (radialSegs + 1) + j;
      v.fromBufferAttribute(pos, idx).sub(c).multiplyScalar(radius);
      pos.setXYZ(idx, c.x + v.x, c.y + v.y, c.z + v.z);
    }
  }
  geo.computeVertexNormals();

  // 二次元 3 阶 Toon 丝绒猫尾 + 沿顶点法线外扩 BackSide 描边（零尖端错位）
  const mat = new THREE.MeshToonMaterial({
    map: buildVelvetCatTailTexture(maxAniso, palette),
    gradientMap: createCatTailToonGradient(),
    emissive: palette ? 0x7a4a3c : 0x3b2d7a,
    emissiveIntensity: 0.16
  });
  const tailMesh = new THREE.Mesh(geo, mat);
  tailMesh.name = 'GeminiCatTailMesh';
  tailMesh.castShadow = true;
  tailMesh.receiveShadow = false;

  const outlineMesh = new THREE.Mesh(geo, createNormalExtrudeOutlineMaterial(palette ? 0x7a4438 : 0x473566, 0.0030, 0.80));
  outlineMesh.name = 'GeminiCatTailOutline';
  outlineMesh.userData.isOutlineShell = true;
  outlineMesh.castShadow = false;
  outlineMesh.receiveShadow = false;
  tailMesh.add(outlineMesh);

  swingPivot.add(tailMesh);

  return {
    root,
    basePos: { x: 0.0, y: -0.05, z: -0.10 },
    sitBlend: 0.0,
    joints: [{ node: swingPivot, base: { x: 0, y: 0, z: 0 } }]
  };
}

// =========================================================================
// 星辰魔法浮跃特效控制器（少女浮跃 / 偶像特效小蹦时脚下绽开淡金星紫魔法光环 + 飘散四角星尘）
// =========================================================================
function createMagicRingTexture() {
  const cv = document.createElement('canvas');
  cv.width = 256;
  cv.height = 256;
  const ctx = cv.getContext('2d');
  if (!ctx) return null;
  ctx.clearRect(0, 0, 256, 256);

  const grad = ctx.createRadialGradient(128, 128, 42, 128, 128, 122);
  grad.addColorStop(0.0, 'rgba(255, 240, 184, 0.0)');
  grad.addColorStop(0.55, 'rgba(202, 178, 255, 0.22)');
  grad.addColorStop(0.76, 'rgba(255, 224, 146, 0.72)');
  grad.addColorStop(0.88, 'rgba(182, 152, 255, 0.35)');
  grad.addColorStop(1.0, 'rgba(182, 152, 255, 0.0)');
  ctx.fillStyle = grad;
  ctx.beginPath();
  ctx.arc(128, 128, 122, 0, Math.PI * 2);
  ctx.fill();

  // 精致双环魔法虚线与 8 颗小星芒点缀
  ctx.strokeStyle = 'rgba(255, 236, 172, 0.85)';
  ctx.lineWidth = 3;
  ctx.beginPath();
  ctx.arc(128, 128, 92, 0, Math.PI * 2);
  ctx.stroke();

  ctx.strokeStyle = 'rgba(220, 196, 255, 0.65)';
  ctx.lineWidth = 2;
  ctx.setLineDash([10, 8]);
  ctx.beginPath();
  ctx.arc(128, 128, 76, 0, Math.PI * 2);
  ctx.stroke();
  ctx.setLineDash([]);

  for (let i = 0; i < 8; i++) {
    const a = (i / 8) * Math.PI * 2;
    const x = 128 + Math.cos(a) * 92;
    const y = 128 + Math.sin(a) * 92;
    ctx.fillStyle = i % 2 === 0 ? '#fff2be' : '#ffd2eb';
    ctx.beginPath();
    ctx.arc(x, y, 4.5, 0, Math.PI * 2);
    ctx.fill();
  }

  const tex = new THREE.CanvasTexture(cv);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

function createStarSparkTexture() {
  const cv = document.createElement('canvas');
  cv.width = 64;
  cv.height = 64;
  const ctx = cv.getContext('2d');
  if (!ctx) return null;
  ctx.clearRect(0, 0, 64, 64);

  const glow = ctx.createRadialGradient(32, 32, 2, 32, 32, 28);
  glow.addColorStop(0, 'rgba(255, 252, 230, 1.0)');
  glow.addColorStop(0.4, 'rgba(255, 230, 154, 0.65)');
  glow.addColorStop(1, 'rgba(210, 180, 255, 0.0)');
  ctx.fillStyle = glow;
  ctx.beginPath();
  ctx.arc(32, 32, 28, 0, Math.PI * 2);
  ctx.fill();

  ctx.fillStyle = '#fffdf0';
  ctx.beginPath();
  ctx.moveTo(32, 6);
  ctx.quadraticCurveTo(35, 29, 58, 32);
  ctx.quadraticCurveTo(35, 35, 32, 58);
  ctx.quadraticCurveTo(29, 35, 6, 32);
  ctx.quadraticCurveTo(29, 29, 32, 6);
  ctx.closePath();
  ctx.fill();

  const tex = new THREE.CanvasTexture(cv);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

export function createStarFloatFXController(scene) {
  const root = new THREE.Group();
  root.name = 'StarFloatMagicFX';
  root.visible = false;
  scene.add(root);

  const ringTex = createMagicRingTexture();
  const ringMat = new THREE.MeshBasicMaterial({
    map: ringTex,
    transparent: true,
    opacity: 0.0,
    depthWrite: false,
    side: THREE.DoubleSide
  });
  const ringMesh = new THREE.Mesh(new THREE.PlaneGeometry(0.82, 0.82), ringMat);
  ringMesh.rotation.x = -Math.PI * 0.5;
  ringMesh.position.y = 0.025;
  root.add(ringMesh);

  const sparkTex = createStarSparkTexture();
  const sparkColors = [0xffe79e, 0xd8beff, 0xffc6e4, 0xfff3c8];
  const sparks = [];
  for (let i = 0; i < 10; i++) {
    const mat = new THREE.SpriteMaterial({
      map: sparkTex,
      color: sparkColors[i % sparkColors.length],
      transparent: true,
      opacity: 0.0,
      depthWrite: false
    });
    const sp = new THREE.Sprite(mat);
    sp.scale.set(0.09, 0.09, 1);
    root.add(sp);
    sparks.push({
      sprite: sp,
      mat,
      phase: (i / 10) * Math.PI * 2,
      radius: 0.22 + (i % 4) * 0.075,
      speed: 0.85 + (i % 3) * 0.28,
      baseScale: 0.075 + (i % 3) * 0.028
    });
  }

  let intensity = 0.0;
  const _basePos = new THREE.Vector3();

  function update(dtSec, simTime, { state, inRoom, rendererCtx }) {
    const loco = state.locomotionState || 'idle';
    const isJumpFloat = !inRoom && (loco === 'jumpAscend' || loco === 'jumpFall') && !state.isFreeFalling;
    const isSpecialFloat = !inRoom && !!(state.specialStage && state.specialStage.active);
    const active = isJumpFloat || isSpecialFloat;

    const target = active ? 1.0 : 0.0;
    const rate = target > intensity ? 11.0 : 5.2;
    intensity += (target - intensity) * Math.min(1.0, dtSec * rate);

    if (intensity < 0.015) {
      intensity = 0.0;
      root.visible = false;
      return;
    }

    if (rendererCtx && rendererCtx.avatarRoot) {
      rendererCtx.avatarRoot.getWorldPosition(_basePos);
      root.position.set(_basePos.x, 0.0, _basePos.z);
    }

    const ringScale = 0.72 + 0.34 * intensity + Math.sin(simTime * 3.6) * 0.04;
    ringMesh.scale.set(ringScale, ringScale, 1);
    ringMesh.rotation.z = simTime * 1.15;
    ringMat.opacity = intensity * 0.78;

    for (const s of sparks) {
      const cycle = ((simTime * s.speed + s.phase) % 1.0 + 1.0) % 1.0;
      const angle = s.phase + simTime * 1.35;
      const r = s.radius * (0.85 + cycle * 0.55);
      s.sprite.position.set(Math.cos(angle) * r, 0.06 + cycle * 0.95, Math.sin(angle) * r);
      const fade = Math.sin(cycle * Math.PI);
      const sc = s.baseScale * (0.7 + 0.55 * fade) * intensity;
      s.sprite.scale.set(sc, sc, 1);
      s.mat.opacity = fade * intensity * 0.92;
    }

    root.visible = true;
  }

  return { update };
}
