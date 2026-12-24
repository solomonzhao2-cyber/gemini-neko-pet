#!/usr/bin/env python3
"""离线清洗 CMU Mocap VRMA 动捕脚本（纯 Python 标准库，仅输出到本地 Application Support 不入 Git）。

归属声明 (LicenseRef-CMU-Mocap，严禁误标 CC0)：
  The data used in this project was obtained from mocap.cs.cmu.edu.
  The database was created with funding from NSF EIA-0196217.

强制清洗步骤：
1. 精华段裁剪 + 重建 glTF bufferView / accessor / min / max；
2. 首帧 hips yaw 归零正对 +Z（整段左乘反向 yaw 四元数）；
3. 四元数同半球符号对齐 + 低通降噪滤波 + 剥离 XZ 位移 + hips.y 下限防穿地板；
4. 循环动作支持首尾同半球 SLERP 平滑闭合；一次性动作保留完整收尾交由运行时 0.30s crossfade。
"""
import argparse
import copy
import json
import math
import struct
from pathlib import Path

DEFAULT_RAW_DIR = Path.home() / "Library/Application Support/GeminiNekoPet/vrm/animations/raw_cmu"
DEFAULT_OUT_DIR = Path.home() / "Library/Application Support/GeminiNekoPet/vrm/animations"

CLEAN_SPECS = [
    {
        "src": "141_13.vrma",
        "dst": "Stretch_Yawn.vrma",
        "start_s": 0.0,
        "end_s": None,
        "loop": False,
        "smooth_passes": 2,
        "min_hips_y": 0.86,
        "desc": "CMU 141_13 Stretch & Yawn (LicenseRef-CMU-Mocap, NSF EIA-0196217)",
    },
    {
        "src": "141_16.vrma",
        "dst": "Wave_Hello.vrma",
        "start_s": 0.0,
        "end_s": None,
        "loop": False,
        "smooth_passes": 2,
        "min_hips_y": 0.86,
        "desc": "CMU 141_16 Wave Hello (LicenseRef-CMU-Mocap, NSF EIA-0196217)",
    },
    {
        "src": "142_08.vrma",
        "dst": "Happy_Cheer.vrma",
        "start_s": 11.3,
        "end_s": 14.5,
        "loop": False,
        "smooth_passes": 2,
        "min_hips_y": 0.86,
        "desc": "CMU 142_08 Happy Cheer 3.2s highlight (LicenseRef-CMU-Mocap, NSF EIA-0196217)",
    },
]


# =============================================================================
# 四元数工具 (x, y, z, w)
# =============================================================================
def q_norm(q):
    x, y, z, w = q
    if not (math.isfinite(x) and math.isfinite(y) and math.isfinite(z) and math.isfinite(w)):
        return (0.0, 0.0, 0.0, 1.0)
    l = math.sqrt(x * x + y * y + z * z + w * w)
    if l < 1e-10 or not math.isfinite(l):
        return (0.0, 0.0, 0.0, 1.0)
    inv = 1.0 / l
    return (x * inv, y * inv, z * inv, w * inv)


def q_mul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def q_from_axis_y(rad: float):
    h = rad * 0.5
    return (0.0, math.sin(h), 0.0, math.cos(h))


def q_dot(a, b) -> float:
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3]


def q_slerp(a, b, t: float):
    d = q_dot(a, b)
    if d < 0.0:
        b = (-b[0], -b[1], -b[2], -b[3])
        d = -d
    if d > 0.9995:
        return q_norm((
            a[0] + (b[0] - a[0]) * t,
            a[1] + (b[1] - a[1]) * t,
            a[2] + (b[2] - a[2]) * t,
            a[3] + (b[3] - a[3]) * t,
        ))
    theta = math.acos(max(-1.0, min(1.0, d)))
    sin_t = math.sin(theta)
    w0 = math.sin((1.0 - t) * theta) / sin_t
    w1 = math.sin(t * theta) / sin_t
    return q_norm((
        a[0] * w0 + b[0] * w1,
        a[1] * w0 + b[1] * w1,
        a[2] * w0 + b[2] * w1,
        a[3] * w0 + b[3] * w1,
    ))


def align_hemisphere(qs):
    if not qs:
        return qs
    out = [q_norm(qs[0])]
    for i in range(1, len(qs)):
        cur = q_norm(qs[i])
        if q_dot(out[-1], cur) < 0.0:
            cur = (-cur[0], -cur[1], -cur[2], -cur[3])
        out.append(cur)
    return out


def smooth_quats(qs, passes: int = 2):
    """低通高斯核 [0.25, 0.5, 0.25] 降噪滤波，保留首尾关键姿态连续性。"""
    if len(qs) < 3 or passes <= 0:
        return align_hemisphere(qs)
    cur = align_hemisphere(qs)
    for _ in range(passes):
        nxt = [cur[0]]
        for i in range(1, len(cur) - 1):
            a, b, c = cur[i - 1], cur[i], cur[i + 1]
            nxt.append(q_norm((
                0.25 * a[0] + 0.5 * b[0] + 0.25 * c[0],
                0.25 * a[1] + 0.5 * b[1] + 0.25 * c[1],
                0.25 * a[2] + 0.5 * b[2] + 0.25 * c[2],
                0.25 * a[3] + 0.5 * b[3] + 0.25 * c[3],
            )))
        nxt.append(cur[-1])
        cur = align_hemisphere(nxt)
    return cur


def close_loop_quats(qs, blend_frames: int = 6):
    if len(qs) < blend_frames * 2 + 2:
        return qs
    out = align_hemisphere(qs)
    first = out[0]
    for k in range(blend_frames):
        idx = len(out) - blend_frames + k
        t = (k + 1) / float(blend_frames)
        out[idx] = q_slerp(out[idx], first, t)
    return align_hemisphere(out)


def extract_yaw(q) -> float:
    x, y, z, w = q_norm(q)
    return math.atan2(2.0 * (w * y + x * z), 1.0 - 2.0 * (y * y + z * z))


# =============================================================================
# GLB 读写与重建
# =============================================================================
def load_glb(path: Path):
    data = path.read_bytes()
    if len(data) < 20 or struct.unpack_from("<I", data, 0)[0] != 0x46546C67:
        raise ValueError(f"非有效 GLB/VRMA 文件: {path}")
    off = 12
    gltf, bin_chunk = None, b""
    while off < len(data):
        clen, ctype = struct.unpack_from("<II", data, off)
        off += 8
        chunk = data[off : off + clen]
        off += clen
        if ctype == 0x4E4F534A:
            gltf = json.loads(chunk.decode("utf-8"))
        elif ctype == 0x004E4942:
            bin_chunk = chunk
    return gltf, bin_chunk


def save_glb(path: Path, gltf: dict, bin_buf: bytearray):
    while len(bin_buf) % 4 != 0:
        bin_buf.append(0)
    gltf["buffers"] = [{"byteLength": len(bin_buf)}]
    jbytes = bytearray(json.dumps(gltf, separators=(",", ":"), ensure_ascii=False, allow_nan=False).encode("utf-8"))
    while len(jbytes) % 4 != 0:
        jbytes.append(0x20)
    total = 12 + 8 + len(jbytes) + 8 + len(bin_buf)
    out = bytearray()
    out += struct.pack("<III", 0x46546C67, 2, total)
    out += struct.pack("<II", len(jbytes), 0x4E4F534A) + jbytes
    out += struct.pack("<II", len(bin_buf), 0x004E4942) + bin_buf
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_bytes(out)
    tmp.replace(path)


def read_acc(gltf, bin_chunk, idx):
    acc = gltf["accessors"][idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    base = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    ctype = acc["componentType"]
    norm = bool(acc.get("normalized", False))
    ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
    c_map = {
        5120: ("b", 1, 127.0),
        5121: ("B", 1, 255.0),
        5122: ("h", 2, 32767.0),
        5123: ("H", 2, 65535.0),
        5125: ("I", 4, 1.0),
        5126: ("f", 4, 1.0),
    }
    ch_code, c_size, div = c_map[ctype]
    fmt = "<" + ch_code * ncomp
    step = bv.get("byteStride") or (c_size * ncomp)
    out = []
    for i in range(acc["count"]):
        raw = struct.unpack_from(fmt, bin_chunk, base + i * step)
        if norm and ctype in (5120, 5121, 5122, 5123):
            if ctype in (5120, 5122):
                out.append(tuple(max(-1.0, v / div) for v in raw))
            else:
                out.append(tuple(v / div for v in raw))
        else:
            out.append(tuple(float(v) for v in raw))
    return out


def clean_one(src_path: Path, dst_path: Path, spec: dict):
    gltf, bin_chunk = load_glb(src_path)
    anim = gltf["animations"][0]
    vrma_bones = gltf["extensions"]["VRMC_vrm_animation"]["humanoid"]["humanBones"]
    hips_node = vrma_bones["hips"]["node"]

    # 先读取全部轨道原始采样
    raw_channels = []
    for ch in anim["channels"]:
        smp = anim["samplers"][ch["sampler"]]
        ts = [x[0] for x in read_acc(gltf, bin_chunk, smp["input"])]
        vals = read_acc(gltf, bin_chunk, smp["output"])
        raw_channels.append((ch, smp.get("interpolation", "LINEAR"), ts, vals))

    t_start = float(spec.get("start_s") or 0.0)
    t_end_cfg = spec.get("end_s")

    # 找到裁剪区间内首帧 hips 旋转并求反向 yaw 归零四元数（正对 +Z）
    yaw_zero_rad = 0.0
    for ch, _, ts, vals in raw_channels:
        if ch["target"]["node"] == hips_node and ch["target"]["path"] == "rotation":
            idx0 = 0
            for i, t in enumerate(ts):
                if t >= t_start - 1e-4:
                    idx0 = i
                    break
            yaw_zero_rad = -extract_yaw(vals[idx0])
            break
    q_yaw_fix = q_from_axis_y(yaw_zero_rad)

    new_bin = bytearray()
    new_bvs = []
    new_accs = []
    new_samplers = []
    new_channels = []

    def append_accessor(values, acc_type: str):
        while len(new_bin) % 4 != 0:
            new_bin.append(0)
        offset = len(new_bin)
        if acc_type == "SCALAR":
            for v in values:
                new_bin.extend(struct.pack("<f", float(v)))
            mn = [float(min(values))]
            mx = [float(max(values))]
        elif acc_type == "VEC3":
            for v in values:
                new_bin.extend(struct.pack("<fff", float(v[0]), float(v[1]), float(v[2])))
            mn = [float(min(v[c] for v in values)) for c in range(3)]
            mx = [float(max(v[c] for v in values)) for c in range(3)]
        elif acc_type == "VEC4":
            for v in values:
                new_bin.extend(struct.pack("<ffff", float(v[0]), float(v[1]), float(v[2]), float(v[3])))
            mn = [float(min(v[c] for v in values)) for c in range(4)]
            mx = [float(max(v[c] for v in values)) for c in range(4)]
        else:
            raise ValueError(acc_type)
        bv_idx = len(new_bvs)
        new_bvs.append({"buffer": 0, "byteOffset": offset, "byteLength": len(new_bin) - offset})
        acc_idx = len(new_accs)
        new_accs.append({
            "bufferView": bv_idx,
            "componentType": 5126,
            "count": len(values),
            "type": acc_type,
            "min": mn,
            "max": mx,
        })
        return acc_idx

    out_dur = 0.0
    min_hips_y = float(spec.get("min_hips_y", 0.86))
    passes = int(spec.get("smooth_passes", 2))
    is_loop = bool(spec.get("loop", False))

    for ch, interp, ts, vals in raw_channels:
        t_end = float(t_end_cfg) if t_end_cfg is not None else ts[-1]
        sel_ts = []
        sel_vals = []
        for t, v in zip(ts, vals):
            if t >= t_start - 1e-4 and t <= t_end + 1e-4:
                sel_ts.append(t)
                sel_vals.append(v)
        if len(sel_ts) < 2:
            sel_ts = ts[:2]
            sel_vals = vals[:2]
        base_t = sel_ts[0]
        sel_ts = [round(t - base_t, 5) for t in sel_ts]
        out_dur = max(out_dur, sel_ts[-1])

        node_idx = ch["target"]["node"]
        path = ch["target"]["path"]
        if path == "rotation":
            qs = align_hemisphere(sel_vals)
            if node_idx == hips_node:
                qs = [q_norm(q_mul(q_yaw_fix, q)) for q in qs]
            qs = smooth_quats(qs, passes=passes)
            if is_loop:
                qs = close_loop_quats(qs)
            in_acc = append_accessor(sel_ts, "SCALAR")
            out_acc = append_accessor(qs, "VEC4")
        elif path == "translation":
            # 剥离 XZ 水平漂移，仅保留垂直重心起伏并钳制下限防穿地板（过滤原始 NaN）
            ys = []
            last_y = min_hips_y
            for v in sel_vals:
                yv = float(v[1])
                if not math.isfinite(yv):
                    yv = last_y
                yv = max(min_hips_y, yv)
                ys.append(yv)
                last_y = yv
            if len(ys) >= 3:
                for _ in range(passes):
                    ys = [ys[0]] + [0.25 * ys[i - 1] + 0.5 * ys[i] + 0.25 * ys[i + 1] for i in range(1, len(ys) - 1)] + [ys[-1]]
            vecs = [(0.0, y, 0.0) for y in ys]
            in_acc = append_accessor(sel_ts, "SCALAR")
            out_acc = append_accessor(vecs, "VEC3")
        else:
            continue

        smp_idx = len(new_samplers)
        new_samplers.append({"input": in_acc, "interpolation": interp, "output": out_acc})
        new_channels.append({"sampler": smp_idx, "target": copy.deepcopy(ch["target"])})

    out_gltf = copy.deepcopy(gltf)
    out_gltf["bufferViews"] = new_bvs
    out_gltf["accessors"] = new_accs
    out_gltf["animations"] = [{
        "name": dst_path.stem,
        "channels": new_channels,
        "samplers": new_samplers,
    }]
    out_gltf.setdefault("asset", {})["copyright"] = spec["desc"]

    save_glb(dst_path, out_gltf, new_bin)
    print(
        f"[clean_vrma] {src_path.name} -> {dst_path.name} | dur={out_dur:.2f}s | "
        f"yaw_fix={math.degrees(yaw_zero_rad):+.1f}deg | channels={len(new_channels)} | size={dst_path.stat().st_size}B"
    )


def main():
    parser = argparse.ArgumentParser(description="离线清洗 CMU Mocap VRMA 动捕文件")
    parser.add_argument("--raw-dir", type=Path, default=DEFAULT_RAW_DIR)
    parser.add_argument("--out-dir", type=Path, default=DEFAULT_OUT_DIR)
    args = parser.parse_args()

    for spec in CLEAN_SPECS:
        src = args.raw_dir / spec["src"]
        if not src.exists():
            print(f"[clean_vrma] 跳过缺失源文件: {src}")
            continue
        clean_one(src, args.out_dir / spec["dst"], spec)


if __name__ == "__main__":
    main()
