// 客厅手绘贴图：猫脸地毯、照片墙图集、小电视画面
import * as THREE from 'three';

const TAU = Math.PI * 2;

function paint(w, h, draw) {
  const canvas = document.createElement('canvas');
  canvas.width = w;
  canvas.height = h;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  draw(ctx);
  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.anisotropy = 4;
  return tex;
}

function ellipse(ctx, x, y, rx, ry, color, rot = 0) {
  ctx.fillStyle = color;
  ctx.beginPath();
  ctx.ellipse(x, y, rx, ry, rot, 0, TAU);
  ctx.fill();
}

function stroke(ctx, color, width, draw) {
  ctx.strokeStyle = color;
  ctx.lineWidth = width;
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  ctx.beginPath();
  draw();
  ctx.stroke();
}

/** 整块地毯是一张眯眼笑的大猫脸（耳朵朝窗户） */
export function createCatFaceRugTexture() {
  return paint(768, 560, (ctx) => {
    const head = (grow, color) => {
      ctx.fillStyle = color;
      ctx.strokeStyle = color;
      ctx.lineWidth = 40 + grow * 2;
      ctx.lineJoin = 'round';
      for (const s of [-1, 1]) {
        ctx.beginPath();
        ctx.moveTo(384 + s * 285, 240);
        ctx.lineTo(384 + s * 268, 52);
        ctx.lineTo(384 + s * 110, 150);
        ctx.closePath();
        ctx.fill();
        ctx.stroke();
      }
      ellipse(ctx, 384, 322, 338 + grow, 200 + grow, color);
    };
    head(24, '#e7a877');
    head(12, '#fff3e2');
    head(0, '#fbe3c8');
    for (const s of [-1, 1]) {
      ctx.fillStyle = '#f6b9a4';
      ctx.beginPath();
      ctx.moveTo(384 + s * 256, 190);
      ctx.lineTo(384 + s * 252, 88);
      ctx.lineTo(384 + s * 162, 146);
      ctx.closePath();
      ctx.fill();
      ellipse(ctx, 384 + s * 212, 372, 52, 30, '#f7b9a8');
      stroke(ctx, '#8a5f4b', 13, () => {
        ctx.arc(384 + s * 132, 322, 40, Math.PI * 1.12, Math.PI * 1.88);
      });
      stroke(ctx, '#8a5f4b', 10, () => ctx.arc(384 + s * 24, 372, 24, Math.PI * 0.08, Math.PI * 0.95));
      for (const [y, dy] of [[338, -12], [376, 6]]) {
        stroke(ctx, '#d99c70', 7, () => {
          ctx.moveTo(384 + s * 268, y);
          ctx.lineTo(384 + s * 322, y + dy);
        });
      }
    }
    ellipse(ctx, 384, 358, 17, 12, '#e98a86');
    // 额头虎斑
    for (const [x, len] of [[-46, 44], [0, 62], [46, 44]]) {
      stroke(ctx, '#eab585', 19, () => {
        ctx.moveTo(384 + x, 152);
        ctx.lineTo(384 + x * 0.86, 152 + len);
      });
    }
    // 绒毛短笔触
    for (let i = 0; i < 620; i++) {
      const a = i * 2.39996;
      const r = Math.sqrt(i / 620);
      const x = 384 + Math.cos(a) * r * 326;
      const y = 322 + Math.sin(a) * r * 190;
      stroke(ctx, i % 2 ? 'rgba(255,255,255,0.22)' : 'rgba(206,150,110,0.13)', 2, () => {
        ctx.moveTo(x, y);
        ctx.lineTo(x + 3, y + 10);
      });
    }
  });
}

export const PHOTO_COLS = 5;
export const PHOTO_ROWS = 2;

function catFace(ctx, x, y, r, fur, dark, sleepy) {
  ctx.fillStyle = fur;
  for (const s of [-1, 1]) {
    ctx.beginPath();
    ctx.moveTo(x + s * r * 0.95, y - r * 0.1);
    ctx.lineTo(x + s * r * 0.82, y - r * 1.35);
    ctx.lineTo(x + s * r * 0.15, y - r * 0.8);
    ctx.fill();
  }
  ellipse(ctx, x, y, r, r * 0.86, fur);
  for (const s of [-1, 1]) {
    if (sleepy) stroke(ctx, dark, r * 0.08, () => ctx.arc(x + s * r * 0.42, y - r * 0.02, r * 0.17, 0.2, Math.PI - 0.2));
    else {
      ellipse(ctx, x + s * r * 0.42, y, r * 0.13, r * 0.18, dark);
      ellipse(ctx, x + s * r * 0.42 + r * 0.04, y - r * 0.06, r * 0.045, r * 0.05, '#ffffff');
    }
    ellipse(ctx, x + s * r * 0.64, y + r * 0.28, r * 0.16, r * 0.09, '#f7a9a9');
  }
  ellipse(ctx, x, y + r * 0.2, r * 0.08, r * 0.055, '#ec8590');
}

/** 照片图集（5×2 格，每格 160×200）：她的小日常 */
export function createPhotoAtlasTexture() {
  return paint(800, 400, (ctx) => {
    const cell = (i, top, bottom, draw) => {
      ctx.save();
      ctx.translate((i % 5) * 160, Math.floor(i / 5) * 200);
      ctx.beginPath();
      ctx.rect(0, 0, 160, 200);
      ctx.clip();
      const g = ctx.createLinearGradient(0, 0, 0, 200);
      g.addColorStop(0, top);
      g.addColorStop(1, bottom);
      ctx.fillStyle = g;
      ctx.fillRect(0, 0, 160, 200);
      draw();
      ctx.restore();
    };
    // 1 橘猫证件照
    cell(0, '#bfe0cf', '#dff0e2', () => {
      ellipse(ctx, 80, 206, 54, 62, '#f3b072');
      catFace(ctx, 80, 108, 46, '#f7bd83', '#5b3f36');
    });
    // 2 海边日落
    cell(1, '#ffb989', '#ffe0b0', () => {
      ellipse(ctx, 80, 112, 32, 32, '#fff3c9');
      ctx.fillStyle = '#6fa9c4';
      ctx.fillRect(0, 118, 160, 82);
      for (let i = 0; i < 6; i++) ellipse(ctx, 80 + (i % 2 ? 9 : -9), 128 + i * 11, 30 - i * 3, 2.6, '#ffe9bd');
    });
    // 3 两只猫看月亮
    cell(2, '#4d5a94', '#a48fc9', () => {
      ellipse(ctx, 112, 54, 25, 25, '#fff0bd');
      for (let i = 0; i < 12; i++) ellipse(ctx, (i * 53) % 156, (i * 31) % 104, 1.7, 1.7, '#fff8dc');
      ellipse(ctx, 80, 208, 112, 48, '#39406f');
      for (const [x, c] of [[54, '#262b52'], [100, '#262b52']]) {
        ellipse(ctx, x, 150, 18, 28, c);
        ellipse(ctx, x, 118, 15, 14, c);
        for (const s of [-1, 1]) { ctx.beginPath(); ctx.moveTo(x + s * 14, 115); ctx.lineTo(x + s * 11, 93); ctx.lineTo(x + s * 2, 107); ctx.fill(); }
      }
    });
    // 4 草莓蛋糕
    cell(3, '#ffe9da', '#ffd9d3', () => {
      ellipse(ctx, 80, 160, 60, 11, '#d6e6d2');
      ctx.fillStyle = '#f8cf9f';
      ctx.fillRect(36, 104, 88, 52);
      ctx.fillStyle = '#fffaf2';
      ctx.fillRect(36, 124, 88, 11);
      for (let i = 0; i < 5; i++) ellipse(ctx, 44 + i * 18, 105, 11, 11, '#fffaf2');
      ellipse(ctx, 80, 80, 17, 19, '#ea5a68');
      ellipse(ctx, 80, 63, 13, 5, '#79b98a');
    });
    // 5 猫爪合影
    cell(4, '#f7d3a8', '#fbe8c9', () => {
      ellipse(ctx, 80, 118, 50, 50, '#fffaf0');
      ellipse(ctx, 80, 132, 24, 19, '#f39a94');
      for (const [x, y] of [[48, 106], [68, 90], [92, 90], [112, 106]]) ellipse(ctx, x, y, 9, 12, '#f39a94');
    });
    // 6 樱花树
    cell(5, '#bfdff0', '#e7f3ea', () => {
      ellipse(ctx, 80, 206, 120, 36, '#a9cf97');
      stroke(ctx, '#8b6350', 12, () => { ctx.moveTo(80, 176); ctx.quadraticCurveTo(76, 130, 88, 92); });
      for (let i = 0; i < 26; i++) ellipse(ctx, 80 + Math.cos(i * 2.4) * (12 + i * 1.8), 76 + Math.sin(i * 2.4) * (8 + i * 1.25), 15, 13, i % 3 ? '#f9bccb' : '#ffd9e1');
      for (let i = 0; i < 9; i++) ellipse(ctx, (i * 47) % 158, 130 + (i * 23) % 60, 3, 2, '#f7a8bd');
    });
    // 7 睡着的白猫
    cell(6, '#f3c4a9', '#e9ab93', () => {
      ellipse(ctx, 80, 164, 72, 26, '#fff1df');
      ellipse(ctx, 92, 138, 50, 29, '#fffdf8');
      catFace(ctx, 54, 132, 28, '#fffdf8', '#6b5148', true);
      stroke(ctx, '#fffdf8', 13, () => { ctx.moveTo(136, 148); ctx.quadraticCurveTo(140, 176, 88, 166); });
    });
    // 8 热气球
    cell(7, '#9fcfe8', '#f3f0dc', () => {
      for (const [x, y] of [[30, 150], [122, 46], [128, 168]]) for (const d of [-14, 0, 14]) ellipse(ctx, x + d, y - (d ? 0 : 6), 15, 10, '#ffffff');
      ellipse(ctx, 78, 84, 42, 47, '#f2a474');
      ellipse(ctx, 78, 84, 22, 47, '#fff2d6');
      ellipse(ctx, 78, 84, 7, 47, '#f2a474');
      ctx.fillStyle = '#a4714f';
      ctx.fillRect(66, 146, 24, 17);
      stroke(ctx, '#a4714f', 2, () => { ctx.moveTo(58, 125); ctx.lineTo(67, 146); ctx.moveTo(98, 125); ctx.lineTo(89, 146); });
    });
    // 9 黑猫举小鱼
    cell(8, '#ffe2a6', '#ffd08a', () => {
      ellipse(ctx, 80, 208, 46, 58, '#4b4358');
      catFace(ctx, 80, 122, 39, '#544b64', '#ffe9a0');
      ellipse(ctx, 80, 48, 29, 13, '#7fb6d2');
      ctx.beginPath(); ctx.moveTo(104, 48); ctx.lineTo(126, 34); ctx.lineTo(126, 62); ctx.fill();
      ellipse(ctx, 62, 45, 3, 3, '#33415a');
    });
    // 10 小房子
    cell(9, '#8fa4d8', '#f9cdb4', () => {
      ellipse(ctx, 80, 204, 116, 40, '#8dbb93');
      ctx.fillStyle = '#fff3df';
      ctx.fillRect(46, 106, 68, 62);
      ctx.fillStyle = '#dc8a6a';
      ctx.beginPath(); ctx.moveTo(34, 110); ctx.lineTo(80, 64); ctx.lineTo(126, 110); ctx.fill();
      ctx.fillStyle = '#ffd98a';
      ctx.fillRect(56, 120, 18, 18);
      ctx.fillStyle = '#a4714f';
      ctx.fillRect(84, 130, 19, 38);
    });
  });
}

/** 小电视画面：像素小猫追小鱼 */
export function createTvScreenTexture() {
  return paint(256, 176, (ctx) => {
    ctx.fillStyle = '#7cc6d8';
    ctx.fillRect(0, 0, 256, 176);
    ctx.fillStyle = '#fff6d8';
    for (const [x, y] of [[30, 28], [150, 18], [206, 46]]) { ctx.fillRect(x, y, 40, 10); ctx.fillRect(x + 8, y - 8, 22, 8); }
    ctx.fillStyle = '#7dbb7a';
    ctx.fillRect(0, 136, 256, 40);
    ctx.fillStyle = '#d99a63';
    ctx.fillRect(0, 148, 256, 28);
    const px = (map, x, y, s, colors) => map.forEach((row, j) => [...row].forEach((k, i) => {
      if (colors[k]) { ctx.fillStyle = colors[k]; ctx.fillRect(x + i * s, y + j * s, s, s); }
    }));
    px(['a...a...', 'aa.aa...', 'aaaaa..a', 'abaBa..a', 'aaaaaaaa', '.aaaaaa.', '.aaaaaa.', '.a.a.a..'], 42, 80, 7, { a: '#fff4e4', b: '#4a3b4f', B: '#4a3b4f' });
    px(['..ff..f', '.ffffff', 'fkfffff', '.ffffff', '..ff..f'], 160, 88, 6, { f: '#f39a63', k: '#4a3b4f' });
    ctx.fillStyle = '#ffffff';
    ctx.font = 'bold 18px monospace';
    ctx.fillText('SCORE 0520', 12, 26);
  });
}

/** 炉火映在地板上的柔光斑 */
export function createHearthGlowTexture() {
  return paint(128, 128, (ctx) => {
    const g = ctx.createRadialGradient(24, 64, 4, 40, 64, 64);
    g.addColorStop(0, 'rgba(255,255,255,1)');
    g.addColorStop(0.45, 'rgba(255,255,255,0.38)');
    g.addColorStop(1, 'rgba(255,255,255,0)');
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, 128, 128);
  });
}
