import * as THREE from 'three';

/**
 * 二次元手绘漫符系统（Canvas 精绘 6 套漫符：♪ / ❤ / ✦ / 蓬松云朵 zZ / 💡 / 💦）
 * 统一接管小房间与桌面态情绪漫符，替代旧 vrm_room.js sleepZItems 彻底消除双 zZ 重影。
 */

function makeCanvas(size = 256) {
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d');
  return { canvas, ctx };
}

function finalizeTexture(canvas) {
  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.needsUpdate = true;
  return tex;
}

// 1. ♪ 粉金双音符（悠闲 / 沙发坐 / 伸懒腰）
function createMusicTexture() {
  const { canvas, ctx } = makeCanvas(256);
  if (!ctx) return null;
  ctx.clearRect(0, 0, 256, 256);
  ctx.lineJoin = 'round';
  ctx.lineCap = 'round';

  // 外层柔和暖白光晕
  const glow = ctx.createRadialGradient(132, 132, 12, 132, 132, 108);
  glow.addColorStop(0, 'rgba(255, 224, 240, 0.55)');
  glow.addColorStop(1, 'rgba(255, 224, 240, 0.0)');
  ctx.fillStyle = glow;
  ctx.beginPath();
  ctx.arc(132, 132, 108, 0, Math.PI * 2);
  ctx.fill();

  // 双八分音符梁与竖杆
  const grad = ctx.createLinearGradient(60, 40, 200, 210);
  grad.addColorStop(0, '#ff9ec7');
  grad.addColorStop(0.55, '#ffb7d5');
  grad.addColorStop(1, '#ffd98a');

  ctx.strokeStyle = '#5a3350';
  ctx.lineWidth = 14;
  ctx.beginPath();
  ctx.moveTo(96, 174);
  ctx.lineTo(96, 72);
  ctx.lineTo(188, 52);
  ctx.lineTo(188, 154);
  ctx.stroke();

  ctx.strokeStyle = grad;
  ctx.lineWidth = 8;
  ctx.beginPath();
  ctx.moveTo(96, 174);
  ctx.lineTo(96, 72);
  ctx.lineTo(188, 52);
  ctx.lineTo(188, 154);
  ctx.stroke();

  // 音符横梁加粗
  ctx.fillStyle = '#5a3350';
  ctx.beginPath();
  ctx.moveTo(90, 62);
  ctx.lineTo(194, 40);
  ctx.lineTo(194, 70);
  ctx.lineTo(90, 92);
  ctx.closePath();
  ctx.fill();
  ctx.fillStyle = grad;
  ctx.beginPath();
  ctx.moveTo(94, 66);
  ctx.lineTo(190, 46);
  ctx.lineTo(190, 65);
  ctx.lineTo(94, 85);
  ctx.closePath();
  ctx.fill();

  // 两个圆润音符头 + 高光
  const heads = [[76, 180], [168, 160]];
  for (const [hx, hy] of heads) {
    ctx.save();
    ctx.translate(hx, hy);
    ctx.rotate(-0.34);
    ctx.fillStyle = '#5a3350';
    ctx.beginPath();
    ctx.ellipse(0, 0, 32, 23, 0, 0, Math.PI * 2);
    ctx.fill();
    ctx.fillStyle = grad;
    ctx.beginPath();
    ctx.ellipse(0, 0, 26, 18, 0, 0, Math.PI * 2);
    ctx.fill();
    ctx.fillStyle = 'rgba(255,255,255,0.78)';
    ctx.beginPath();
    ctx.ellipse(-8, -5, 9, 4.5, -0.2, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  }
  return finalizeTexture(canvas);
}

// 2. ❤ 暖粉手绘爱心（摸头 / 轻抚 / 点击互动）
function createHeartTexture() {
  const { canvas, ctx } = makeCanvas(256);
  if (!ctx) return null;
  ctx.clearRect(0, 0, 256, 256);

  const glow = ctx.createRadialGradient(128, 128, 14, 128, 128, 112);
  glow.addColorStop(0, 'rgba(255, 168, 206, 0.52)');
  glow.addColorStop(1, 'rgba(255, 168, 206, 0.0)');
  ctx.fillStyle = glow;
  ctx.beginPath();
  ctx.arc(128, 128, 112, 0, Math.PI * 2);
  ctx.fill();

  const drawHeartPath = (cx, cy, s) => {
    ctx.beginPath();
    ctx.moveTo(cx, cy + s * 0.72);
    ctx.bezierCurveTo(cx - s * 1.12, cy + s * 0.05, cx - s * 0.96, cy - s * 0.88, cx, cy - s * 0.30);
    ctx.bezierCurveTo(cx + s * 0.96, cy - s * 0.88, cx + s * 1.12, cy + s * 0.05, cx, cy + s * 0.72);
    ctx.closePath();
  };

  drawHeartPath(128, 134, 88);
  ctx.fillStyle = '#6b2944';
  ctx.lineWidth = 14;
  ctx.strokeStyle = '#6b2944';
  ctx.lineJoin = 'round';
  ctx.stroke();

  const grad = ctx.createLinearGradient(70, 58, 186, 204);
  grad.addColorStop(0, '#ff9ec2');
  grad.addColorStop(0.5, '#ff6d9f');
  grad.addColorStop(1, '#f44b86');
  ctx.fillStyle = grad;
  ctx.fill();

  // 甜美斜向高光点
  ctx.fillStyle = 'rgba(255, 255, 255, 0.85)';
  ctx.beginPath();
  ctx.ellipse(92, 98, 18, 9, -0.58, 0, Math.PI * 2);
  ctx.fill();
  ctx.beginPath();
  ctx.arc(76, 122, 6.5, 0, Math.PI * 2);
  ctx.fill();

  return finalizeTexture(canvas);
}

// 3. ✦ 暖金二次元闪耀星芒（欢呼 / 完成任务）
function createSparkleTexture() {
  const { canvas, ctx } = makeCanvas(256);
  if (!ctx) return null;
  ctx.clearRect(0, 0, 256, 256);

  const glow = ctx.createRadialGradient(128, 128, 10, 128, 128, 114);
  glow.addColorStop(0, 'rgba(255, 238, 165, 0.72)');
  glow.addColorStop(0.6, 'rgba(255, 212, 120, 0.25)');
  glow.addColorStop(1, 'rgba(255, 212, 120, 0.0)');
  ctx.fillStyle = glow;
  ctx.beginPath();
  ctx.arc(128, 128, 114, 0, Math.PI * 2);
  ctx.fill();

  const drawFourStar = (cx, cy, rOuter, rInner, fill, stroke) => {
    ctx.beginPath();
    for (let i = 0; i < 8; i++) {
      const a = (i * Math.PI) / 4 - Math.PI / 2;
      const r = i % 2 === 0 ? rOuter : rInner;
      const x = cx + Math.cos(a) * r;
      const y = cy + Math.sin(a) * r;
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    }
    ctx.closePath();
    ctx.lineJoin = 'round';
    ctx.strokeStyle = stroke;
    ctx.lineWidth = 10;
    ctx.stroke();
    ctx.fillStyle = fill;
    ctx.fill();
  };

  const mainGrad = ctx.createLinearGradient(58, 58, 198, 198);
  mainGrad.addColorStop(0, '#fff7cc');
  mainGrad.addColorStop(0.5, '#ffe066');
  mainGrad.addColorStop(1, '#ffb84d');
  drawFourStar(118, 124, 74, 22, mainGrad, '#7a4d1d');
  drawFourStar(192, 74, 30, 10, '#fff4bf', '#7a4d1d');
  drawFourStar(184, 184, 22, 8, '#ffd4e5', '#7a3b56');

  // 中心星核高光
  ctx.fillStyle = '#ffffff';
  ctx.beginPath();
  ctx.arc(118, 124, 11, 0, Math.PI * 2);
  ctx.fill();

  return finalizeTexture(canvas);
}

// 4. 蓬松云朵 zZ（沙发打盹 / 犯困）
function createSleepCloudTexture() {
  const { canvas, ctx } = makeCanvas(256);
  if (!ctx) return null;
  ctx.clearRect(0, 0, 256, 256);

  // 蓬松软云朵气泡外轮廓
  const drawCloud = () => {
    ctx.beginPath();
    ctx.arc(92, 134, 48, 0, Math.PI * 2);
    ctx.arc(140, 110, 56, 0, Math.PI * 2);
    ctx.arc(180, 138, 42, 0, Math.PI * 2);
    ctx.arc(136, 152, 46, 0, Math.PI * 2);
  };

  ctx.save();
  ctx.shadowColor = 'rgba(130, 114, 196, 0.35)';
  ctx.shadowBlur = 14;
  ctx.fillStyle = '#5c4d85';
  drawCloud();
  ctx.fill();
  ctx.restore();

  // 稍小内云填充（暖雾紫白渐变）
  const cloudGrad = ctx.createLinearGradient(60, 62, 198, 194);
  cloudGrad.addColorStop(0, '#ffffff');
  cloudGrad.addColorStop(0.65, '#f2ecff');
  cloudGrad.addColorStop(1, '#dfd4ff');
  ctx.fillStyle = cloudGrad;
  ctx.beginPath();
  ctx.arc(94, 134, 42, 0, Math.PI * 2);
  ctx.arc(140, 112, 50, 0, Math.PI * 2);
  ctx.arc(178, 138, 36, 0, Math.PI * 2);
  ctx.arc(136, 150, 40, 0, Math.PI * 2);
  ctx.fill();

  // 底部小尾巴圆泡
  ctx.fillStyle = '#5c4d85';
  ctx.beginPath(); ctx.arc(68, 192, 14, 0, Math.PI * 2); ctx.fill();
  ctx.fillStyle = '#f5f0ff';
  ctx.beginPath(); ctx.arc(68, 192, 10, 0, Math.PI * 2); ctx.fill();

  ctx.fillStyle = '#5c4d85';
  ctx.beginPath(); ctx.arc(46, 214, 9, 0, Math.PI * 2); ctx.fill();
  ctx.fillStyle = '#f5f0ff';
  ctx.beginPath(); ctx.arc(46, 214, 6, 0, Math.PI * 2); ctx.fill();

  // 手绘圆润 zZ 笔画
  const drawZ = (x, y, w, h, lineW) => {
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.strokeStyle = '#624da3';
    ctx.lineWidth = lineW + 5;
    ctx.beginPath();
    ctx.moveTo(x, y);
    ctx.lineTo(x + w, y);
    ctx.lineTo(x, y + h);
    ctx.lineTo(x + w, y + h);
    ctx.stroke();

    ctx.strokeStyle = '#9c86ee';
    ctx.lineWidth = lineW;
    ctx.stroke();
  };
  drawZ(92, 122, 34, 38, 9);
  drawZ(138, 90, 44, 52, 11);

  return finalizeTexture(canvas);
}

// 5. 💡 暖黄灵感小灯泡（思考）
function createIdeaTexture() {
  const { canvas, ctx } = makeCanvas(256);
  if (!ctx) return null;
  ctx.clearRect(0, 0, 256, 256);

  const glow = ctx.createRadialGradient(128, 112, 12, 128, 112, 110);
  glow.addColorStop(0, 'rgba(255, 240, 150, 0.72)');
  glow.addColorStop(0.55, 'rgba(255, 214, 110, 0.25)');
  glow.addColorStop(1, 'rgba(255, 214, 110, 0.0)');
  ctx.fillStyle = glow;
  ctx.beginPath();
  ctx.arc(128, 112, 110, 0, Math.PI * 2);
  ctx.fill();

  // 四周放射灵感短光线
  ctx.lineCap = 'round';
  const rays = [
    [-Math.PI * 0.5, 86, 108],
    [-Math.PI * 0.78, 84, 104],
    [-Math.PI * 0.22, 84, 104],
    [-Math.PI * 0.96, 82, 100],
    [-Math.PI * 0.04, 82, 100]
  ];
  for (const [ang, r0, r1] of rays) {
    const x0 = 128 + Math.cos(ang) * r0;
    const y0 = 114 + Math.sin(ang) * r0;
    const x1 = 128 + Math.cos(ang) * r1;
    const y1 = 114 + Math.sin(ang) * r1;
    ctx.strokeStyle = '#7c5318';
    ctx.lineWidth = 12;
    ctx.beginPath(); ctx.moveTo(x0, y0); ctx.lineTo(x1, y1); ctx.stroke();
    ctx.strokeStyle = '#ffe57f';
    ctx.lineWidth = 6;
    ctx.beginPath(); ctx.moveTo(x0, y0); ctx.lineTo(x1, y1); ctx.stroke();
  }

  // 灯泡玻璃主体
  ctx.beginPath();
  ctx.arc(128, 112, 54, Math.PI * 0.75, Math.PI * 2.25);
  ctx.quadraticCurveTo(156, 162, 152, 178);
  ctx.lineTo(104, 178);
  ctx.quadraticCurveTo(100, 162, 90, 150);
  ctx.closePath();
  ctx.lineJoin = 'round';
  ctx.strokeStyle = '#6c4918';
  ctx.lineWidth = 12;
  ctx.stroke();

  const bulbGrad = ctx.createRadialGradient(114, 96, 8, 128, 116, 66);
  bulbGrad.addColorStop(0, '#fffef0');
  bulbGrad.addColorStop(0.5, '#ffe875');
  bulbGrad.addColorStop(1, '#ffbf47');
  ctx.fillStyle = bulbGrad;
  ctx.fill();

  // 灯丝弧线
  ctx.strokeStyle = '#b56e18';
  ctx.lineWidth = 6;
  ctx.beginPath();
  ctx.moveTo(116, 158);
  ctx.lineTo(116, 124);
  ctx.quadraticCurveTo(128, 110, 140, 124);
  ctx.lineTo(140, 158);
  ctx.stroke();

  // 金属灯头底座
  ctx.fillStyle = '#6c4918';
  ctx.beginPath();
  ctx.roundRect(102, 178, 52, 34, 10);
  ctx.fill();
  ctx.fillStyle = '#c8d0e0';
  ctx.beginPath();
  ctx.roundRect(107, 182, 42, 24, 7);
  ctx.fill();
  ctx.strokeStyle = '#8b95ad';
  ctx.lineWidth = 4;
  ctx.beginPath();
  ctx.moveTo(109, 194);
  ctx.lineTo(147, 194);
  ctx.stroke();

  // 玻璃高光
  ctx.fillStyle = 'rgba(255,255,255,0.85)';
  ctx.beginPath();
  ctx.ellipse(104, 92, 14, 7, -0.65, 0, Math.PI * 2);
  ctx.fill();

  return finalizeTexture(canvas);
}

// 6. 💦 淡蓝水滴汗珠（报错 / 慌张被拎起）
function createSweatTexture() {
  const { canvas, ctx } = makeCanvas(256);
  if (!ctx) return null;
  ctx.clearRect(0, 0, 256, 256);

  const glow = ctx.createRadialGradient(128, 142, 12, 128, 142, 102);
  glow.addColorStop(0, 'rgba(155, 224, 255, 0.50)');
  glow.addColorStop(1, 'rgba(155, 224, 255, 0.0)');
  ctx.fillStyle = glow;
  ctx.beginPath();
  ctx.arc(128, 142, 102, 0, Math.PI * 2);
  ctx.fill();

  // 主水滴轮廓
  ctx.beginPath();
  ctx.moveTo(128, 42);
  ctx.bezierCurveTo(164, 98, 192, 134, 192, 164);
  ctx.arc(128, 164, 64, 0, Math.PI, false);
  ctx.bezierCurveTo(64, 134, 92, 98, 128, 42);
  ctx.closePath();

  ctx.lineJoin = 'round';
  ctx.strokeStyle = '#2f5c87';
  ctx.lineWidth = 14;
  ctx.stroke();

  const dropGrad = ctx.createLinearGradient(88, 60, 170, 224);
  dropGrad.addColorStop(0, '#eefaff');
  dropGrad.addColorStop(0.45, '#99ddff');
  dropGrad.addColorStop(1, '#58b4f0');
  ctx.fillStyle = dropGrad;
  ctx.fill();

  // 月牙反光 + 顶部高光点
  ctx.fillStyle = 'rgba(255, 255, 255, 0.90)';
  ctx.beginPath();
  ctx.ellipse(104, 152, 13, 28, 0.25, 0, Math.PI * 2);
  ctx.fill();
  ctx.beginPath();
  ctx.arc(118, 114, 7, 0, Math.PI * 2);
  ctx.fill();

  return finalizeTexture(canvas);
}

// 7. 💢 珊瑚红青筋（客厅工作烦躁）
function createAngerTexture() {
  const { canvas, ctx } = makeCanvas(256);
  if (!ctx) return null;
  ctx.lineCap = 'round';
  // 四个朝外的弯角，先描深色边再填亮色
  for (const [color, width] of [['#8c2436', 34], ['#ff6b78', 20]]) {
    ctx.strokeStyle = color;
    ctx.lineWidth = width;
    for (let i = 0; i < 4; i++) {
      ctx.save();
      ctx.translate(128, 128);
      ctx.rotate(i * Math.PI / 2 + 0.2);
      ctx.beginPath();
      ctx.moveTo(24, 92);
      ctx.quadraticCurveTo(28, 28, 92, 24);
      ctx.stroke();
      ctx.restore();
    }
  }
  return finalizeTexture(canvas);
}

// 8. 头顶冒的热气（打游戏输了红温）
function createSteamTexture() {
  const { canvas, ctx } = makeCanvas(256);
  if (!ctx) return null;
  const puffs = [[92, 150, 46], [150, 158, 50], [122, 104, 52], [172, 112, 34]];
  for (const [color, grow] of [['#d9606a', 9], ['#fff1ef', 0]]) {
    ctx.fillStyle = color;
    for (const [x, y, r] of puffs) {
      ctx.beginPath();
      ctx.arc(x, y, r + grow, 0, Math.PI * 2);
      ctx.fill();
    }
  }
  return finalizeTexture(canvas);
}

const EMOTE_SPECS = {
  music: { count: 2, speed: 0.42, scaleMin: 0.11, scaleMax: 0.17, riseY: 0.28, swayX: 0.08, sideX: 0.24 },
  heart: { count: 3, speed: 0.62, scaleMin: 0.11, scaleMax: 0.18, riseY: 0.34, swayX: 0.10, sideX: 0.18 },
  sparkle: { count: 3, speed: 0.56, scaleMin: 0.12, scaleMax: 0.20, riseY: 0.30, swayX: 0.13, sideX: 0.22 },
  sleep: { count: 3, speed: 0.34, scaleMin: 0.11, scaleMax: 0.19, riseY: 0.34, swayX: 0.07, sideX: 0.20 },
  idea: { count: 1, speed: 0.55, scaleMin: 0.18, scaleMax: 0.22, riseY: 0.08, swayX: 0.02, sideX: 0.23 },
  sweat: { count: 2, speed: 0.64, scaleMin: 0.10, scaleMax: 0.14, riseY: -0.14, swayX: 0.03, sideX: 0.21 },
  anger: { count: 1, speed: 0.55, scaleMin: 0.13, scaleMax: 0.15, riseY: 0.0, swayX: 0.0, sideX: 0.17 },
  steam: { count: 4, speed: 1.15, scaleMin: 0.07, scaleMax: 0.17, riseY: 0.26, swayX: 0.03, sideX: 0.11 }
};

export function createEmoteFXController(scene) {
  const root = new THREE.Group();
  root.name = 'AnimeEmoteFXRoot';
  scene.add(root);

  const textures = {
    music: createMusicTexture(),
    heart: createHeartTexture(),
    sparkle: createSparkleTexture(),
    sleep: createSleepCloudTexture(),
    idea: createIdeaTexture(),
    sweat: createSweatTexture(),
    anger: createAngerTexture(),
    steam: createSteamTexture()
  };

  const pools = {};
  for (const [kind, spec] of Object.entries(EMOTE_SPECS)) {
    const tex = textures[kind];
    const items = [];
    for (let i = 0; i < spec.count; i++) {
      const mat = new THREE.SpriteMaterial({
        map: tex,
        transparent: true,
        opacity: 0.0,
        depthWrite: false,
        depthTest: true
      });
      const sp = new THREE.Sprite(mat);
      sp.visible = false;
      sp.renderOrder = 22;
      sp.castShadow = false;
      sp.receiveShadow = false;
      sp.userData.shadowRole = 'none';
      root.add(sp);
      items.push({ sp, offset: i / spec.count });
    }
    pools[kind] = items;
  }

  let burstKind = null;
  let burstUntil = -1.0;
  let burstStartedAt = 0.0;
  let lastActiveKind = null;
  const headWorld = new THREE.Vector3();
  const camRight = new THREE.Vector3(1, 0, 0);
  const camForward = new THREE.Vector3(0, 0, -1);

  function triggerBurst(kind, simTime, durationSec = 2.2) {
    if (!pools[kind]) return;
    burstKind = kind;
    burstStartedAt = simTime;
    burstUntil = simTime + Math.max(0.4, durationSec);
  }

  function resolveActiveKind(simTime, state, inRoom) {
    if (burstKind && simTime < burstUntil) {
      return burstKind;
    }
    burstKind = null;
    // 聊天情绪期间只飘它自己的漫符，避免生气时头顶还在飘音符
    if (state.chatEmotionKey) return null;

    if (state.pettingGlow > 0.16) return 'heart';
    if (state.isGrabbed || state.locomotionState === 'dragged' || state.dropPhase) return 'sweat';

    if (inRoom && state.roomPose && state.roomPose.active) {
      const rp = state.roomPose;
      if (rp.phase !== 'idle') return null;
      switch (rp.activity) {
        case 'sofa_nap':
          return 'sleep';
        case 'celebrating':
        case 'bedroom_mirror':
          return 'sparkle';
        case 'apologizing':
          return 'sweat';
        case 'desk_coding':
        case 'desk_thinking':
          if (rp.gameLoseT >= 0.0) return 'steam';
          if (rp.gameRound && rp.gameRound.kind === 'cheer') return 'sparkle';
          if (rp.gameRound && rp.gameRound.kind === 'sad') return 'sweat';
          if (rp.isGaming) return null;
          if (rp.deskSurge > 0.2) return 'anger';
          return rp.activity === 'desk_thinking' ? 'idea' : null;
        case 'sofa_sit':
        case 'rug_stretch':
          return 'music';
        default:
          return null;
      }
    }

    // 桌面悬浮态：若口袋沙发正在播内置 sleepZ，避免重复绘制 sleep
    if (state.isSleepy && state.locomotionState !== 'loungeNap') return 'sleep';
    if (state.currentMood === 'celebrating' && !state.celebratingHandDropped) return 'sparkle';
    if (state.currentMood === 'apologizing') return 'sweat';
    if (state.currentMood === 'thinking') return 'idea';
    if (state.locomotionState === 'loungeSit' || state.locomotionState === 'stretch') return 'music';
    return null;
  }

  function hideAllExcept(activeKind) {
    for (const [kind, items] of Object.entries(pools)) {
      if (kind === activeKind) continue;
      for (const item of items) {
        item.sp.visible = false;
      }
    }
  }

  function update(dtSec, simTime, { vrm, state, inRoom, rendererCtx }) {
    const activeKind = resolveActiveKind(simTime, state, inRoom);
    lastActiveKind = activeKind;
    hideAllExcept(activeKind);
    if (!activeKind || !vrm || !vrm.humanoid) return;

    const headNode = vrm.humanoid.getRawBoneNode('head');
    if (headNode) {
      headNode.getWorldPosition(headWorld);
    } else if (rendererCtx && rendererCtx.avatarNavRoot) {
      headWorld.copy(rendererCtx.avatarNavRoot.position);
      headWorld.y += 1.38;
    } else {
      headWorld.set(0, 1.38, 0);
    }

    const spec = EMOTE_SPECS[activeKind];
    const items = pools[activeKind];
    const camScale = inRoom ? 1.0 : 0.88;
    const isBurst = (burstKind === activeKind && simTime < burstUntil);

    // 提取相机水平右向量，保证无论角色面朝沙发/书桌/窗边，漫符始终落在画面中额角外侧与头顶，绝不挡脸
    if (rendererCtx && rendererCtx.camera) {
      const m = rendererCtx.camera.matrixWorld.elements;
      camRight.set(m[0], 0, m[2]);
      if (camRight.lengthSq() > 1e-6) camRight.normalize();
      else camRight.set(1, 0, 0);
      camForward.set(m[8], 0, m[10]); // 指向相机方向
      if (camForward.lengthSq() > 1e-6) camForward.normalize();
      else camForward.set(0, 0, 1);
    } else {
      camRight.set(1, 0, 0);
      camForward.set(0, 0, 1);
    }

    const setEmotePos = (sp, rightDist, upDist, towardCam = 0.08) => {
      sp.position.set(
        headWorld.x + camRight.x * rightDist + camForward.x * towardCam,
        headWorld.y + upDist,
        headWorld.z + camRight.z * rightDist + camForward.z * towardCam
      );
    };

    for (let i = 0; i < items.length; i++) {
      const item = items[i];
      const sp = item.sp;
      sp.visible = true;

      if (activeKind === 'idea') {
        // 灵感灯泡悬停于头顶右上方，柔和脉冲呼吸发光
        const bob = Math.sin(simTime * 3.2) * 0.025;
        const pulse = 1.0 + Math.sin(simTime * 5.0) * 0.08;
        setEmotePos(sp, spec.sideX * camScale, (0.28 + bob) * camScale, 0.06);
        const s = spec.scaleMin * pulse * camScale;
        sp.scale.set(s, s, 1);
        sp.material.opacity = 0.94;
      } else if (activeKind === 'anger') {
        // 青筋贴在额角外侧，一跳一跳
        setEmotePos(sp, spec.sideX * camScale, 0.20 * camScale, 0.10);
        const s = (spec.scaleMin + Math.max(0, Math.sin(simTime * 9.0)) * (spec.scaleMax - spec.scaleMin)) * camScale;
        sp.scale.set(s, s, 1);
        sp.material.opacity = 0.96;
      } else if (activeKind === 'sweat') {
        // 汗珠自太阳穴外侧轻盈滑落，完全避开脸部五官
        const cyc = (simTime * spec.speed + item.offset) % 1.0;
        setEmotePos(
          sp,
          (spec.sideX + 0.04 + i * 0.065) * camScale,
          (0.14 + cyc * spec.riseY) * camScale,
          0.08
        );
        const s = (spec.scaleMin + (1.0 - cyc) * (spec.scaleMax - spec.scaleMin)) * camScale;
        sp.scale.set(s, s, 1);
        sp.material.opacity = Math.sin(cyc * Math.PI) * 0.95;
      } else {
        // 上升飘浮类（♪ / ❤ / ✦ / 云朵 zZ）
        const tBase = isBurst ? (simTime - burstStartedAt) : simTime;
        const cyc = (tBase * spec.speed + item.offset) % 1.0;
        const sideSign = (activeKind === 'sparkle' || activeKind === 'heart' || activeKind === 'steam')
          ? (i % 2 === 0 ? 1.0 : -1.0)
          : 1.0;
        const baseRight = sideSign * (spec.sideX + (i === 2 ? 0.06 : 0.0));
        const sway = Math.sin(cyc * Math.PI * 2.0 + item.offset * 6.0) * spec.swayX;
        setEmotePos(
          sp,
          (baseRight + sway) * camScale,
          (0.22 + cyc * spec.riseY) * camScale,
          0.06
        );
        const s = (spec.scaleMin + cyc * (spec.scaleMax - spec.scaleMin)) * camScale;
        sp.scale.set(s, s, 1);
        let alpha = Math.sin(cyc * Math.PI) * 0.96;
        if (isBurst) {
          const remain = Math.max(0, burstUntil - simTime);
          if (remain < 0.35) alpha *= (remain / 0.35);
        }
        sp.material.opacity = Math.max(0.0, Math.min(1.0, alpha));
      }
    }
  }

  return {
    root,
    triggerBurst,
    update,
    getActiveKind: () => lastActiveKind
  };
}
