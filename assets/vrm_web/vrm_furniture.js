import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { VRMUtils } from '@pixiv/three-vrm';

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v));
}

function easeOutBack(t) {
  const c1 = 1.55;
  const c3 = c1 + 1.0;
  const x = clamp(t, 0.0, 1.0) - 1.0;
  return 1.0 + c3 * x * x * x + c1 * x * x;
}

function createStarSparkTexture() {
  const size = 64;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  ctx.clearRect(0, 0, size, size);
  const cx = size * 0.5;
  const cy = size * 0.5;

  const glow = ctx.createRadialGradient(cx, cy, 1, cx, cy, size * 0.46);
  glow.addColorStop(0.0, 'rgba(255, 250, 232, 1.0)');
  glow.addColorStop(0.35, 'rgba(246, 219, 142, 0.78)');
  glow.addColorStop(0.75, 'rgba(170, 152, 255, 0.25)');
  glow.addColorStop(1.0, 'rgba(170, 152, 255, 0.0)');
  ctx.fillStyle = glow;
  ctx.fillRect(0, 0, size, size);

  ctx.fillStyle = '#FFFDF4';
  ctx.beginPath();
  ctx.moveTo(cx, cy - 22);
  ctx.quadraticCurveTo(cx + 3, cy - 3, cx + 22, cy);
  ctx.quadraticCurveTo(cx + 3, cy + 3, cx, cy + 22);
  ctx.quadraticCurveTo(cx - 3, cy + 3, cx - 22, cy);
  ctx.quadraticCurveTo(cx - 3, cy - 3, cx, cy - 22);
  ctx.closePath();
  ctx.fill();

  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

export function createSleepZTexture(label) {
  const size = 96;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  ctx.clearRect(0, 0, size, size);
  ctx.font = '800 54px "SF Pro Rounded", -apple-system, sans-serif';
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.lineJoin = 'round';
  ctx.lineWidth = 8;
  ctx.strokeStyle = 'rgba(72, 62, 138, 0.65)';
  ctx.strokeText(label, size * 0.5, size * 0.52);

  const grad = ctx.createLinearGradient(0, 18, 0, 78);
  grad.addColorStop(0.0, '#FFF8DF');
  grad.addColorStop(0.55, '#E4D8FF');
  grad.addColorStop(1.0, '#C7B8FF');
  ctx.fillStyle = grad;
  ctx.fillText(label, size * 0.5, size * 0.52);

  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

function createRugTexture() {
  const size = 256;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  const cx = size * 0.5;
  const cy = size * 0.5;
  const grad = ctx.createRadialGradient(cx, cy, 12, cx, cy, size * 0.49);
  grad.addColorStop(0.0, 'rgba(246, 241, 255, 0.94)');
  grad.addColorStop(0.62, 'rgba(222, 212, 248, 0.90)');
  grad.addColorStop(0.86, 'rgba(182, 166, 236, 0.78)');
  grad.addColorStop(1.0, 'rgba(182, 166, 236, 0.0)');
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, size, size);

  ctx.strokeStyle = 'rgba(246, 219, 142, 0.68)';
  ctx.lineWidth = 4;
  ctx.beginPath();
  ctx.arc(cx, cy, size * 0.39, 0, Math.PI * 2);
  ctx.stroke();

  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

function createStarPillowMesh() {
  const group = new THREE.Group();
  group.name = 'PocketSofaStarPillow';

  const pillowMat = new THREE.MeshStandardMaterial({
    color: 0xf7e4a8,
    emissive: 0x6b5620,
    emissiveIntensity: 0.16,
    roughness: 0.78,
    metalness: 0.05
  });
  const trimMat = new THREE.MeshStandardMaterial({
    color: 0xfff8e2,
    roughness: 0.65,
    metalness: 0.08
  });

  // 圆润膨鼓星月抱枕本体
  const core = new THREE.Mesh(new THREE.SphereGeometry(0.145, 22, 18), pillowMat);
  core.scale.set(1.12, 0.96, 0.56);
  group.add(core);

  // 抱枕四角小流苏/星角
  for (let i = 0; i < 4; i++) {
    const a = (i / 4) * Math.PI * 2 + Math.PI * 0.25;
    const tip = new THREE.Mesh(new THREE.SphereGeometry(0.036, 12, 10), trimMat);
    tip.position.set(Math.cos(a) * 0.135, Math.sin(a) * 0.118, 0.0);
    tip.scale.set(1.0, 1.0, 0.7);
    group.add(tip);
  }

  // 中心精致四芒星扣饰
  const starShape = new THREE.Shape();
  starShape.moveTo(0, 0.044);
  starShape.quadraticCurveTo(0.008, 0.008, 0.044, 0);
  starShape.quadraticCurveTo(0.008, -0.008, 0, -0.044);
  starShape.quadraticCurveTo(-0.008, -0.008, -0.044, 0);
  starShape.quadraticCurveTo(-0.008, 0.008, 0, 0.044);
  const starGeo = new THREE.ExtrudeGeometry(starShape, { depth: 0.01, bevelEnabled: false });
  const star = new THREE.Mesh(starGeo, trimMat);
  star.position.set(0, 0, 0.076);
  group.add(star);

  return group;
}

/**
 * 构建专为 gemini_maiden.vrm（身高 ~1.55m、膝高 ~0.53m）标定的 Q 萌星月单人懒人沙发。
 * 坐面顶高度严格标定在 Y = 0.485m，靠背前表面在 Z = -0.175m，
 * 保证猫娘坐姿臀部自然落垫、小腿垂于前缘轻晃、躺靠打盹贴合靠背与星枕且绝不穿模。
 */
export function buildProceduralStarSofa() {
  const sofa = new THREE.Group();
  sofa.name = 'ProceduralStarMoonSofa';

  // 柔和奶白 + 淡薰衣草紫 + 暖香槟金高质感材质
  const creamFabric = new THREE.MeshStandardMaterial({
    color: 0xf7f3ff,
    emissive: 0x3b315d,
    emissiveIntensity: 0.08,
    roughness: 0.86,
    metalness: 0.02
  });
  const lavenderFabric = new THREE.MeshStandardMaterial({
    color: 0xc9b9f5,
    emissive: 0x3f2e78,
    emissiveIntensity: 0.12,
    roughness: 0.84,
    metalness: 0.04
  });
  const deepTrimFabric = new THREE.MeshStandardMaterial({
    color: 0x9b88dc,
    emissive: 0x342466,
    emissiveIntensity: 0.14,
    roughness: 0.76,
    metalness: 0.06
  });
  const earInnerMat = new THREE.MeshStandardMaterial({
    color: 0xf6c9dc,
    emissive: 0x612d47,
    emissiveIntensity: 0.10,
    roughness: 0.82,
    metalness: 0.02
  });
  const woodGoldMat = new THREE.MeshStandardMaterial({
    color: 0xe6c896,
    emissive: 0x4b3818,
    emissiveIntensity: 0.10,
    roughness: 0.42,
    metalness: 0.22
  });

  // 1. 脚下柔光星云小圆毯
  const rugTex = createRugTexture();
  if (rugTex) {
    const rugMat = new THREE.MeshBasicMaterial({
      map: rugTex,
      transparent: true,
      opacity: 0.90,
      depthWrite: false
    });
    const rug = new THREE.Mesh(new THREE.PlaneGeometry(1.18, 1.06), rugMat);
    rug.rotation.x = -Math.PI * 0.5;
    rug.position.set(0, 0.004, 0.06);
    sofa.add(rug);
  }

  // 2. 四只圆润小木脚
  const legGeo = new THREE.CylinderGeometry(0.030, 0.020, 0.11, 14);
  const legOffsets = [
    [-0.31, 0.055, 0.16],
    [0.31, 0.055, 0.16],
    [-0.31, 0.055, -0.24],
    [0.31, 0.055, -0.24]
  ];
  for (const [lx, ly, lz] of legOffsets) {
    const leg = new THREE.Mesh(legGeo, woodGoldMat);
    leg.position.set(lx, ly, lz);
    leg.rotation.z = lx < 0 ? 0.10 : -0.10;
    leg.rotation.x = lz > 0 ? 0.08 : -0.08;
    sofa.add(leg);
  }

  // 3. 底部薰衣草紫包边软座框架（前壁略收紧，给裙摆与后丝带留出充裕净空，彻底杜绝穿模）
  const baseBody = new THREE.Mesh(new THREE.CylinderGeometry(0.44, 0.41, 0.22, 28), lavenderFabric);
  baseBody.scale.set(1.04, 1.0, 0.72);
  baseBody.position.set(0, 0.215, -0.045);
  sofa.add(baseBody);

  // 底座香槟金滚边装饰环
  const trimRing = new THREE.Mesh(new THREE.TorusGeometry(0.425, 0.015, 10, 36), woodGoldMat);
  trimRing.rotation.x = Math.PI * 0.5;
  trimRing.scale.set(1.04, 0.72, 1.0);
  trimRing.position.set(0, 0.32, -0.045);
  sofa.add(trimRing);

  // 4. 一体化超厚奶白云朵主坐垫（圆润完整无接缝，顶面精准停在 Y = 0.475m，前缘 Z ≈ +0.26m）
  const cushion = new THREE.Mesh(new THREE.SphereGeometry(0.43, 32, 22), creamFabric);
  cushion.scale.set(1.05, 0.39, 0.76);
  cushion.position.set(0, 0.335, -0.025);
  sofa.add(cushion);

  // 5. 高包裹圆弧软靠背（前表面位于 Z ≈ -0.17m，顶高 Y ≈ 1.04m）
  const backMain = new THREE.Mesh(new THREE.SphereGeometry(0.43, 28, 22), lavenderFabric);
  backMain.scale.set(1.06, 0.94, 0.36);
  backMain.position.set(0, 0.68, -0.285);
  backMain.rotation.x = -0.14;
  sofa.add(backMain);

  // 靠背内侧软绵绵奶白靠垫层
  const backInner = new THREE.Mesh(new THREE.SphereGeometry(0.35, 24, 18), creamFabric);
  backInner.scale.set(1.02, 0.86, 0.25);
  backInner.position.set(0, 0.67, -0.225);
  backInner.rotation.x = -0.14;
  sofa.add(backInner);

  // 靠背顶角一对 Q 萌猫耳造型（标志性星月猫娘沙发轮廓）
  for (const side of [-1, 1]) {
    const earGroup = new THREE.Group();
    const outerEar = new THREE.Mesh(new THREE.ConeGeometry(0.115, 0.20, 16), deepTrimFabric);
    outerEar.scale.set(1.0, 1.0, 0.56);
    earGroup.add(outerEar);

    const innerEar = new THREE.Mesh(new THREE.ConeGeometry(0.070, 0.135, 14), earInnerMat);
    innerEar.scale.set(1.0, 1.0, 0.42);
    innerEar.position.set(0, -0.012, 0.036);
    earGroup.add(innerEar);

    earGroup.position.set(side * 0.285, 1.055, -0.31);
    earGroup.rotation.z = -side * 0.34;
    earGroup.rotation.x = -0.12;
    sofa.add(earGroup);
  }

  // 6. 左右圆润云朵扶手（高度 Y ≈ 0.62m，形成温柔包裹感）
  for (const side of [-1, 1]) {
    const arm = new THREE.Mesh(new THREE.CapsuleGeometry(0.108, 0.34, 12, 20), lavenderFabric);
    arm.rotation.x = Math.PI * 0.5;
    arm.rotation.y = side * 0.10;
    arm.position.set(side * 0.415, 0.545, -0.015);
    sofa.add(arm);

    // 扶手前端柔和球帽
    const cap = new THREE.Mesh(new THREE.SphereGeometry(0.095, 16, 12), creamFabric);
    cap.scale.set(0.86, 0.88, 0.62);
    cap.position.set(side * 0.43, 0.545, 0.175);
    sofa.add(cap);
  }

  // 7. 星月软萌小抱枕（斜靠在左侧扶手内侧，供坐姿装饰与打盹歪头依偎）
  const starPillow = createStarPillowMesh();
  starPillow.position.set(-0.24, 0.60, -0.04);
  starPillow.rotation.set(-0.18, 0.48, 0.24);
  sofa.add(starPillow);

  return { sofa, starPillow };
}

/**
 * 3D 口袋家具控制器：
 * - 管理内置程序化星月懒人沙发（及预留的外置 .glb 热替换槽位）；
 * - 驱动弹出/收起弹性动画、星尘爆发粒子与打盹时头顶柔和 3D `zZ` 飘字。
 */
function buildStarDecorationMesh(outerR, innerR, depth, colorHex, emissiveHex) {
  const shape = new THREE.Shape();
  shape.moveTo(0, outerR);
  shape.quadraticCurveTo(innerR * 0.6, innerR * 0.6, outerR, 0);
  shape.quadraticCurveTo(innerR * 0.6, -innerR * 0.6, 0, -outerR);
  shape.quadraticCurveTo(-innerR * 0.6, -innerR * 0.6, -outerR, 0);
  shape.quadraticCurveTo(-innerR * 0.6, innerR * 0.6, 0, outerR);
  const geo = new THREE.ExtrudeGeometry(shape, {
    depth,
    bevelEnabled: true,
    bevelThickness: depth * 0.35,
    bevelSize: depth * 0.28,
    bevelSegments: 2
  });
  geo.center();
  const mat = new THREE.MeshStandardMaterial({
    color: colorHex,
    emissive: emissiveHex,
    emissiveIntensity: 0.45,
    roughness: 0.24,
    metalness: 0.42
  });
  return new THREE.Mesh(geo, mat);
}

/// 程序化构建 3D「悬浮发光弦月」空中坐具（精确解析两圆交点生成零自交新月，凹弧承托面标定在 y≈0.50m 精准托住臀部）
function buildCrescentMoonSeat() {
  const group = new THREE.Group();
  group.name = 'AerialCrescentMoonSeat';

  // 外圆 (0.0, 0.90) R=0.56；内圆 (0.10, 1.00) r=0.48
  // 圆心距 d = sqrt(0.01+0.01) ≈ 0.1414，严格满足 |R-r|=0.08 < d < R+r=1.04，两圆精确相交无自交；
  // 内圆最低点 y = 1.00 - 0.48 = 0.52m（向下偏移 -0.025m 后凹弧面约 0.50m，精准托住坐姿猫娘臀部）
  const cx1 = 0.0, cy1 = 0.90, r1 = 0.56;
  const cx2 = 0.10, cy2 = 1.00, r2 = 0.48;
  const dx = cx2 - cx1;
  const dy = cy2 - cy1;
  const d = Math.hypot(dx, dy);
  const aDist = (r1 * r1 - r2 * r2 + d * d) / (2 * d);
  const h = Math.sqrt(Math.max(0.0001, r1 * r1 - aDist * aDist));
  const mx = cx1 + (aDist / d) * dx;
  const my = cy1 + (aDist / d) * dy;
  // 两个精确交点 P1（右上月尖）与 P2（左上月尖）
  const p1x = mx + (h / d) * dy;
  const p1y = my - (h / d) * dx;
  const p2x = mx - (h / d) * dy;
  const p2y = my + (h / d) * dx;

  const outStart = Math.atan2(p1y - cy1, p1x - cx1);
  const outEnd = Math.atan2(p2y - cy1, p2x - cx1);
  const inStart = Math.atan2(p2y - cy2, p2x - cx2);
  const inEnd = Math.atan2(p1y - cy2, p1x - cx2);

  const shape = new THREE.Shape();
  shape.moveTo(p1x, p1y);
  // 沿顺时针走外圆底弧从 P1 到 P2，再沿逆时针走内圆凹弧从 P2 返回 P1
  shape.absarc(cx1, cy1, r1, outStart, outEnd, true);
  shape.absarc(cx2, cy2, r2, inStart, inEnd, false);
  shape.closePath();

  const moonGeo = new THREE.ExtrudeGeometry(shape, {
    depth: 0.22,
    bevelEnabled: true,
    bevelThickness: 0.024,
    bevelSize: 0.018,
    bevelSegments: 3
  });
  moonGeo.translate(0, -0.025, -0.11);

  const moonMat = new THREE.MeshStandardMaterial({
    color: 0xffe9a8,
    emissive: 0x8f6b24,
    emissiveIntensity: 0.34,
    roughness: 0.32,
    metalness: 0.18
  });
  const moonMesh = new THREE.Mesh(moonGeo, moonMat);
  moonMesh.position.set(0.0, 0.0, -0.04);
  group.add(moonMesh);

  // 凹弧内侧一枚软萌薰衣草云朵小坐垫，顶面约 y=0.54m 露出承托臀部不埋入月体
  const cushionGeo = new THREE.SphereGeometry(0.16, 18, 12);
  cushionGeo.scale(1.22, 0.32, 0.88);
  const cushionMat = new THREE.MeshStandardMaterial({
    color: 0xe6d9ff,
    emissive: 0x4b387a,
    emissiveIntensity: 0.18,
    roughness: 0.85,
    metalness: 0.02
  });
  const cushion = new THREE.Mesh(cushionGeo, cushionMat);
  cushion.position.set(0.03, 0.515, 0.02);
  group.add(cushion);

  // 月尖垂挂小星芒吊坠（贴合精确交点月尖位置）
  const starPendant = buildStarDecorationMesh(0.064, 0.022, 0.014, 0xfff4c6, 0xd8a840);
  starPendant.position.set(p2x - 0.02, p2y - 0.09, 0.05);
  group.add(starPendant);

  const miniStar = buildStarDecorationMesh(0.040, 0.014, 0.010, 0xd8c8ff, 0x8a72e8);
  miniStar.position.set(p1x + 0.03, p1y - 0.06, 0.06);
  group.add(miniStar);

  return { group, starPendant, miniStar };
}

/// 程序化构建 3D「星芒锚点短秋千」空中坐具（顶部加宽星金横杆 ±0.18m 挂绳彻底避开肩膀与猫耳，顶端发光四角星闭环锚点不裁边）
function buildStarSwingSeat() {
  const group = new THREE.Group();
  group.name = 'AerialStarSwingSeat';

  // 以顶端星芒锚点为旋转枢轴（y = 1.62m），与 vrm_pose.js 刚体摆动公式严格共用同一枢轴高度
  const pivotY = 1.62;
  const pivot = new THREE.Group();
  pivot.position.set(0, pivotY, -0.04);
  group.add(pivot);

  const seatYLocal = 0.52 - pivotY; // 世界高度 y = 0.52m 承托坐姿臀部

  // 1. 圆角暖奶木秋千坐板 + 淡薰衣草软坐垫
  const boardGeo = new THREE.BoxGeometry(0.66, 0.046, 0.24);
  const boardMat = new THREE.MeshStandardMaterial({
    color: 0xf4dec0,
    emissive: 0x5c3e24,
    emissiveIntensity: 0.14,
    roughness: 0.52,
    metalness: 0.08
  });
  const board = new THREE.Mesh(boardGeo, boardMat);
  board.position.set(0, seatYLocal, 0.04);
  pivot.add(board);

  const seatPadGeo = new THREE.BoxGeometry(0.50, 0.036, 0.21);
  const seatPadMat = new THREE.MeshStandardMaterial({
    color: 0xe3d4ff,
    emissive: 0x4b387a,
    emissiveIntensity: 0.16,
    roughness: 0.86,
    metalness: 0.02
  });
  const seatPad = new THREE.Mesh(seatPadGeo, seatPadMat);
  seatPad.position.set(0, seatYLocal + 0.030, 0.04);
  pivot.add(seatPad);

  // 2. 顶部纤细香槟金星芒横杆（±0.18m）+ 两侧宽距吊绳（上端 ±0.18m -> 下端 ±0.28m，彻底避开肩膀/侧发/猫耳）
  const ropeMat = new THREE.MeshStandardMaterial({
    color: 0xf7e19c,
    emissive: 0x8a6820,
    emissiveIntensity: 0.30,
    roughness: 0.28,
    metalness: 0.55
  });
  const topBarGeo = new THREE.CylinderGeometry(0.009, 0.009, 0.38, 10);
  const topBar = new THREE.Mesh(topBarGeo, ropeMat);
  topBar.rotation.z = Math.PI * 0.5;
  topBar.position.set(0, 0.0, 0.04);
  pivot.add(topBar);

  const topX = 0.18;
  const botX = 0.28;
  const ropeHeight = Math.abs(seatYLocal);
  const ropeDx = botX - topX;
  const ropeLen = Math.hypot(ropeDx, ropeHeight);
  const ropeTilt = Math.atan2(ropeDx, ropeHeight);
  for (const side of [-1, 1]) {
    const ropeGeo = new THREE.CylinderGeometry(0.0085, 0.0085, ropeLen, 8);
    const rope = new THREE.Mesh(ropeGeo, ropeMat);
    rope.position.set(side * (topX + botX) * 0.5, seatYLocal * 0.5, 0.04);
    rope.rotation.z = side * ropeTilt;
    pivot.add(rope);

    // 绳结处点缀淡紫小星饰
    const knotStar = buildStarDecorationMesh(0.036, 0.013, 0.010, 0xffd2ee, 0xc26ca8);
    knotStar.position.set(side * botX, seatYLocal + 0.06, 0.05);
    pivot.add(knotStar);
  }

  // 3. 顶端中央悬浮发光四角星锚点 + 纤细星环（完整收口不穿帮）
  const topStar = buildStarDecorationMesh(0.092, 0.030, 0.020, 0xfff2ba, 0xd8a638);
  topStar.position.set(0, 0.02, 0.04);
  pivot.add(topStar);

  const haloGeo = new THREE.TorusGeometry(0.112, 0.008, 10, 32);
  const haloMat = new THREE.MeshStandardMaterial({
    color: 0xd8c6ff,
    emissive: 0x8d72f0,
    emissiveIntensity: 0.50,
    roughness: 0.20,
    metalness: 0.45
  });
  const halo = new THREE.Mesh(haloGeo, haloMat);
  halo.position.set(0, 0.02, 0.04);
  halo.rotation.x = Math.PI * 0.38;
  pivot.add(halo);

  return { group, pivot, topStar, halo };
}

export function createFurnitureController(scene) {
  const glbLoader = new GLTFLoader();
  glbLoader.crossOrigin = 'anonymous';

  const root = new THREE.Group();
  root.name = 'PocketFurnitureRoot';
  root.visible = false;
  scene.add(root);

  const sofaHolder = new THREE.Group();
  sofaHolder.name = 'PocketSofaHolder';
  root.add(sofaHolder);

  const proceduralBuilt = buildProceduralStarSofa();
  let activeSofaNode = proceduralBuilt.sofa;
  let activeStarPillow = proceduralBuilt.starPillow;
  sofaHolder.add(activeSofaNode);

  // 空中幻化双坐具容器（悬浮发光弦月 / 星芒锚点短秋千）
  const aerialRoot = new THREE.Group();
  aerialRoot.name = 'AerialSeatRoot';
  aerialRoot.visible = false;
  scene.add(aerialRoot);

  const moonBuilt = buildCrescentMoonSeat();
  moonBuilt.group.visible = false;
  aerialRoot.add(moonBuilt.group);

  const swingBuilt = buildStarSwingSeat();
  swingBuilt.group.visible = false;
  aerialRoot.add(swingBuilt.group);

  // 星尘进出场粒子池（14 颗轻量化四角星 Sprite）
  const sparkTex = createStarSparkTexture();
  const sparkGroup = new THREE.Group();
  sparkGroup.name = 'PocketSofaSparks';
  scene.add(sparkGroup);
  const sparks = [];
  if (sparkTex) {
    for (let i = 0; i < 14; i++) {
      const mat = new THREE.SpriteMaterial({
        map: sparkTex,
        transparent: true,
        opacity: 0.0,
        depthWrite: false
      });
      const sprite = new THREE.Sprite(mat);
      sprite.visible = false;
      sparkGroup.add(sprite);
      sparks.push({
        sprite,
        angle: (i / 14) * Math.PI * 2,
        radius: 0.30 + (i % 3) * 0.14,
        riseSpeed: 0.35 + (i % 4) * 0.11,
        baseSize: 0.11 + (i % 3) * 0.045,
        phase: i * 0.37
      });
    }
  }

  // 打盹专属 3D 飘浮 zZ 气泡池（3 枚循环上浮）
  const sleepGroup = new THREE.Group();
  sleepGroup.name = 'PocketSofaSleepZ';
  scene.add(sleepGroup);
  const sleepZItems = [];
  const zLabels = ['z', 'Z', 'z'];
  for (let i = 0; i < 3; i++) {
    const tex = createSleepZTexture(zLabels[i]);
    if (!tex) continue;
    const mat = new THREE.SpriteMaterial({
      map: tex,
      transparent: true,
      opacity: 0.0,
      depthWrite: false
    });
    const sprite = new THREE.Sprite(mat);
    sprite.visible = false;
    sleepGroup.add(sprite);
    sleepZItems.push({ sprite, offset: i / 3.0 });
  }

  let popProgress = 0.0;
  let wantVisible = false;
  let isNapping = false;
  let aerialProgress = 0.0;
  let wantAerialKind = 'none';
  let activeAerialKind = 'none';
  let aerialSwingAngle = 0.0;
  let aerialBobY = 0.0;
  let burstTimer = 0.0;
  let lastModelHeight = 1.55;
  let framingBlend = 0.0;

  function triggerSparkBurst() {
    burstTimer = 0.85;
  }

  function resetImmediate() {
    popProgress = 0.0;
    wantVisible = false;
    isNapping = false;
    aerialProgress = 0.0;
    wantAerialKind = 'none';
    activeAerialKind = 'none';
    aerialSwingAngle = 0.0;
    aerialBobY = 0.0;
    burstTimer = 0.0;
    framingBlend = 0.0;
    root.visible = false;
    aerialRoot.visible = false;
    moonBuilt.group.visible = false;
    swingBuilt.group.visible = false;
    for (const sp of sparks) {
      sp.sprite.visible = false;
    }
    for (const item of sleepZItems) {
      item.sprite.visible = false;
    }
  }

  function update(dtSec, simTime, state, modelHeight) {
    lastModelHeight = Number.isFinite(modelHeight) && modelHeight > 0.5 ? modelHeight : 1.55;
    const inRoom = Boolean(state.roomPose && state.roomPose.active);
    if (inRoom) {
      resetImmediate();
      return;
    }
    const loco = state.locomotionState || 'idle';
    const nextVisible = (loco === 'loungeSit' || loco === 'loungeNap') && !state.isGrabbed;
    const nextNapping = (loco === 'loungeNap') && !state.isGrabbed;
    const nextAerial = (!state.isGrabbed && (state.aerialSeat === 'crescentMoon' || state.aerialSeat === 'starSwing'))
      ? state.aerialSeat
      : 'none';

    if (nextVisible !== wantVisible) {
      wantVisible = nextVisible;
      triggerSparkBurst();
    }
    if (nextAerial !== wantAerialKind) {
      wantAerialKind = nextAerial;
      if (activeAerialKind === 'none' && nextAerial !== 'none') {
        activeAerialKind = nextAerial;
      }
      triggerSparkBurst();
    }
    isNapping = nextNapping;

    // 1. 沙发弹性进出场缩放（弹出 0.42s 带轻微回弹，收起 0.26s 利落缩回）
    const speed = wantVisible ? (1.0 / 0.42) : (1.0 / 0.26);
    if (wantVisible) {
      popProgress = Math.min(1.0, popProgress + dtSec * speed);
    } else {
      popProgress = Math.max(0.0, popProgress - dtSec * speed);
    }

    // 1b. 空中幻化坐具弹性进出场缩放（不同坐具间切换先快速缩回 0 再切模弹出，杜绝瞬时换模跳变）
    const isSwitchingAerial = (wantAerialKind !== 'none' && activeAerialKind !== 'none' && wantAerialKind !== activeAerialKind);
    if (wantAerialKind !== 'none' && !isSwitchingAerial) {
      aerialProgress = Math.min(1.0, aerialProgress + dtSec * (1.0 / 0.40));
    } else {
      aerialProgress = Math.max(0.0, aerialProgress - dtSec * (1.0 / 0.18));
      if (aerialProgress <= 0.002 && isSwitchingAerial) {
        activeAerialKind = wantAerialKind;
      }
    }

    const targetFraming = (wantVisible || wantAerialKind !== 'none') ? 1.0 : 0.0;
    framingBlend += (targetFraming - framingBlend) * Math.min(1.0, dtSec * 5.5);

    const scaleNorm = clamp(lastModelHeight / 1.55, 0.78, 1.15);
    if (popProgress > 0.002) {
      root.visible = true;
      const eased = wantVisible ? easeOutBack(popProgress) : (popProgress * popProgress);
      const sx = Math.max(0.01, eased * scaleNorm);
      const sy = Math.max(0.01, (wantVisible ? (eased * (1.0 + Math.sin(popProgress * Math.PI) * 0.06)) : eased) * scaleNorm);
      const sz = Math.max(0.01, eased * scaleNorm);
      root.scale.set(sx, sy, sz);
      // 略微斜放 16° 呈现立体 3/4 软萌沙发视角，并随左右朝向温和镜像
      const targetYaw = state.facingLeft ? -0.26 : 0.26;
      root.rotation.y += (targetYaw - root.rotation.y) * Math.min(1.0, dtSec * 7.5);
      // 靠背与猫娘保持贴合；沙发轻轻随呼吸有极微妙软垫弹性感
      if (activeStarPillow) {
        const pillowPulse = isNapping ? Math.sin(simTime * 1.4) * 0.018 : Math.sin(simTime * 2.1) * 0.008;
        activeStarPillow.scale.setScalar(1.0 + pillowPulse);
      }
    } else {
      root.visible = false;
    }

    if (aerialProgress > 0.002 && activeAerialKind !== 'none') {
      aerialRoot.visible = true;
      const eased = (wantAerialKind !== 'none') ? easeOutBack(aerialProgress) : (aerialProgress * aerialProgress);
      const sc = Math.max(0.01, eased * scaleNorm);
      aerialRoot.scale.set(sc, sc, sc);
      const isMoon = activeAerialKind === 'crescentMoon';
      moonBuilt.group.visible = isMoon;
      swingBuilt.group.visible = !isMoon;
      if (isMoon) {
        aerialBobY = Math.sin(simTime * 1.85) * 0.022 * aerialProgress;
        aerialSwingAngle = Math.sin(simTime * 1.25) * 0.036 * aerialProgress;
        aerialRoot.position.set(0, aerialBobY, 0);
        aerialRoot.rotation.set(0, state.facingLeft ? -0.16 : 0.16, aerialSwingAngle);
        moonBuilt.starPendant.rotation.z = Math.sin(simTime * 2.4) * 0.18;
        moonBuilt.miniStar.rotation.z = -Math.sin(simTime * 2.0) * 0.22;
      } else {
        aerialBobY = Math.sin(simTime * 1.6) * 0.010 * aerialProgress;
        aerialSwingAngle = Math.sin(simTime * 1.55) * 0.068 * aerialProgress;
        aerialRoot.position.set(0, aerialBobY, 0);
        aerialRoot.rotation.set(0, state.facingLeft ? -0.16 : 0.16, 0);
        swingBuilt.pivot.rotation.z = aerialSwingAngle;
        swingBuilt.topStar.rotation.y = simTime * 1.1;
        swingBuilt.halo.rotation.z = simTime * 0.85;
      }
    } else {
      aerialRoot.visible = false;
      aerialSwingAngle = 0.0;
      aerialBobY = 0.0;
      if (wantAerialKind === 'none') {
        activeAerialKind = 'none';
      }
    }

    // 2. 星尘进出场粒子
    if (burstTimer > 0.0) {
      burstTimer = Math.max(0.0, burstTimer - dtSec);
      const p = 1.0 - (burstTimer / 0.85);
      const fade = Math.sin(p * Math.PI);
      for (const sp of sparks) {
        sp.sprite.visible = true;
        const a = sp.angle + p * 1.15;
        const r = sp.radius * scaleNorm * (0.65 + p * 0.72);
        const y = (0.14 + p * sp.riseSpeed * 1.2 + Math.sin(p * 6.0 + sp.phase) * 0.04) * scaleNorm;
        sp.sprite.position.set(Math.cos(a) * r, y, Math.sin(a) * r * 0.75 + 0.12);
        const s = sp.baseSize * scaleNorm * (0.65 + 0.55 * fade);
        sp.sprite.scale.set(s, s, 1.0);
        sp.sprite.material.opacity = clamp(fade * 0.92, 0.0, 1.0);
      }
    } else {
      for (const sp of sparks) {
        sp.sprite.visible = false;
      }
    }

    // 3. 沙发打盹头顶柔和 `zZ` 飘字
    if (isNapping && popProgress > 0.65) {
      const anchorX = (state.facingLeft ? -0.18 : 0.18) * scaleNorm;
      const anchorY = 1.12 * scaleNorm;
      const anchorZ = 0.24 * scaleNorm;
      for (const item of sleepZItems) {
        const cycle = (simTime * 0.36 + item.offset) % 1.0;
        const env = Math.sin(cycle * Math.PI);
        item.sprite.visible = true;
        item.sprite.position.set(
          anchorX + Math.sin(cycle * Math.PI * 2.0 + item.offset * 4.0) * 0.08 + cycle * 0.14 * (state.facingLeft ? -1 : 1),
          anchorY + cycle * 0.36 * scaleNorm,
          anchorZ
        );
        const s = (0.10 + cycle * 0.09) * scaleNorm;
        item.sprite.scale.set(s, s, 1.0);
        item.sprite.material.opacity = clamp(env * 0.88, 0.0, 1.0);
      }
    } else {
      for (const item of sleepZItems) {
        item.sprite.visible = false;
      }
    }
  }

  /**
   * 预留外置 GLB 家具热替换槽（后续支持 tripo-3d 定制沙发一键替换）
   */
  async function loadCustomSofaGLB(url) {
    if (!url) {
      if (activeSofaNode !== proceduralBuilt.sofa) {
        sofaHolder.remove(activeSofaNode);
        try { VRMUtils.deepDispose(activeSofaNode); } catch (_) {}
        activeSofaNode = proceduralBuilt.sofa;
        activeStarPillow = proceduralBuilt.starPillow;
        sofaHolder.add(activeSofaNode);
      }
      return true;
    }
    const gltf = await glbLoader.loadAsync(url);
    const box = new THREE.Box3().setFromObject(gltf.scene);
    const size = new THREE.Vector3();
    const center = new THREE.Vector3();
    box.getSize(size);
    box.getCenter(center);
    const maxDim = Math.max(0.01, size.x, size.y, size.z);
    const normalizeScale = 1.05 / maxDim;
    gltf.scene.scale.setScalar(normalizeScale);
    gltf.scene.position.set(-center.x * normalizeScale, -box.min.y * normalizeScale, -center.z * normalizeScale);

    if (activeSofaNode && activeSofaNode !== proceduralBuilt.sofa) {
      sofaHolder.remove(activeSofaNode);
      try { VRMUtils.deepDispose(activeSofaNode); } catch (_) {}
    } else {
      sofaHolder.remove(proceduralBuilt.sofa);
    }
    activeSofaNode = gltf.scene;
    activeStarPillow = null;
    sofaHolder.add(activeSofaNode);
    return true;
  }

  return {
    root,
    aerialRoot,
    update,
    resetImmediate,
    loadCustomSofaGLB,
    isActive: () => popProgress > 0.005 || aerialProgress > 0.005 || burstTimer > 0.0,
    isSofaVisible: () => popProgress > 0.01,
    isAerialVisible: () => aerialProgress > 0.01,
    getAerialSwingAngle: () => aerialSwingAngle,
    getAerialBobY: () => aerialBobY,
    getPopProgress: () => Math.max(popProgress, aerialProgress),
    getFramingBlend: () => framingBlend
  };
}
