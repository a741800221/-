# -*- coding: utf-8 -*-
"""PP-OCR 参考管线:用自写前后处理(可移植到 Dart)跑 det+rec,对拍 RapidOCR。
det: resize(min=736,/32)+归一化 → sigmoid图 → 阈值+BFS连通域+轴对齐框 → 裁剪
rec: resize 48xW + (/255-0.5)/0.5 → softmax → CTC贪心 + 字典
连通域用 BFS(纯算法,不用 opencv),便于 1:1 港到 Dart。"""
import sys, io, os, math
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8')
import numpy as np
from PIL import Image
import onnxruntime as ort
import rapidocr_onnxruntime as R

BASE = os.path.dirname(R.__file__)
DET = ort.InferenceSession(os.path.join(BASE, 'models', 'ch_PP-OCRv3_det_infer.onnx'))
REC = ort.InferenceSession(os.path.join(BASE, 'models', 'ch_PP-OCRv3_rec_infer.onnx'))
CHARS = REC.get_modelmeta().custom_metadata_map['character'].split('\n')
# PP-OCR CTC: idx0=blank, 1..N=CHARS, 末尾+空格
DICT = ['<blank>'] + CHARS + [' ']

MEAN = np.array([0.485, 0.456, 0.406], np.float32)
STD = np.array([0.229, 0.224, 0.225], np.float32)

def det_preprocess(img):
    w, h = img.size
    side = 736
    # limit_type=min: 短边缩放到 >=736,再取 32 的倍数
    ratio = max(side / min(w, h), 1.0)
    rw, rh = int(round(w * ratio / 32) * 32), int(round(h * ratio / 32) * 32)
    rw, rh = max(rw, 32), max(rh, 32)
    im = img.resize((rw, rh), Image.BILINEAR)
    a = np.asarray(im, np.float32)[:, :, :3] / 255.0
    a = (a - MEAN) / STD
    a = a.transpose(2, 0, 1)[None]  # NCHW
    return a.astype(np.float32), (w / rw, h / rh)

def bfs_components(binary):
    """纯 BFS 连通域(4邻域),返回每个域的 (minx,miny,maxx,maxy,size)。可港 Dart。"""
    H, W = binary.shape
    seen = np.zeros((H, W), np.uint8)
    boxes = []
    from collections import deque
    for y in range(H):
        for x in range(W):
            if binary[y, x] and not seen[y, x]:
                q = deque([(y, x)]); seen[y, x] = 1
                minx = maxx = x; miny = maxy = y; n = 0
                while q:
                    cy, cx = q.popleft(); n += 1
                    if cx < minx: minx = cx
                    if cx > maxx: maxx = cx
                    if cy < miny: miny = cy
                    if cy > maxy: maxy = cy
                    for dy, dx in ((1,0),(-1,0),(0,1),(0,-1)):
                        ny, nx = cy+dy, cx+dx
                        if 0<=ny<H and 0<=nx<W and binary[ny,nx] and not seen[ny,nx]:
                            seen[ny,nx]=1; q.append((ny,nx))
                boxes.append((minx,miny,maxx,maxy,n))
    return boxes

def dilate3(binary):
    """2x2/3x3 膨胀(近似 RapidOCR use_dilation),纯算法可港 Dart。"""
    H, W = binary.shape
    out = np.zeros_like(binary)
    out[:, :] = binary
    out[:-1, :] |= binary[1:, :]
    out[1:, :] |= binary[:-1, :]
    out[:, :-1] |= binary[:, 1:]
    out[:, 1:] |= binary[:, :-1]
    return out

def det(img):
    inp, (sx, sy) = det_preprocess(img)
    prob = DET.run(None, {DET.get_inputs()[0].name: inp})[0][0, 0]  # HxW 概率
    binary = dilate3((prob > 0.3).astype(np.uint8))
    comps = bfs_components(binary)
    boxes = []
    for (minx, miny, maxx, maxy, n) in comps:
        if n < 8: continue  # 去噪点
        bw, bh = (maxx - minx + 1), (maxy - miny + 1)
        if bw < 3 or bh < 3: continue
        # 标准 DB unclip:距离 = 面积 * unclip_ratio / 周长,各边外扩
        area = bw * bh
        perim = 2 * (bw + bh)
        d = area * 1.6 / perim
        x0 = max(0, minx - d); y0 = max(0, miny - d)
        x1 = maxx + d; y1 = maxy + d
        # 缩放回原图
        boxes.append((int(x0 * sx), int(y0 * sy), int(x1 * sx), int(y1 * sy)))
    return boxes

def rec_one(crop):
    w, h = crop.size
    if h < 2 or w < 2: return '', 0.0
    H = 48; W = max(16, min(2000, int(w * H / h)))
    im = crop.resize((W, H), Image.BILINEAR)
    a = np.asarray(im, np.float32)[:, :, :3] / 255.0
    a = (a - 0.5) / 0.5
    a = a.transpose(2, 0, 1)[None].astype(np.float32)
    logits = REC.run(None, {REC.get_inputs()[0].name: a})[0][0]  # T x 6625
    idx = logits.argmax(1); conf = logits.max(1)
    out = []; probs = []; prev = -1
    for t, i in enumerate(idx):
        if i != 0 and i != prev:
            if i < len(DICT): out.append(DICT[i]); probs.append(conf[t])
        prev = i
    return ''.join(out), (float(np.mean(probs)) if probs else 0.0)

if __name__ == '__main__':
    p = r'D:\fund-app-new\test\fixtures\ocr\source_images\3bb9de3ae13f15e4255b8325a7eefd7f.jpg'
    img = Image.open(p).convert('RGB')
    boxes = det(img)
    print(f'det 框数: {len(boxes)}')
    # 名字列(x 靠左)按 Y 排序,识别
    rows = []
    for (x0,y0,x1,y1) in boxes:
        if x0 < img.size[0]*0.34:  # 名字列
            txt, cf = rec_one(img.crop((x0,y0,x1,y1)))
            if txt.strip(): rows.append((y0, x0, txt, cf))
    rows.sort()
    print('=== 名字列识别(对拍 RapidOCR)===')
    for y,x,t,c in rows[:30]:
        print(f'{y:5d} [{c:.2f}] "{t}"')
